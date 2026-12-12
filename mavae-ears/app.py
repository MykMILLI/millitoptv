"""Mavae's ears: a small service on the AI server.

  WS   /listen    a device streams its microphone (16 kHz, 16-bit mono PCM);
                  the ears send back {"type":"wake"} and
                  {"type":"heard","text":...,"speaker":...}
  POST /enroll    {household, person, samples:[base64 PCM]} -> voiceprint
  POST /voices    {household} -> who has a voiceprint
  POST /forget    {household, person}
  GET  /health

Only the MILLITOP dashboard talks to this service (shared key in the
X-Ears-Key header); devices reach it through the dashboard. Audio is never
stored: phrases are transcribed in memory and dropped. Voiceprints are
numbers, not recordings.

Models (all local): faster-whisper for speech-to-text, SpeechBrain ECAPA
for voiceprints, WebRTC VAD for finding speech. If a trained wake-word model
is placed at /data/models/hey_mavae.onnx, openWakeWord listens for it
instead of checking phrases with Whisper.
"""
from __future__ import annotations

import asyncio
import hmac
import logging
import os
import re
import threading

import numpy as np
from fastapi import FastAPI, HTTPException, Request, WebSocket, WebSocketDisconnect

from ears_core import RATE, EnrollError, Listener, Segmenter, Settings, VoiceBook, pcm_from_base64

log = logging.getLogger('mavae-ears')
logging.basicConfig(level=logging.INFO)

DATA = os.environ.get('DATA_DIR', '/data')
MODELS = os.path.join(DATA, 'models')
VOCAB = os.environ.get('WHISPER_VOCAB', 'Hey Mavae. Mykal, Rachel, Harley and Avery. Did the Cavs win? The Browns and the Guardians.')
WAKE_NO_SPEECH = float(os.environ.get('WAKE_NO_SPEECH', '0.6'))      # higher = more permissive
WAKE_MIN_LOGPROB = float(os.environ.get('WAKE_MIN_LOGPROB', '-1.0'))  # lower = more permissive
os.makedirs(MODELS, exist_ok=True)


def _key() -> str:
    explicit = os.environ.get('EARS_KEY', '').strip()
    if explicit:
        return explicit
    # A mounted secrets folder (Linux), or the data volume (Windows / Docker Desktop).
    for path in ('/run/secrets/ears_key', os.path.join(DATA, 'secrets', 'ears_key')):
        try:
            with open(path, encoding='utf-8') as f:
                value = f.read().strip()
            if value:
                return value
        except OSError:
            continue
    return ''


KEY = _key()


def _authorized(value: str | None) -> bool:
    return bool(KEY) and hmac.compare_digest((value or '').encode(), KEY.encode())


# ------------------------------------------------------------------- models
class Models:
    def __init__(self):
        self.lock = threading.Semaphore(int(os.environ.get('EARS_PARALLEL', '2')))
        self.device = os.environ.get('WHISPER_DEVICE', 'auto')
        self._full = self._quick = self._speaker = None
        self.wake_path = os.path.join(MODELS, 'hey_mavae.onnx')

    def whisper(self, quick: bool):
        from faster_whisper import WhisperModel
        device = self.device
        if device == 'auto':
            try:
                import ctranslate2
                device = 'cuda' if ctranslate2.get_cuda_device_count() > 0 else 'cpu'
            except Exception:
                device = 'cpu'
        compute = 'float16' if device == 'cuda' else 'int8'
        if quick:
            if self._quick is None:
                self._quick = WhisperModel(os.environ.get('WHISPER_QUICK_MODEL', 'tiny.en'), device=device, compute_type=compute, download_root=MODELS)
            return self._quick
        if self._full is None:
            self._full = WhisperModel(os.environ.get('WHISPER_MODEL', 'small.en'), device=device, compute_type=compute, download_root=MODELS)
        return self._full

    def transcribe(self, audio: np.ndarray, quick: bool) -> str:
        # The words Whisper should expect in a full phrase (names and teams it would otherwise mishear, like "calves" for "Cavs").
        with self.lock:
            segments, _ = self.whisper(quick).transcribe(
                audio.astype(np.float32) / 32768.0, language='en', beam_size=1 if quick else 5,
                initial_prompt='Hey Mavae.' if quick else VOCAB, condition_on_previous_text=False, vad_filter=False,
            )
            segments = list(segments)
            if quick:
                # Whisper, nudged to expect "Hey Mavae", can "hear" it in a cough, a door or the TV. Only trust a
                # wake check it is actually sure about, so she doesn't keep chiming at random.
                segments = [s for s in segments if getattr(s, 'no_speech_prob', 0.0) < WAKE_NO_SPEECH
                            and getattr(s, 'avg_logprob', 0.0) > WAKE_MIN_LOGPROB]
            return ' '.join(s.text.strip() for s in segments).strip()

    def embed(self, audio: np.ndarray) -> np.ndarray:
        import torch
        with self.lock:
            if self._speaker is None:
                try:
                    from speechbrain.inference.speaker import EncoderClassifier
                except ImportError:  # older SpeechBrain
                    from speechbrain.pretrained import EncoderClassifier
                self._speaker = EncoderClassifier.from_hparams(
                    source='speechbrain/spkrec-ecapa-voxceleb', savedir=os.path.join(MODELS, 'ecapa'), run_opts={'device': 'cpu'})
            wav = torch.from_numpy(audio.astype(np.float32) / 32768.0).unsqueeze(0)
            return self._speaker.encode_batch(wav).squeeze().detach().cpu().numpy()

    def wake_model(self):
        """A per-connection openWakeWord detector, or None to use Whisper."""
        if not os.path.exists(self.wake_path):
            return None
        try:
            from openwakeword.model import Model
            detector = Model(wakeword_models=[self.wake_path], inference_framework='onnx')
        except Exception as error:
            log.warning('Wake-word model not usable (%s); using Whisper wake words', error)
            return None
        pending = bytearray()

        def heard(pcm: bytes) -> bool:
            pending.extend(pcm)
            fired = False
            while len(pending) >= 2560:  # 80 ms
                chunk = np.frombuffer(bytes(pending[:2560]), dtype='<i2')
                del pending[:2560]
                scores = detector.predict(chunk)
                fired = fired or max(scores.values() or [0]) > float(os.environ.get('WAKE_THRESHOLD', '0.5'))
            return fired
        return heard


models = Models()
book = VoiceBook(os.path.join(DATA, 'voices'), models.embed, threshold=float(os.environ.get('VOICE_THRESHOLD', '0.42')))


def _vad():
    try:
        import webrtcvad
        return webrtcvad.Vad(int(os.environ.get('VAD_LEVEL', '2')))
    except Exception:
        return None


app = FastAPI(title="Mavae's ears", docs_url=None, redoc_url=None, openapi_url=None)


@app.get('/health')
def health():
    return {'ok': True, 'wake': 'model' if os.path.exists(models.wake_path) else 'whisper',
            'whisper': os.environ.get('WHISPER_MODEL', 'small.en'), 'device': models.device, 'keyed': bool(KEY)}


async def _json(request: Request) -> dict:
    if not _authorized(request.headers.get('x-ears-key')):
        raise HTTPException(401, 'Not allowed.')
    body = await request.json()
    if not isinstance(body, dict):
        raise HTTPException(400, 'Bad request.')
    return body


@app.post('/enroll')
async def enroll(request: Request):
    body = await _json(request)
    samples = [pcm_from_base64(s) for s in (body.get('samples') or [])[:12] if isinstance(s, str)]
    if sum(len(s) for s in samples) > RATE * 120:
        raise HTTPException(400, 'That recording is too long.')
    try:
        result = await asyncio.get_running_loop().run_in_executor(
            None, book.enroll, str(body.get('household') or ''), str(body.get('person') or ''), samples, body.get('add') is not False)
    except EnrollError as error:
        return {'ok': False, 'error': str(error)}
    return {'ok': True, **result}


@app.post('/voices')
async def voices(request: Request):
    body = await _json(request)
    try:
        return {'ok': True, 'voices': book.people(str(body.get('household') or ''))}
    except EnrollError as error:
        return {'ok': False, 'error': str(error)}


@app.post('/forget')
async def forget(request: Request):
    body = await _json(request)
    try:
        return {'ok': True, 'forgot': book.forget(str(body.get('household') or ''), str(body.get('person') or ''))}
    except EnrollError as error:
        return {'ok': False, 'error': str(error)}


@app.websocket('/listen')
async def listen(ws: WebSocket):
    if not _authorized(ws.headers.get('x-ears-key')):
        await ws.close(code=4401)
        return
    household = ws.headers.get('x-household', '')
    settings = Settings(
        allow_name_only=ws.headers.get('x-name-only') == '1',
        voices_only=ws.headers.get('x-voices-only', '1') != '0',
        owner=re.sub(r"[^A-Za-z0-9 _'.-]", '', ws.headers.get('x-person', ''))[:64],
    )
    await ws.accept()
    listener = Listener(household, book, models.transcribe, segmenter=Segmenter(vad=_vad()),
                        settings=settings, wake_model=models.wake_model())
    loop = asyncio.get_running_loop()
    await ws.send_json({'type': 'ready', 'wake': 'model' if listener.wake_model else 'whisper'})
    try:
        while True:
            message = await ws.receive()
            if message.get('type') == 'websocket.disconnect':
                break
            if message.get('bytes'):
                events = await loop.run_in_executor(None, listener.feed, message['bytes'])
            elif message.get('text'):
                kind = message['text'][:200]
                events = listener.push_to_talk() if '"ptt"' in kind else [{'type': 'pong'}] if '"ping"' in kind else []
            else:
                events = []
            for event in events:
                await ws.send_json(event)
    except (WebSocketDisconnect, RuntimeError):
        pass
    except Exception:
        log.exception('Listening stream failed')
        try:
            await ws.close(code=1011)
        except Exception:
            pass
