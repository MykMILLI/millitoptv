from voice_core import MOODS, clean, delivery, phrases, voice_id


def test_bedtime_is_softer_and_slower_than_excitement():
    gentle, excited = delivery('gentle'), delivery('excited')
    assert gentle.exaggeration < excited.exaggeration
    assert gentle.pause_ms > excited.pause_ms
    assert delivery('nonsense') == MOODS['warm']


def test_intensity_nudges_emotion_within_safe_limits():
    assert delivery('warm', 1.0).exaggeration > delivery('warm').exaggeration > delivery('warm', 0.0).exaggeration
    assert delivery('excited', 1.0).exaggeration <= 1.2


def test_each_sentence_is_its_own_phrase_with_a_pause_that_fits_its_ending():
    out = phrases('The moon rose. Finn looked up... "Did you see that?" he gasped!', 'warm')
    assert [p for p, _ in out] == ['The moon rose.', 'Finn looked up\u2026', '"Did you see that?"', 'he gasped!']
    pause = dict(out)
    assert pause['Finn looked up\u2026'] > pause['"Did you see that?"'] > pause['The moon rose.']
    assert out[-1][1] == 0


def test_long_sentences_break_at_a_clause_not_mid_phrase():
    long = ('Once upon a time, in a forest so old that even the trees had forgotten their names, '
            'there lived a small red fox who loved nothing more than counting the stars, one by one, every night.')
    out = phrases(long)
    assert len(out) >= 2 and all(len(p) <= 160 for p, _ in out)
    assert out[0][0].endswith(',')


def test_markup_and_emoji_are_not_read_aloud():
    assert clean('**Hello** 🌙 *yawns* see https://x.y') == 'Hello yawns see the link'


def test_only_kokoro_style_voice_names_are_used_as_references():
    assert voice_id('af_heart') == 'af_heart'
    assert voice_id('../secret') is None and voice_id('') is None
