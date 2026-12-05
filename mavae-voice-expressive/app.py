"""Mavae's expressive voice: Chatterbox (Resemble AI, MIT) on the AI server's GPU.

Every voice is cloned from a short reference clip, <home>/voices/<name>.wav,
named after the Kokoro voice it came from (so Mavae is still af_heart and each
story character keeps their voice). Two models work together:

- The emotional model (Chatterbox, with an emotion knob) records each voice once
  in six feelings: the emotion bank, <home>/voices/<name>.<feeling>.wav.
- The fast model (Chatterbox Turbo, ~2x real time on the A2000) speaks live by
  imitating the bank recording that matches the line's mood.

    GET  /health                         {ok, model, steps, device, loaded, voices, bank, preparing, keyed}
    GET  /v1/audio/voices                {voices: [...]}
    POST /v1/audio/speech    x-voice-key {input, voice, mood?, response_format?: mp3|wav}  (prepared lines come from disk)
    POST /v1/audio/prepare   x-voice-key {items: [{input, voice, mood}]}  voice them in the background
    POST /v1/audio/ready     x-voice-key {items: [...]} -> {items: [{ready, seconds}], waiting}
    PUT  /v1/voices/{name}   x-voice-key raw WAV body (a 6-20 s clean reference clip)
    POST /v1/emotions/build  x-voice-key {voices?: [...], redo?: bool}  (turbo only; runs in the background)

Finished lines are kept in <home>/cache (MP3 + length) for replays, four months.
Home folder: MAVAE_VOICE_HOME (default ./data); key: MAVAE_VOICE_KEY or
<home>/secrets/voice_key; live model: MAVAE_VOICE_MODEL=standard (default, the
owner's choice) | turbo; MAVAE_VOICE_STEPS decoder steps for standard (10)."""
from __future__ import annotations

import gc
import hashlib
import hmac
import io
import json
import logging
import os
import threading
import time
import wave
from collections import OrderedDict, deque
from pathlib import Path

import numpy as np
from fastapi import FastAPI, Header, HTTPException, Request
from fastapi.responses import JSONResponse, Response

import voice_core as vc

HOME = Path(os.environ.get('MAVAE_VOICE_HOME') or Path(__file__).with_name('data'))
VOICES = HOME / 'voices'
VOICES.mkdir(parents=True, exist_ok=True)
CACHE = HOME / 'cache'
CACHE.mkdir(parents=True, exist_ok=True)
LIVE = 'turbo' if os.environ.get('MAVAE_VOICE_MODEL', '').lower() == 'turbo' else 'standard'
# Decoder steps for the emotional model (10 = as released; fewer is faster with a little less polish).
STEPS = min(10, max(2, int(os.environ.get('MAVAE_VOICE_STEPS') or 10)))
MAX_INPUT = 1200
log = logging.getLogger('mavae-voice')
logging.basicConfig(level=logging.INFO, format='%(asctime)s %(levelname)s %(message)s')


def _key() -> str:
    explicit = os.environ.get('MAVAE_VOICE_KEY', '').strip()
    if explicit:
        return explicit
    try:
        return (HOME / 'secrets' / 'voice_key').read_text(encoding='utf-8').strip()
    except OSError:
        return ''


def _allowed(given: str | None) -> bool:
    key = _key()
    return bool(key) and hmac.compare_digest((given or '').encode(), key.encode())


def _base(name: str) -> Path:
    return VOICES / f'{name}.wav'


def _banked(name: str, family: str) -> Path:
    return VOICES / f'{name}.{family}.wav'


def _load(kind: str, device: str):
    if kind == 'turbo':
        from chatterbox.tts_turbo import ChatterboxTurboTTS
        return ChatterboxTurboTTS.from_pretrained(device=device)
    from chatterbox.tts import ChatterboxTTS
    return ChatterboxTTS.from_pretrained(device=device)


def _standard(model, text: str, d: vc.Delivery):
    """ChatterboxTTS.generate, with the decoder steps as a setting (MAVAE_VOICE_STEPS)."""
    if STEPS >= 10:
        return model.generate(text, exaggeration=d.exaggeration, cfg_weight=d.cfg_weight, temperature=d.temperature)
    import torch
    import torch.nn.functional as F
    from chatterbox.models.s3tokenizer import drop_invalid_tokens
    from chatterbox.models.t3.modules.cond_enc import T3Cond
    from chatterbox.tts import punc_norm
    if d.exaggeration != model.conds.t3.emotion_adv[0, 0, 0]:
        c = model.conds.t3
        model.conds.t3 = T3Cond(speaker_emb=c.speaker_emb, cond_prompt_speech_tokens=c.cond_prompt_speech_tokens,
                                emotion_adv=d.exaggeration * torch.ones(1, 1, 1)).to(device=model.device)
    tokens = model.tokenizer.text_to_tokens(punc_norm(text)).to(model.device)
    if d.cfg_weight > 0.0:
        tokens = torch.cat([tokens, tokens], dim=0)
    tokens = F.pad(F.pad(tokens, (1, 0), value=model.t3.hp.start_text_token), (0, 1), value=model.t3.hp.stop_text_token)
    with torch.inference_mode():
        speech = model.t3.inference(t3_cond=model.conds.t3, text_tokens=tokens, max_new_tokens=1000, temperature=d.temperature,
                                    cfg_weight=d.cfg_weight, repetition_penalty=1.2, min_p=0.05, top_p=1.0)[0]
        speech = drop_invalid_tokens(speech)
        speech = speech[speech < 6561].to(model.device)
        wav, _ = model.s3gen.inference(speech_tokens=speech, ref_dict=model.conds.gen, n_cfm_timesteps=STEPS)
        wav = wav.squeeze(0).detach().cpu().numpy()
        wav = model.watermarker.apply_watermark(wav, sample_rate=model.sr)
    return torch.from_numpy(wav).unsqueeze(0)


class Voice:
    """The live model, loaded once; one generation at a time on the GPU."""

    def __init__(self):
        self.model = None
        self.device = 'cpu'
        self.lock = threading.Lock()
        self.conds: dict[tuple, tuple[float, object]] = {}
        self.cache: OrderedDict[tuple, np.ndarray] = OrderedDict()
        self.bank = {'running': False, 'done': 0, 'total': 0, 'error': None}
        self.inflight_lock = threading.Lock()
        self.inflight: dict[str, threading.Event] = {}
        self.queue: deque = deque()
        self.queued: set[str] = set()
        self.wake = threading.Event()

    def load(self):
        if self.model is not None:
            return self.model
        import torch
        self.device = 'cuda' if torch.cuda.is_available() else 'cpu'
        started = time.time()
        self.model = _load(LIVE, self.device)
        log.info('Loaded Chatterbox %s on %s in %.1fs', LIVE, self.device, time.time() - started)
        return self.model

    def reference(self, name: str, family: str) -> Path:
        banked = _banked(name, family)
        if LIVE == 'turbo' and banked.is_file():
            return banked
        base = _base(name)
        if not base.is_file():
            raise HTTPException(404, f'No reference clip for voice {name}.')
        return base

    def _conditioned(self, model, name: str, family: str, d: vc.Delivery):
        """Cloning a reference is the slow part: once per voice and feeling (again if the clip changes)."""
        ref = self.reference(name, family)
        key = (name, family if LIVE == 'turbo' else '', str(ref))
        stamp = ref.stat().st_mtime
        cached = self.conds.get(key)
        if cached and cached[0] == stamp:
            model.conds = cached[1]
            return
        if LIVE == 'turbo':
            model.prepare_conditionals(str(ref))
        else:
            model.prepare_conditionals(str(ref), exaggeration=d.exaggeration)
        self.conds[key] = (stamp, model.conds)

    def _phrase(self, text: str, name: str, mood: str | None, d: vc.Delivery) -> np.ndarray:
        family = vc.family_for(mood)
        key = (name, family, text, d)
        if key in self.cache:
            self.cache.move_to_end(key)
            return self.cache[key]
        model = self.load()
        self._conditioned(model, name, family, d)
        if LIVE == 'turbo':
            wav = model.generate(text, temperature=d.temperature)
        else:
            wav = _standard(model, text, d)
        audio = _trim(wav.squeeze(0).detach().cpu().numpy().astype(np.float32), model.sr)
        self.cache[key] = audio
        while len(self.cache) > 600:
            self.cache.popitem(last=False)
        return audio

    def speak(self, text: str, name: str, mood: str | None, intensity: float | None) -> tuple[np.ndarray, int]:
        d = vc.delivery(mood, intensity)
        sr = self.load().sr
        parts: list[np.ndarray] = []
        for phrase, pause_ms in vc.phrases(text, mood):
            # One phrase at a time on the GPU, so a live request never waits behind a whole prepared story.
            with self.lock:
                parts.append(self._phrase(phrase, name, mood, d))
            if pause_ms:
                parts.append(np.zeros(int(sr * pause_ms / 1000), dtype=np.float32))
        if not parts:
            raise HTTPException(400, 'Nothing to say.')
        return _level(np.concatenate(parts), sr), sr

    # ------------------------------------------------ finished lines, kept on disk
    def item_key(self, text: str, name: str, mood: str | None) -> str:
        return hashlib.sha256(f'{LIVE}|{STEPS}|{name}|{vc.family_for(mood) if LIVE == "turbo" else (mood or vc.DEFAULT_MOOD)}|{text}'.encode()).hexdigest()

    def stored(self, key: str) -> tuple[bytes, float] | None:
        audio, meta = CACHE / f'{key}.mp3', CACHE / f'{key}.json'
        if audio.is_file() and meta.is_file():
            try:
                return audio.read_bytes(), float(json.loads(meta.read_text())['seconds'])
            except (OSError, ValueError, KeyError):
                return None
        return None

    def render(self, text: str, name: str, mood: str | None) -> tuple[bytes, float]:
        """A whole line as MP3: from disk if it was prepared before, otherwise made now (once,
        even if the background preparer is on the same line)."""
        key = self.item_key(text, name, mood)
        while True:
            done = self.stored(key)
            if done:
                return done
            with self.inflight_lock:
                waiting = self.inflight.get(key)
                if waiting is None:
                    mine = self.inflight[key] = threading.Event()
                    break
            waiting.wait(600)
        try:
            started = time.time()
            audio, sr = self.speak(text, name, mood, None)
            mp3, seconds = _mp3_bytes(audio, sr), audio.size / sr
            (CACHE / f'{key}.mp3').write_bytes(mp3)
            (CACHE / f'{key}.json').write_text(json.dumps({'seconds': round(seconds, 2)}))
            log.info('Voiced %.1fs of %s/%s in %.1fs', seconds, name, mood or vc.DEFAULT_MOOD, time.time() - started)
            return mp3, seconds
        finally:
            with self.inflight_lock:
                self.inflight.pop(key, None)
            mine.set()

    def prepare(self, items: list[tuple[str, str, str | None]]) -> int:
        queued = 0
        with self.inflight_lock:
            for text, name, mood in items:
                key = self.item_key(text, name, mood)
                if key in self.queued or self.stored(key):
                    continue
                self.queued.add(key)
                self.queue.append((key, text, name, mood))
                queued += 1
        self.wake.set()
        return queued

    def preparer(self):
        while True:
            self.wake.wait()
            with self.inflight_lock:
                job = self.queue.popleft() if self.queue else None
                if job is None:
                    self.wake.clear()
            if job is None:
                continue
            key, text, name, mood = job
            try:
                self.render(text, name, mood)
            except Exception:
                log.exception('Preparing a line failed')
            finally:
                with self.inflight_lock:
                    self.queued.discard(key)

    def build_bank(self, names: list[str], redo: bool):
        """Records each voice in each feeling with the emotional model (one clip at a time, so live
        speech still gets the GPU in between), then frees that model's memory."""
        jobs = [(n, f) for n in names for f in vc.FAMILY_SCRIPTS if redo or not _banked(n, f).is_file()]
        self.bank.update(running=True, done=0, total=len(jobs), error=None)
        emotional = None
        try:
            import torch
            device = 'cuda' if torch.cuda.is_available() else 'cpu'
            for name, family in jobs:
                text, mood = vc.FAMILY_SCRIPTS[family]
                d = vc.delivery(mood)
                with self.lock:
                    if emotional is None:
                        emotional = _load('standard', device)
                    emotional.prepare_conditionals(str(_base(name)), exaggeration=d.exaggeration)
                    wav = emotional.generate(text, exaggeration=d.exaggeration, cfg_weight=d.cfg_weight, temperature=0.8)
                    audio = _level(_trim(wav.squeeze(0).detach().cpu().numpy().astype(np.float32), emotional.sr), emotional.sr)
                    _banked(name, family).write_bytes(_wav_bytes(audio, emotional.sr))
                    self.conds = {k: v for k, v in self.conds.items() if k[0] != name}
                    self.cache = OrderedDict((k, v) for k, v in self.cache.items() if k[0] != name)
                self.bank['done'] += 1
                log.info('Emotion bank: %s %s (%d/%d)', name, family, self.bank['done'], self.bank['total'])
        except Exception as error:  # keep serving even if a recording fails
            log.exception('Emotion bank failed')
            self.bank['error'] = str(error)[:300]
        finally:
            del emotional
            gc.collect()
            try:
                import torch
                torch.cuda.empty_cache()
            except Exception:
                pass
            self.bank['running'] = False


def _trim(audio: np.ndarray, sr: int) -> np.ndarray:
    """Cut the dead air the model leaves at each end, keeping a breath and fading the edges."""
    if not audio.size:
        return audio
    frame = max(1, sr // 100)
    energy = np.sqrt(np.convolve(audio ** 2, np.ones(frame) / frame, mode='same'))
    loud = np.nonzero(energy > max(1e-4, energy.max() * 0.02))[0]
    if loud.size:
        start = max(0, loud[0] - int(sr * 0.04))
        end = min(audio.size, loud[-1] + int(sr * 0.08))
        audio = audio[start:end]
    fade = min(audio.size // 4, int(sr * 0.012))
    if fade:
        ramp = np.linspace(0.0, 1.0, fade, dtype=np.float32)
        audio = audio.copy()
        audio[:fade] *= ramp
        audio[-fade:] *= ramp[::-1]
    return audio


def _level(audio: np.ndarray, sr: int) -> np.ndarray:
    """Every line at the same loudness (-18 LUFS, like spoken-word audiobooks), never clipping."""
    try:
        import pyloudnorm as pyln
        if audio.size > sr // 2:
            meter = pyln.Meter(sr)
            loudness = meter.integrated_loudness(audio)
            if np.isfinite(loudness):
                audio = pyln.normalize.loudness(audio, loudness, -18.0)
    except Exception:  # pragma: no cover - loudness is a nicety
        pass
    peak = float(np.abs(audio).max() or 1.0)
    return (audio * (0.89 / peak) if peak > 0.89 else audio).astype(np.float32)


def _wav_bytes(audio: np.ndarray, sr: int) -> bytes:
    pcm = (np.clip(audio, -1, 1) * 32767).astype('<i2').tobytes()
    out = io.BytesIO()
    with wave.open(out, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(sr)
        w.writeframes(pcm)
    return out.getvalue()


def _mp3_bytes(audio: np.ndarray, sr: int) -> bytes:
    import lameenc
    enc = lameenc.Encoder()
    enc.set_bit_rate(96)
    enc.set_in_sample_rate(sr)
    enc.set_channels(1)
    enc.set_quality(2)
    pcm = (np.clip(audio, -1, 1) * 32767).astype('<i2').tobytes()
    return bytes(enc.encode(pcm) + enc.flush())


voice = Voice()
app = FastAPI(title='Mavae expressive voice', docs_url=None, redoc_url=None)


def _ears_after_voice():
    while voice.model is None:
        time.sleep(2)
    ears.load()


@app.on_event('startup')
def _warm():
    threading.Thread(target=voice.load, daemon=True).start()
    threading.Thread(target=voice.preparer, daemon=True).start()
    # Listening starts once her voice has loaded: starting both together crashed the service on Windows.
    threading.Thread(target=_ears_after_voice, daemon=True).start()
    # Prepared lines are kept for replays; old ones go after four months.
    cutoff = time.time() - 120 * 86400
    for f in CACHE.glob('*'):
        try:
            if f.stat().st_mtime < cutoff:
                f.unlink()
        except OSError:
            pass


def _voices() -> list[str]:
    return sorted(p.stem for p in VOICES.glob('*.wav') if vc.voice_id(p.stem))


@app.get('/health')
def health():
    return {'ok': True, 'model': LIVE, 'steps': STEPS, 'loaded': voice.model is not None, 'device': voice.device,
            'voices': _voices(), 'bank': voice.bank, 'preparing': len(voice.queue), 'keyed': bool(_key()),
            'listening': ears.model is not None, 'listening_error': ears.error}


@app.get('/v1/audio/voices')
def voices():
    return {'voices': _voices()}


def _item(raw) -> tuple[str, str, str | None] | None:
    if not isinstance(raw, dict):
        return None
    text = vc.clean(str(raw.get('input') or ''))[:MAX_INPUT]
    mood = str(raw.get('mood') or '').strip().lower() or None
    return (text, vc.voice_id(raw.get('voice')) or 'af_heart', mood if mood in vc.MOODS else None) if text else None


@app.post('/v1/audio/speech')
async def speech(request: Request, x_voice_key: str | None = Header(default=None)):
    if not _allowed(x_voice_key):
        raise HTTPException(401, 'Not allowed.')
    body = await request.json()
    item = _item(body)
    if not item:
        raise HTTPException(400, 'Nothing to say.')
    import anyio
    if body.get('response_format') == 'wav':
        audio, sr = await anyio.to_thread.run_sync(voice.speak, *item, None)
        return Response(_wav_bytes(audio, sr), media_type='audio/wav')
    mp3, seconds = await anyio.to_thread.run_sync(voice.render, *item)
    return Response(mp3, media_type='audio/mpeg', headers={'X-Audio-Seconds': f'{seconds:.2f}'})


# ------------------------------------------------------------------ listening (speech to text)
# Whisper on the CPU (int8): the GPU is busy with her voice and the language model. small.en is
# accurate for children's voices and takes about a second for a short answer.
STT_MODEL = os.environ.get('MAVAE_STT_MODEL', 'small.en')
STT_MAX_BYTES = 12 * 1024 * 1024


class Ears:
    """Whisper runs in ears_worker.py, a separate process (it crashes next to PyTorch on Windows)."""

    def __init__(self):
        self.proc = None
        self.error = None
        self.lock = threading.Lock()

    @property
    def model(self):
        return self.proc if self.proc is not None and self.proc.poll() is None else None

    def load(self):
        with self.lock:
            return self._start()

    def _start(self):
        if self.model is not None:
            return self.proc
        import subprocess
        import sys
        try:
            # Its own environment (MAVAE_EARS_PYTHON): faster-whisper's FFmpeg/CTranslate2 libraries crash PyTorch on Windows.
            python = os.environ.get('MAVAE_EARS_PYTHON') or sys.executable
            proc = subprocess.Popen([python, str(Path(__file__).with_name('ears_worker.py'))],
                                    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                    env={**os.environ, 'MAVAE_STT_MODEL': STT_MODEL})
            hello = json.loads(proc.stdout.readline() or b'{"error": "the listening process stopped"}')
            if not hello.get('ready'):
                proc.kill()
                raise RuntimeError(hello.get('error') or 'could not load')
            self.proc, self.error = proc, None
            log.info('listening with whisper %s (pid %s)', STT_MODEL, proc.pid)
        except Exception as e:  # noqa: BLE001 - reported on /health and to callers
            self.proc, self.error = None, str(e)
            log.warning('whisper unavailable: %s', e)
        return self.proc

    def transcribe(self, audio: bytes, prompt: str) -> dict:
        with self.lock:
            proc = self._start()
            if proc is None:
                raise RuntimeError(self.error or 'not loaded')
            try:
                proc.stdin.write((json.dumps({'n': len(audio), 'prompt': prompt}) + '\n').encode())
                proc.stdin.write(audio)
                proc.stdin.flush()
                reply = json.loads(proc.stdout.readline() or b'{"error": "the listening process stopped"}')
            except (OSError, ValueError) as e:
                proc.kill()
                self.proc = None
                raise RuntimeError(f'listening restarted ({e})')
        if 'error' in reply:
            raise ValueError(reply['error'])
        return reply

ears = Ears()


@app.post('/v1/audio/transcriptions')
async def transcriptions(request: Request, x_voice_key: str | None = Header(default=None)):
    """What someone said (raw audio in the body: webm/ogg/wav/mp4). Optional ?prompt= helps with names and terms."""
    if not _allowed(x_voice_key):
        raise HTTPException(401, 'Not allowed.')
    audio = await request.body()
    if not audio:
        raise HTTPException(400, 'No audio.')
    if len(audio) > STT_MAX_BYTES:
        raise HTTPException(413, 'That recording is too long.')
    prompt = vc.clean(str(request.query_params.get('prompt') or ''))[:400]
    import anyio
    try:
        return await anyio.to_thread.run_sync(ears.transcribe, audio, prompt)
    except RuntimeError as e:
        raise HTTPException(503, f'Listening is not available: {e}')
    except ValueError as e:  # undecodable audio
        log.warning('transcription failed: %s', e)
        raise HTTPException(400, 'I could not make out that recording.')


@app.post('/v1/audio/prepare')
async def prepare(request: Request, x_voice_key: str | None = Header(default=None)):
    """Voice these lines in the background (a story part as soon as it is written)."""
    if not _allowed(x_voice_key):
        raise HTTPException(401, 'Not allowed.')
    body = await request.json()
    items = [i for i in (_item(r) for r in (body.get('items') or [])[:400]) if i]
    return {'ok': True, 'queued': voice.prepare(items), 'waiting': len(voice.queue)}


@app.post('/v1/audio/ready')
async def ready(request: Request, x_voice_key: str | None = Header(default=None)):
    """Which of these lines are voiced already, and how long each is."""
    if not _allowed(x_voice_key):
        raise HTTPException(401, 'Not allowed.')
    body = await request.json()
    out = []
    for raw in (body.get('items') or [])[:400]:
        item = _item(raw)
        done = voice.stored(voice.item_key(*item)) if item else None
        out.append({'ready': bool(done), 'seconds': done[1] if done else None})
    return {'items': out, 'waiting': len(voice.queue)}


@app.put('/v1/voices/{name}')
async def put_voice(name: str, request: Request, x_voice_key: str | None = Header(default=None)):
    if not _allowed(x_voice_key):
        raise HTTPException(401, 'Not allowed.')
    if not vc.voice_id(name):
        raise HTTPException(400, 'Voice names look like af_heart.')
    data = await request.body()
    try:
        clean_wav, seconds = vc.clean_wav(data)
    except (wave.Error, EOFError, ValueError, ZeroDivisionError):
        raise HTTPException(400, 'Send a WAV file.')
    if not 4 <= seconds <= 40:
        raise HTTPException(400, 'The reference clip should be 6-20 seconds long.')
    _base(name).write_bytes(clean_wav)
    voice.conds = {k: v for k, v in voice.conds.items() if k[0] != name}
    return JSONResponse({'ok': True, 'voice': name, 'seconds': round(seconds, 1)})


@app.post('/v1/emotions/build')
async def build_emotions(request: Request, x_voice_key: str | None = Header(default=None)):
    if not _allowed(x_voice_key):
        raise HTTPException(401, 'Not allowed.')
    if voice.bank['running']:
        return JSONResponse({'ok': True, 'bank': voice.bank}, status_code=202)
    body = await request.json() if (await request.body()) else {}
    wanted = [n for n in (body.get('voices') or _voices()) if vc.voice_id(n) and _base(n).is_file()]
    threading.Thread(target=voice.build_bank, args=(wanted, bool(body.get('redo'))), daemon=True).start()
    return JSONResponse({'ok': True, 'voices': wanted}, status_code=202)
