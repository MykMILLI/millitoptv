"""Mavae's ears: the listening logic, without any heavy dependencies.

- Segmenter: cuts a live 16 kHz microphone stream into spoken phrases.
- Wake words: "Hey Mavae" (and, if enabled, just "Mavae") found in what was
  said. A trained wake-word model can replace this later (see app.py).
- VoiceBook: each household's voiceprints. Enrollment averages a person's
  samples; recognition picks the closest voice, or nobody if unsure.
- Listener: one device's conversation with the ears: idle -> heard the wake
  word -> listening for the request -> sends back what was said and who said it.

The speech-to-text and voiceprint models are passed in, so this file can be
tested anywhere with fakes.
"""
from __future__ import annotations

import json
import math
import os
import re
import threading
import time
from dataclasses import dataclass, field
from typing import Callable, Optional

import numpy as np

RATE = 16000
FRAME = 480  # 30 ms

# ------------------------------------------------------------------ wake words
# How Whisper tends to hear "Mavae" (ma-VAY). "Maybe" only counts after "hey".
_NAME = (r"(?:mavae|mavay|mavey|mavaye|ma vae|ma vay|ma vey|mahvay|mahvae|mavi|movay|mevay|mabae|mabay|ma'?vae"
         r"|mavai|mavee|mavie|mavea|maveh|marvae|marvay|mahvey|navae|navay|mevae|ma-vae|ma-vay|ma vai|mo vay)")
_WAKE_HEY = re.compile(rf"^\W*(?:hey|hi|hello|okay|ok|yo)[\s,]+(?:{_NAME}|maybe|mae ?bay)\b[\s,.!?]*", re.I)
_WAKE_NAME = re.compile(rf"^\W*{_NAME}\b[\s,.!?]*", re.I)


def find_wake(text: str, allow_name_only: bool = False) -> Optional[str]:
    """Returns what was said after the wake word ('' if nothing), or None
    if the phrase didn't start with it."""
    t = (text or '').strip()
    m = _WAKE_HEY.match(t) or (_WAKE_NAME.match(t) if allow_name_only else None)
    if not m:
        return None
    return t[m.end():].strip(' ,.!?')


def strip_wake(text: str) -> str:
    rest = find_wake(text, allow_name_only=True)
    return text.strip() if rest is None else rest


# ------------------------------------------------------------------- segmenter
def _frame_is_speech_energy(frame: np.ndarray, floor: float) -> bool:
    rms = float(np.sqrt(np.mean(frame.astype(np.float32) ** 2)))
    return rms > max(floor * 3.0, 350.0)


class Segmenter:
    """Feeds 16-bit mono 16 kHz audio; returns finished phrases (np.int16)."""

    def __init__(self, vad=None, start_frames=4, end_silence_ms=700, max_ms=12000, preroll_ms=300):
        self.vad = vad  # webrtcvad.Vad or None (energy fallback)
        self.start_frames = start_frames
        self.end_frames = max(1, end_silence_ms // 30)
        self.max_frames = max_ms // 30
        self.pre = max(1, preroll_ms // 30)
        self.buf = np.zeros(0, dtype=np.int16)
        self.recent: list[np.ndarray] = []
        self.voiced_recent: list[bool] = []
        self.phrase: list[np.ndarray] = []
        self.silence = 0
        self.floor = 200.0

    def _is_speech(self, frame: np.ndarray) -> bool:
        if self.vad is not None:
            try:
                return bool(self.vad.is_speech(frame.tobytes(), RATE))
            except Exception:
                pass
        speech = _frame_is_speech_energy(frame, self.floor)
        if not speech:
            rms = float(np.sqrt(np.mean(frame.astype(np.float32) ** 2)))
            self.floor = 0.95 * self.floor + 0.05 * rms
        return speech

    def set_end_silence(self, ms: int):
        self.end_frames = max(1, ms // 30)

    def feed(self, pcm: bytes) -> list[np.ndarray]:
        done: list[np.ndarray] = []
        if not pcm:
            return done
        self.buf = np.concatenate([self.buf, np.frombuffer(pcm[: len(pcm) - len(pcm) % 2], dtype='<i2')])
        while len(self.buf) >= FRAME:
            frame, self.buf = self.buf[:FRAME], self.buf[FRAME:]
            speech = self._is_speech(frame)
            if self.phrase:
                self.phrase.append(frame)
                self.silence = 0 if speech else self.silence + 1
                if self.silence >= self.end_frames or len(self.phrase) >= self.max_frames:
                    done.append(np.concatenate(self.phrase))
                    self.phrase, self.silence = [], 0
                    self.recent, self.voiced_recent = [], []
                continue
            self.recent.append(frame)
            self.voiced_recent.append(speech)
            self.recent = self.recent[-self.pre:]
            self.voiced_recent = self.voiced_recent[-self.start_frames:]
            if len(self.voiced_recent) >= self.start_frames and sum(self.voiced_recent) >= self.start_frames - 1:
                self.phrase = list(self.recent)
                self.silence = 0
        return done

    def flush(self) -> Optional[np.ndarray]:
        if self.phrase:
            out = np.concatenate(self.phrase)
            self.phrase, self.silence = [], 0
            return out
        return None


# ------------------------------------------------------------------ voiceprints
def _unit(v) -> np.ndarray:
    v = np.asarray(v, dtype=np.float32).reshape(-1)
    n = float(np.linalg.norm(v))
    return v / n if n > 0 else v


class EnrollError(ValueError):
    pass


class VoiceBook:
    """Voiceprints per household, saved as JSON on the data volume."""

    def __init__(self, root: str, embed: Callable[[np.ndarray], np.ndarray], threshold: float = 0.42, margin: float = 0.05):
        self.root = root
        self.embed = embed
        self.threshold = threshold
        self.margin = margin
        self.lock = threading.Lock()
        os.makedirs(root, exist_ok=True)

    def _path(self, household: str) -> str:
        if not re.fullmatch(r'[A-Za-z0-9_-]{1,64}', household or ''):
            raise EnrollError('Unknown household.')
        return os.path.join(self.root, f'{household}.json')

    def _load(self, household: str) -> dict:
        try:
            with open(self._path(household), encoding='utf-8') as f:
                return json.load(f)
        except FileNotFoundError:
            return {}

    def _save(self, household: str, data: dict):
        path = self._path(household)
        tmp = path + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as f:
            json.dump(data, f)
        os.replace(tmp, path)

    MAX_SAMPLES = 24  # per person; newest kept

    def people(self, household: str) -> list[dict]:
        data = self._load(household)
        return [{'person': p, 'samples': v.get('samples', 0), 'updated': v.get('updated', ''),
                 'consistency': v.get('consistency')} for p, v in sorted(data.items())]

    @staticmethod
    def _score(e: np.ndarray, entry: dict) -> float:
        """How much this voice sounds like one person: the better of their average voice and
        their three closest recordings (people sound different across a day; this copes)."""
        centroid = float(np.dot(e, _unit(entry['embedding'])))
        each = sorted((float(np.dot(e, _unit(x))) for x in (entry.get('each') or []) + (entry.get('heard') or [])), reverse=True)
        close = float(np.mean(each[:3])) if len(each) >= 3 else -1.0
        return max(centroid, close)

    def enroll(self, household: str, person: str, samples: list[np.ndarray], add: bool = True) -> dict:
        person = (person or '').strip()[:64]
        if not person:
            raise EnrollError('Who is this voice?')
        seconds = sum(len(s) for s in samples) / RATE
        if len(samples) < 3 or seconds < 8:
            raise EnrollError('I need a little more: please record all the phrases (about 10 seconds of talking).')
        embeddings = [_unit(self.embed(s)) for s in samples if len(s) >= RATE // 2]
        if len(embeddings) < 3:
            raise EnrollError("Some recordings were too short. Let's try again in a quiet spot.")
        mean = _unit(np.mean(embeddings, axis=0))
        sims = [float(np.dot(e, mean)) for e in embeddings]
        if min(sims) < 0.5:
            raise EnrollError("One recording didn't sound like the others (maybe someone else was talking). Let's try again in a quiet spot.")
        with self.lock:
            data = self._load(household)
            old = data.get(person) if add else None
            earlier = [np.asarray(x, dtype=np.float32) for x in (old or {}).get('each') or []]
            if old and not earlier and old.get('embedding'):
                earlier = [np.asarray(old['embedding'], dtype=np.float32)]  # saved before recordings were kept
            if earlier and float(np.dot(mean, _unit(np.mean(earlier, axis=0)))) < 0.45:
                raise EnrollError(f"These don't sound like {person}'s earlier recordings. If that's the wrong voice, "
                                  "tap Forget next to their name and record again.")
            each = (earlier + embeddings)[-self.MAX_SAMPLES:]
            centroid = _unit(np.mean(each, axis=0))
            consistency = min(float(np.dot(_unit(e), centroid)) for e in each)
            data[person] = {'embedding': [round(float(x), 6) for x in centroid], 'samples': len(each),
                            'each': [[round(float(x), 5) for x in _unit(e)] for e in each],
                            'updated': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()), 'consistency': round(consistency, 3)}
            self._save(household, data)
        return {'person': person, 'samples': len(each), 'added': len(embeddings), 'consistency': round(consistency, 3)}

    def forget(self, household: str, person: str) -> bool:
        with self.lock:
            data = self._load(household)
            if person not in data:
                return False
            del data[person]
            self._save(household, data)
            return True

    def has_voices(self, household: str) -> bool:
        return bool(self._load(household))

    MAX_HEARD = 12            # voices learned from everyday use (other microphones), newest kept
    OWNER_FLOOR = 0.30        # the device's own signed-in person, when their voice is the closest match

    def match(self, household: str, audio: np.ndarray, owner: str = '') -> dict:
        """Who is talking: {'who', 'score', 'sure', 'embedding'}. A clear match counts for anyone; on someone's own
        device (owner) their voice also counts when it's the closest one, even if this microphone makes them
        sound a bit different from when they trained her."""
        data = self._load(household)
        if not data or len(audio) < RATE // 2:
            return {'who': None, 'score': 0.0, 'sure': False, 'embedding': None}
        e = _unit(self.embed(audio))
        scored = sorted(((self._score(e, v), p) for p, v in data.items()), reverse=True)
        best, who = scored[0]
        second = scored[1][0] if len(scored) > 1 else -1.0
        if best >= self.threshold and best - second >= self.margin:
            return {'who': who, 'score': round(best, 3), 'sure': best >= self.threshold + 0.08, 'embedding': e}
        if owner and who == owner and best >= self.OWNER_FLOOR and best - second >= self.margin / 2:
            return {'who': who, 'score': round(best, 3), 'sure': False, 'owner': True, 'embedding': e}
        return {'who': None, 'score': round(best, 3), 'sure': False, 'embedding': e}

    def learn(self, household: str, person: str, embedding: np.ndarray) -> bool:
        """Remember how a person sounds on another microphone, so training once is enough.
        Never replaces their own training recordings; keeps the newest few everyday samples."""
        with self.lock:
            data = self._load(household)
            entry = data.get(person)
            if not entry or embedding is None:
                return False
            heard = (entry.get('heard') or []) + [[round(float(x), 5) for x in _unit(embedding)]]
            entry['heard'] = heard[-self.MAX_HEARD:]
            self._save(household, data)
        return True

    def identify(self, household: str, audio: np.ndarray) -> tuple[Optional[str], float]:
        data = self._load(household)
        if not data or len(audio) < RATE // 2:
            return None, 0.0
        e = _unit(self.embed(audio))
        scored = sorted(((self._score(e, v), p) for p, v in data.items()), reverse=True)
        best, who = scored[0]
        second = scored[1][0] if len(scored) > 1 else -1.0
        if best >= self.threshold and best - second >= self.margin:
            return who, round(best, 3)
        return None, round(best, 3)


# --------------------------------------------------------------------- listener
@dataclass
class Settings:
    allow_name_only: bool = False      # "Mavae" alone, not just "Hey Mavae"
    voices_only: bool = True           # once voices are enrolled, ignore wake words from unknown voices
    command_timeout_s: float = 6.0
    max_wake_check_s: float = 6.0      # longer phrases are conversation/TV, not a wake word
    owner: str = ''                    # the person signed in on this device (their own phone, tablet or browser)


@dataclass
class Listener:
    """One device's stream. `transcribe(audio, quick)` -> text;
    `wake_model(pcm_bytes)` -> True when a trained model hears the wake word."""
    household: str
    book: VoiceBook
    transcribe: Callable[[np.ndarray, bool], str]
    segmenter: Segmenter = field(default_factory=Segmenter)
    settings: Settings = field(default_factory=Settings)
    wake_model: Optional[Callable[[bytes], bool]] = None
    mode: str = 'idle'                 # idle | command
    since: float = 0.0
    wake_speaker: Optional[str] = None
    wake_audio: Optional[np.ndarray] = None
    clock: Callable[[], float] = time.monotonic

    def push_to_talk(self) -> list[dict]:
        self.mode, self.since, self.wake_speaker, self.wake_audio = 'command', self.clock(), None, None
        self.segmenter.set_end_silence(900)
        return [{'type': 'listening'}]

    def _speaker(self, audio: np.ndarray, learn: bool = False) -> tuple[Optional[str], float]:
        try:
            found = self.book.match(self.household, audio, self.settings.owner)
        except Exception:
            return None, 0.0
        # A clear match on a good long phrase teaches her how this person sounds on this microphone.
        if learn and found.get('who') and len(audio) >= int(RATE * 1.5) and (found.get('sure') or found.get('owner')):
            try:
                self.book.learn(self.household, found['who'], found.get('embedding'))
            except Exception:
                pass
        return found.get('who'), found.get('score', 0.0)

    def _heard(self, text: str, audio: np.ndarray, woke: bool) -> dict:
        both = audio if self.wake_audio is None else np.concatenate([self.wake_audio, audio])
        who, score = self._speaker(both, learn=True)   # "Hey Mavae" + what they asked: much more voice to go on
        who = who or self.wake_speaker
        self.mode, self.wake_speaker, self.wake_audio = 'idle', None, None
        self.segmenter.set_end_silence(700)
        return {'type': 'heard', 'text': text, 'speaker': who, 'confidence': score, 'wake': woke}

    def feed(self, pcm: bytes) -> list[dict]:
        events: list[dict] = []
        if self.mode == 'idle' and self.wake_model is not None and self.wake_model(pcm):
            events.append({'type': 'wake'})
            self.mode, self.since = 'command', self.clock()
            self.segmenter.set_end_silence(900)
        if self.mode == 'command' and self.clock() - self.since > self.settings.command_timeout_s and not self.segmenter.phrase:
            self.mode, self.wake_audio = 'idle', None
            self.segmenter.set_end_silence(700)
            events.append({'type': 'timeout'})
        for phrase in self.segmenter.feed(pcm):
            events.extend(self._phrase(phrase))
        return events

    def _phrase(self, audio: np.ndarray) -> list[dict]:
        seconds = len(audio) / RATE
        if self.mode == 'command':
            text = strip_wake(self.transcribe(audio, False))
            if not text:
                return []
            return [self._heard(text, audio, True)]
        if seconds > self.settings.max_wake_check_s:
            return []  # long talk isn't a wake word
        # With a trained wake-word model, Whisper still listens for "Hey Mavae" as a backup, so a wake the
        # model misses (an accent, a cold, a noisy room) isn't lost.
        quick = self.transcribe(audio, True)
        rest = find_wake(quick, self.settings.allow_name_only)
        if rest is None:
            return []
        who, score = self._speaker(audio, learn=len(rest.split()) >= 2)
        if who is None and self.settings.voices_only and self.book.has_voices(self.household):
            return []  # TV or a visitor said it; ignore
        if len(rest.split()) >= 2:
            full = strip_wake(self.transcribe(audio, False)) or rest
            return [{'type': 'wake'}, self._heard_with(full, who, score)]
        self.mode, self.since, self.wake_speaker, self.wake_audio = 'command', self.clock(), who, audio
        self.segmenter.set_end_silence(900)
        return [{'type': 'wake', 'speaker': who}]

    def _heard_with(self, text: str, who: Optional[str], score: float) -> dict:
        self.mode, self.wake_speaker = 'idle', None
        return {'type': 'heard', 'text': text, 'speaker': who, 'confidence': score, 'wake': True}


def pcm_from_base64(data: str) -> np.ndarray:
    import base64
    raw = base64.b64decode(data or '', validate=False)
    return np.frombuffer(raw[: len(raw) - len(raw) % 2], dtype='<i2').copy()


def unit_norm(v) -> np.ndarray:
    return _unit(v)


def cosine(a, b) -> float:
    return float(np.dot(_unit(a), _unit(b)))


__all__ = ['RATE', 'Segmenter', 'VoiceBook', 'EnrollError', 'Listener', 'Settings', 'find_wake', 'strip_wake',
           'pcm_from_base64', 'cosine', 'math']
