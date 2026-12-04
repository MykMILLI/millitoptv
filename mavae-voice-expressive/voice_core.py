"""How Mavae says something: mood -> delivery settings, text -> breath-sized
phrases with natural pauses. Pure functions (no model), so they are tested
on any machine.

Chatterbox knobs: `exaggeration` is how much emotion (0.25 flat .. 2 wild;
0.5 neutral), `cfg_weight` is how tightly it follows the reference speaker's
pacing (lower = slower, more deliberate, which also balances high emotion),
`temperature` is variety from take to take."""
from __future__ import annotations

import re
from dataclasses import dataclass


@dataclass(frozen=True)
class Delivery:
    exaggeration: float
    cfg_weight: float
    temperature: float
    pause_ms: int  # after a sentence
    comma_ms: int  # after a clause that ends a phrase


MOODS: dict[str, Delivery] = {
    # Storytelling default: warm, unhurried, a little colour.
    'warm': Delivery(0.55, 0.42, 0.80, 300, 140),
    # Bedtime: softer and slower, longer breaths.
    'gentle': Delivery(0.40, 0.35, 0.72, 420, 180),
    'calm': Delivery(0.42, 0.38, 0.72, 380, 170),
    'sleepy': Delivery(0.35, 0.30, 0.70, 520, 220),
    'excited': Delivery(0.85, 0.30, 0.85, 220, 110),
    'playful': Delivery(0.70, 0.35, 0.85, 240, 120),
    'happy': Delivery(0.65, 0.38, 0.82, 260, 120),
    'curious': Delivery(0.60, 0.38, 0.82, 280, 130),
    'sad': Delivery(0.50, 0.32, 0.75, 460, 200),
    'sympathetic': Delivery(0.48, 0.34, 0.75, 400, 180),
    'scared': Delivery(0.70, 0.33, 0.85, 330, 150),
    'suspense': Delivery(0.60, 0.30, 0.78, 520, 220),
    'angry': Delivery(0.85, 0.40, 0.82, 260, 120),
    'proud': Delivery(0.65, 0.40, 0.80, 280, 130),
    'serious': Delivery(0.45, 0.45, 0.75, 320, 150),
    'teaching': Delivery(0.50, 0.45, 0.75, 340, 160),
}
DEFAULT_MOOD = 'warm'

_MAX_PHRASE = 160
_SENTENCE = re.compile(r'[^.!?\u2026]+(?:[.!?\u2026]+["\'\u201d\u2019)\]]*|$)')


def delivery(mood: str | None, intensity: float | None = None) -> Delivery:
    """Settings for a mood; `intensity` (0..1, default 0.5) nudges the emotion up or down."""
    base = MOODS.get(str(mood or '').strip().lower(), MOODS[DEFAULT_MOOD])
    if intensity is None:
        return base
    shift = (min(1.0, max(0.0, float(intensity))) - 0.5) * 0.4
    return Delivery(round(min(1.2, max(0.25, base.exaggeration + shift)), 3),
                    round(min(0.7, max(0.2, base.cfg_weight - shift / 2)), 3),
                    base.temperature, base.pause_ms, base.comma_ms)


def clean(text: str) -> str:
    """What should be spoken: no markup, no emoji, tidy spacing; ellipses kept (they shape the pause)."""
    text = re.sub(r'[\U0001F300-\U0001FAFF\u2600-\u27BF\u2B50\uFE0F]', '', str(text or ''))
    text = re.sub(r'[*_`#>~]+', '', text)
    text = re.sub(r'https?://\S+', 'the link', text)
    text = text.replace('...', '\u2026')
    return re.sub(r'\s+', ' ', text).strip()


def phrases(text: str, mood: str | None = None) -> list[tuple[str, int]]:
    """Breath-sized phrases, each with the pause (ms) that follows it.

    Short sentences are spoken on their own so each gets its own intonation;
    long ones are split at a comma/semicolon/dash. The pause depends on how
    the phrase ends: a trailing "..." is a long beat, a question or exclamation
    a little longer than a full stop, a clause break a short breath."""
    d = delivery(mood)
    out: list[tuple[str, int]] = []
    for sentence in (s.strip() for s in _SENTENCE.findall(clean(text))):
        if not sentence:
            continue
        pieces = [sentence]
        if len(sentence) > _MAX_PHRASE:
            pieces = _split_long(sentence)
        for i, piece in enumerate(pieces):
            last = i == len(pieces) - 1
            out.append((piece, _pause_after(piece, d) if last else d.comma_ms))
    if out:
        out[-1] = (out[-1][0], 0)
    return out


def _split_long(sentence: str) -> list[str]:
    parts: list[str] = []
    rest = sentence
    while len(rest) > _MAX_PHRASE:
        window = rest[:_MAX_PHRASE]
        cut = max(window.rfind(', '), window.rfind('; '), window.rfind(' \u2014 '), window.rfind(': '))
        if cut < _MAX_PHRASE // 3:
            cut = window.rfind(' ')
        if cut <= 0:
            cut = _MAX_PHRASE
        parts.append(rest[:cut + 1].strip())
        rest = rest[cut + 1:].strip()
    if rest:
        parts.append(rest)
    return parts


def _pause_after(phrase: str, d: Delivery) -> int:
    tail = phrase.rstrip('"\'\u201d\u2019)] ')
    if tail.endswith('\u2026'):
        return int(d.pause_ms * 1.6)
    if tail.endswith(('?', '!')):
        return int(d.pause_ms * 1.15)
    if tail.endswith((',', ';', ':', '\u2014')):
        return d.comma_ms
    return d.pause_ms


def voice_id(name: str | None) -> str | None:
    """Reference voices are files named like Kokoro voices (af_heart.wav)."""
    value = str(name or '').strip()
    return value if re.fullmatch(r'[a-z]{2}_[a-z]{2,20}', value) else None
