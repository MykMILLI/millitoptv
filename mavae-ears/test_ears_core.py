"""Tests for Mavae's ears (numpy only; speech and voice models are faked)."""
import numpy as np
import pytest

from ears_core import RATE, EnrollError, Listener, Segmenter, Settings, VoiceBook, find_wake, strip_wake


def tone(hz, seconds, amp=4000, seed=0):
    t = np.arange(int(RATE * seconds)) / RATE
    rng = np.random.default_rng(seed)
    return (amp * np.sin(2 * np.pi * hz * t) + rng.normal(0, 60, t.size)).astype(np.int16)


def quiet(seconds):
    return np.random.default_rng(1).normal(0, 40, int(RATE * seconds)).astype(np.int16)


def embed(audio):
    """Fake voiceprint: where the energy is in the spectrum."""
    spec = np.abs(np.fft.rfft(audio.astype(np.float32)[: RATE // 2]))
    bins = np.array([b.mean() for b in np.array_split(spec, 32)])
    return np.clip(bins - np.median(bins), 0, None) + 1e-6


def test_wake_words():
    assert find_wake('Hey Mavae, turn on the lights.') == 'turn on the lights'
    assert find_wake('hey mavey') == ''
    assert find_wake('Hey Marvae, lights off') == 'lights off'
    assert find_wake('hey ma vai') == ''
    assert find_wake('Hey maybe what time is it') == 'what time is it'
    assert find_wake('Maybe later') is None
    assert find_wake('Mavae what time is it') is None
    assert find_wake('Mavae what time is it', allow_name_only=True) == 'what time is it'
    assert find_wake('turn on the lights') is None
    assert strip_wake('Hey Mavae turn it off') == 'turn it off'
    assert strip_wake('turn it off') == 'turn it off'


def test_segmenter_finds_phrases():
    seg = Segmenter()
    audio = np.concatenate([quiet(1), tone(300, 1.2), quiet(1), tone(500, 0.8), quiet(1)])
    phrases = []
    for i in range(0, len(audio), 1600):
        phrases += seg.feed(audio[i:i + 1600].tobytes())
    assert len(phrases) == 2
    assert 1.0 < len(phrases[0]) / RATE < 2.4


def test_voicebook_enrolls_and_recognizes(tmp_path):
    book = VoiceBook(str(tmp_path), embed, threshold=0.8, margin=0.02)
    book.enroll('h1', 'Avery', [tone(300, 3, seed=s) for s in range(4)])
    book.enroll('h1', 'Mykal', [tone(1200, 3, seed=s) for s in range(4)])
    assert book.identify('h1', tone(300, 2, seed=9))[0] == 'Avery'
    assert book.identify('h1', tone(1200, 2, seed=9))[0] == 'Mykal'
    assert book.identify('h1', tone(5000, 2))[0] is None
    assert [p['person'] for p in book.people('h1')] == ['Avery', 'Mykal']
    assert book.people('h2') == []
    assert book.forget('h1', 'Mykal') is True
    with pytest.raises(EnrollError):
        book.enroll('h1', 'Harley', [tone(400, 1)])  # too little
    with pytest.raises(EnrollError):
        book.enroll('h1', 'Harley', [tone(300, 3), tone(300, 3), tone(3000, 3)])  # someone else in one take
    with pytest.raises(EnrollError):
        book.enroll('../etc', 'x', [tone(300, 3)] * 3)


class FakeWhisper:
    def __init__(self, texts):
        self.texts = list(texts)
        self.calls = []

    def __call__(self, audio, quick):
        self.calls.append(quick)
        return self.texts.pop(0) if self.texts else ''


def run(listener, *chunks):
    events = []
    for audio in chunks:
        for i in range(0, len(audio), 1600):
            events += listener.feed(audio[i:i + 1600].tobytes())
    return events


def test_hey_mavae_with_a_request_in_one_breath(tmp_path):
    book = VoiceBook(str(tmp_path), embed, threshold=0.8)
    whisper = FakeWhisper(['Hey Mavae turn on the lights', 'Hey Mavae, turn on the living room lights.'])
    ev = run(Listener('h1', book, whisper), quiet(0.5), tone(300, 2), quiet(1))
    assert ev[0]['type'] == 'wake'
    assert ev[1] == {'type': 'heard', 'text': 'turn on the living room lights', 'speaker': None, 'confidence': 0.0, 'wake': True}
    assert whisper.calls == [True, False]  # quick check, then a careful listen


def test_wake_then_request_and_who_said_it(tmp_path):
    book = VoiceBook(str(tmp_path), embed, threshold=0.8, margin=0.02)
    book.enroll('h1', 'Harley', [tone(300, 3, seed=s) for s in range(4)])
    book.enroll('h1', 'Rachel', [tone(1500, 3, seed=s) for s in range(4)])
    whisper = FakeWhisper(['Hey Mavae.', 'how many stars do I have'])
    listener = Listener('h1', book, whisper)
    ev = run(listener, tone(300, 1), quiet(1))
    assert ev == [{'type': 'wake', 'speaker': 'Harley'}]
    ev = run(listener, tone(300, 1.5), quiet(1))
    assert ev[0]['text'] == 'how many stars do I have'
    assert ev[0]['speaker'] == 'Harley'


def test_unknown_voices_and_the_tv_are_ignored(tmp_path):
    book = VoiceBook(str(tmp_path), embed, threshold=0.8, margin=0.02)
    book.enroll('h1', 'Mykal', [tone(1200, 3, seed=s) for s in range(4)])
    whisper = FakeWhisper(['Hey Mavae what time is it'])
    assert run(Listener('h1', book, whisper), tone(300, 1.5), quiet(1)) == []
    # Long talk (a TV show) is never checked for the wake word.
    whisper = FakeWhisper(['Hey Mavae'])
    assert run(Listener('h1', book, whisper), tone(1200, 7), quiet(1)) == []
    assert whisper.calls == []


def test_push_to_talk_and_timeout(tmp_path):
    book = VoiceBook(str(tmp_path), embed)
    t = [0.0]
    listener = Listener('h1', book, FakeWhisper(['add milk to groceries']), clock=lambda: t[0])
    assert listener.push_to_talk() == [{'type': 'listening'}]
    ev = run(listener, tone(400, 1), quiet(1.2))
    assert ev[0]['text'] == 'add milk to groceries' and ev[0]['wake'] is True
    listener.push_to_talk()
    t[0] = 10.0
    assert run(listener, quiet(0.2)) == [{'type': 'timeout'}]
    assert listener.mode == 'idle'


def test_a_trained_wake_model_takes_over(tmp_path):
    book = VoiceBook(str(tmp_path), embed)
    fired = iter([True])
    listener = Listener('h1', book, FakeWhisper(['Mavae, open the calendar']), wake_model=lambda pcm: next(fired, False))
    ev = run(listener, tone(400, 1.2), quiet(1.2))
    assert ev[0] == {'type': 'wake'}
    assert ev[1]['text'] == 'open the calendar'


def test_settings_name_only(tmp_path):
    book = VoiceBook(str(tmp_path), embed)
    listener = Listener('h1', book, FakeWhisper(['Mavae what time is it', 'Mavae what time is it']), settings=Settings(allow_name_only=True))
    ev = run(listener, tone(400, 1.2), quiet(1))
    assert ev[-1]['text'] == 'what time is it'


def test_more_recordings_add_to_a_voice_and_the_wrong_voice_is_refused(tmp_path):
    book = VoiceBook(str(tmp_path), embed, threshold=0.8, margin=0.02)
    first = book.enroll('h1', 'Rachel', [tone(300, 3, seed=s) for s in range(4)])
    again = book.enroll('h1', 'Rachel', [tone(310, 3, seed=s) for s in range(10, 14)])
    assert first['samples'] == 4 and again['samples'] == 8 and again['added'] == 4
    assert book.people('h1')[0]['samples'] == 8
    with pytest.raises(EnrollError):
        book.enroll('h1', 'Rachel', [tone(3000, 3, seed=s) for s in range(4)])  # someone else's voice
    book.enroll('h1', 'Rachel', [tone(3000, 3, seed=s) for s in range(4)], add=False)  # start over is allowed
    assert book.people('h1')[0]['samples'] == 4
    for _ in range(8):
        book.enroll('h1', 'Rachel', [tone(3000, 3, seed=s) for s in range(4)])
    assert book.people('h1')[0]['samples'] == VoiceBook.MAX_SAMPLES


def test_voices_saved_before_recordings_were_kept_still_work(tmp_path):
    import json, os
    book = VoiceBook(str(tmp_path), embed, threshold=0.8, margin=0.02)
    book.enroll('h1', 'Mykal', [tone(1200, 3, seed=s) for s in range(4)])
    path = os.path.join(str(tmp_path), 'h1.json')
    data = json.load(open(path))
    data['Mykal'].pop('each')  # the old format
    json.dump(data, open(path, 'w'))
    assert book.identify('h1', tone(1200, 2, seed=9))[0] == 'Mykal'
    assert book.enroll('h1', 'Mykal', [tone(1200, 3, seed=s) for s in range(20, 24)])['samples'] == 5


def test_a_voice_learns_new_microphones_and_her_own_person_counts_on_their_device(tmp_path):
    book = VoiceBook(str(tmp_path), embed, threshold=0.8, margin=0.02)
    book.enroll('h1', 'Avery', [tone(300, 3, seed=s) for s in range(4)])
    book.enroll('h1', 'Mykal', [tone(1200, 3, seed=s) for s in range(4)])
    # Mykal through a phone mic: sounds a bit different from when he trained her
    phone = (tone(1200, 2, seed=5).astype(np.int32) + tone(1900, 2, amp=3500, seed=6)).clip(-32000, 32000).astype(np.int16)
    assert book.match('h1', phone)['who'] is None                     # not a clear match for anyone
    on_his_phone = book.match('h1', phone, owner='Mykal')
    assert on_his_phone['who'] == 'Mykal' and on_his_phone.get('owner') is True   # his own signed-in device
    assert book.match('h1', phone, owner='Avery')['who'] is None       # someone else's device: no
    assert book.learn('h1', 'Mykal', on_his_phone['embedding']) is True
    assert book.match('h1', phone)['who'] == 'Mykal'                    # learned: now a clear match anywhere
    assert book.learn('h1', 'Nobody', on_his_phone['embedding']) is False
    assert [p['samples'] for p in book.people('h1')] == [4, 4]        # training recordings are never replaced
