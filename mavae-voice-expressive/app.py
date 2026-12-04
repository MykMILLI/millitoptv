"""Mavae's expressive voice: Chatterbox (Resemble AI, MIT) on the AI server's GPU.

Every voice is cloned from a short reference clip in <home>/voices/<name>.wav
(named after the Kokoro voice it was made from, so Mavae is still af_heart and
each story character keeps their voice), and every request says how to feel.

    GET  /health                       {ok, model, device, voices, keyed}
    GET  /v1/audio/voices              {voices: [...]}
    POST /v1/audio/speech   x-voice-key {input, voice, mood?, intensity?, response_format?: mp3|wav}
    PUT  /v1/voices/{name}  x-voice-key raw WAV body (a 6-20 s clean reference clip)

Home folder: MAVAE_VOICE_HOME (default ./data); key: MAVAE_VOICE_KEY or
<home>/secrets/voice_key; model: MAVAE_VOICE_MODEL=standard|turbo."""
from __future__ import annotations

import hmac
import io
import logging
import os
import threading
import time
import wave
from collections import OrderedDict
from pathlib import Path

import numpy as np
from fastapi import FastAPI, Header, HTTPException, Request
from fastapi.responses import JSONResponse, Response

import voice_core as vc

HOME = Path(os.environ.get('MAVAE_VOICE_HOME') or Path(__file__).with_name('data'))
VOICES = HOME / 'voices'
VOICES.mkdir(parents=True, exist_ok=True)
MODEL_KIND = 'turbo' if os.environ.get('MAVAE_VOICE_MODEL', '').lower() == 'turbo' else 'standard'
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


class Voice:
    """The model, loaded once; one generation at a time on the GPU."""

    def __init__(self):
        self.model = None
        self.device = 'cpu'
        self.lock = threading.Lock()
        self.conds: dict[str, tuple[float, object]] = {}
        self.cache: OrderedDict[tuple, np.ndarray] = OrderedDict()

    def load(self):
        if self.model is not None:
            return self.model
        import torch
        self.device = 'cuda' if torch.cuda.is_available() else 'cpu'
        started = time.time()
        if MODEL_KIND == 'turbo':
            from chatterbox.tts_turbo import ChatterboxTurboTTS
            self.model = ChatterboxTurboTTS.from_pretrained(device=self.device)
        else:
            from chatterbox.tts import ChatterboxTTS
            self.model = ChatterboxTTS.from_pretrained(device=self.device)
        log.info('Loaded Chatterbox %s on %s in %.1fs', MODEL_KIND, self.device, time.time() - started)
        return self.model

    def reference(self, name: str) -> Path:
        path = VOICES / f'{name}.wav'
        if not path.is_file():
            raise HTTPException(404, f'No reference clip for voice {name}.')
        return path

    def _phrase(self, text: str, voice: str, d: vc.Delivery) -> np.ndarray:
        key = (voice, text, d)
        if key in self.cache:
            self.cache.move_to_end(key)
            return self.cache[key]
        model = self.load()
        ref = self.reference(voice)
        if MODEL_KIND == 'turbo':
            wav = model.generate(text, audio_prompt_path=str(ref), temperature=d.temperature)
        else:
            # Cloning the reference is the slow part: do it once per voice (and again if the clip changes).
            stamp = ref.stat().st_mtime
            cached = self.conds.get(voice)
            if cached and cached[0] == stamp:
                model.conds = cached[1]
            else:
                model.prepare_conditionals(str(ref), exaggeration=d.exaggeration)
                self.conds[voice] = (stamp, model.conds)
            wav = model.generate(text, exaggeration=d.exaggeration, cfg_weight=d.cfg_weight, temperature=d.temperature)
        audio = _trim(wav.squeeze(0).detach().cpu().numpy().astype(np.float32), model.sr)
        self.cache[key] = audio
        while len(self.cache) > 600:
            self.cache.popitem(last=False)
        return audio

    def speak(self, text: str, voice: str, mood: str | None, intensity: float | None) -> tuple[np.ndarray, int]:
        d = vc.delivery(mood, intensity)
        with self.lock:
            model = self.load()
            sr = model.sr
            parts: list[np.ndarray] = []
            for phrase, pause_ms in vc.phrases(text, mood):
                parts.append(self._phrase(phrase, voice, d))
                if pause_ms:
                    parts.append(np.zeros(int(sr * pause_ms / 1000), dtype=np.float32))
        if not parts:
            raise HTTPException(400, 'Nothing to say.')
        return _level(np.concatenate(parts), sr), sr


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


@app.on_event('startup')
def _warm():
    threading.Thread(target=voice.load, daemon=True).start()


def _voices() -> list[str]:
    return sorted(p.stem for p in VOICES.glob('*.wav') if vc.voice_id(p.stem))


@app.get('/health')
def health():
    return {'ok': True, 'model': MODEL_KIND, 'loaded': voice.model is not None, 'device': voice.device,
            'voices': _voices(), 'keyed': bool(_key())}


@app.get('/v1/audio/voices')
def voices():
    return {'voices': _voices()}


@app.post('/v1/audio/speech')
async def speech(request: Request, x_voice_key: str | None = Header(default=None)):
    if not _allowed(x_voice_key):
        raise HTTPException(401, 'Not allowed.')
    body = await request.json()
    text = vc.clean(str(body.get('input') or ''))[:MAX_INPUT]
    name = vc.voice_id(body.get('voice')) or 'af_heart'
    if not text:
        raise HTTPException(400, 'Nothing to say.')
    intensity = body.get('intensity')
    started = time.time()
    import anyio
    audio, sr = await anyio.to_thread.run_sync(
        voice.speak, text, name, body.get('mood'), float(intensity) if isinstance(intensity, (int, float)) else None)
    seconds = audio.size / sr
    log.info('Spoke %.1fs of %s/%s in %.1fs', seconds, name, body.get('mood') or vc.DEFAULT_MOOD, time.time() - started)
    if body.get('response_format') == 'wav':
        return Response(_wav_bytes(audio, sr), media_type='audio/wav')
    return Response(_mp3_bytes(audio, sr), media_type='audio/mpeg', headers={'X-Audio-Seconds': f'{seconds:.2f}'})


@app.put('/v1/voices/{name}')
async def put_voice(name: str, request: Request, x_voice_key: str | None = Header(default=None)):
    if not _allowed(x_voice_key):
        raise HTTPException(401, 'Not allowed.')
    if not vc.voice_id(name):
        raise HTTPException(400, 'Voice names look like af_heart.')
    data = await request.body()
    try:
        with wave.open(io.BytesIO(data)) as w:
            seconds = w.getnframes() / float(w.getframerate())
    except (wave.Error, EOFError, ZeroDivisionError):
        raise HTTPException(400, 'Send a WAV file.')
    if not 4 <= seconds <= 40:
        raise HTTPException(400, 'The reference clip should be 6-20 seconds long.')
    (VOICES / f'{name}.wav').write_bytes(data)
    voice.conds.pop(name, None)
    return JSONResponse({'ok': True, 'voice': name, 'seconds': round(seconds, 1)})
