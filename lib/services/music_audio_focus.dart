import 'dart:async';

import 'package:audio_session/audio_session.dart';

import 'app_log.dart';

/// What music should do when Android reports another app's audio.
enum MusicFocusAction {
  /// Keep playing (the system lowers the volume for short sounds itself).
  none,

  /// Pause, and continue when the other audio ends (calls, navigation).
  pauseAndResumeLater,

  /// Pause and stay paused: another app took over playback.
  pauseForGood,

  /// The short interruption ended; continue.
  resume,
}

/// Decides how music reacts to an audio-focus change.
///
/// [resumeOnGain] is true while music is paused only because of a short
/// interruption. A pause the listener asked for is never undone.
MusicFocusAction decideMusicFocusAction({
  required bool begin,
  required AudioInterruptionType type,
  required bool playing,
  required bool resumeOnGain,
}) {
  if (begin) {
    switch (type) {
      case AudioInterruptionType.duck:
        return MusicFocusAction.none;
      case AudioInterruptionType.pause:
        return playing || resumeOnGain
            ? MusicFocusAction.pauseAndResumeLater
            : MusicFocusAction.none;
      case AudioInterruptionType.unknown:
        return MusicFocusAction.pauseForGood;
    }
  }
  if (type == AudioInterruptionType.pause && resumeOnGain && !playing) {
    return MusicFocusAction.resume;
  }
  return MusicFocusAction.none;
}

/// Audio focus for music. Asking Android for focus before playing is what
/// makes other music apps pause when MILLITOP TV starts, and makes MILLITOP TV
/// pause when another app starts, instead of both playing at once.
class MusicAudioFocus {
  MusicAudioFocus._();
  static final MusicAudioFocus instance = MusicAudioFocus._();

  /// Pauses and resumes whichever player is active. Set by the music player.
  Future<void> Function(String reason)? pausePlayback;
  Future<void> Function(String reason)? resumePlayback;
  bool Function()? isPlaying;

  bool _listening = false;
  bool _unsupported = false;
  bool _resumeOnGain = false;
  bool _held = false;

  /// Whether music currently believes it holds audio focus.
  bool get held => _held;

  /// Asks for audio focus. Returns false only when Android refuses, which
  /// happens during a phone call; playback must not start then.
  Future<bool> acquire(String reason) async {
    _resumeOnGain = false;
    if (_unsupported) {
      return true;
    }
    try {
      final session = await AudioSession.instance;
      // Mavae's voice reconfigures the shared session for speech, so music
      // sets its own configuration each time it starts.
      await session.configure(const AudioSessionConfiguration.music());
      _listen(session);
      final granted = await session.setActive(true);
      _held = granted;
      AppLog.event(
        'music.audio_focus.request',
        props: {'reason': reason, 'granted': granted},
      );
      if (!granted) {
        AppLog.warn(
          LogCategory.playback,
          'Android refused audio focus for music.',
          details: {'reason': reason},
        );
      }
      return granted;
    } catch (error) {
      // Platforms without audio focus (Windows, web): nothing to coordinate.
      _unsupported = true;
      AppLog.debug(
        LogCategory.playback,
        'Audio focus is not available on this platform.',
        details: {'error': error.toString()},
      );
      return true;
    }
  }

  /// Gives focus back so another app's paused audio can continue.
  Future<void> release(String reason) async {
    _resumeOnGain = false;
    if (_unsupported || !_held) {
      return;
    }
    _held = false;
    try {
      final session = await AudioSession.instance;
      await session.setActive(false);
      AppLog.event('music.audio_focus.release', props: {'reason': reason});
    } catch (_) {}
  }

  /// The listener paused or resumed by hand, so an interruption ending must
  /// not change that.
  void listenerTookControl() => _resumeOnGain = false;

  void _listen(AudioSession session) {
    if (_listening) {
      return;
    }
    _listening = true;
    session.interruptionEventStream.listen(_onInterruption);
    session.becomingNoisyEventStream.listen((_) {
      // Headphones unplugged or Bluetooth dropped: never blast the speaker.
      _resumeOnGain = false;
      AppLog.event(
        'music.audio_focus.becoming_noisy',
        props: {'playing': isPlaying?.call() ?? false},
      );
      unawaited(_pause('becoming_noisy'));
    });
  }

  void _onInterruption(AudioInterruptionEvent event) {
    final playing = isPlaying?.call() ?? false;
    final action = decideMusicFocusAction(
      begin: event.begin,
      type: event.type,
      playing: playing,
      resumeOnGain: _resumeOnGain,
    );
    AppLog.event(
      'music.audio_focus.change',
      props: {
        'begin': event.begin,
        'type': event.type.name,
        'playing': playing,
        'resumeOnGain': _resumeOnGain,
        'action': action.name,
      },
    );
    switch (action) {
      case MusicFocusAction.none:
        break;
      case MusicFocusAction.pauseAndResumeLater:
        _resumeOnGain = true;
        unawaited(_pause('focus_lost_briefly'));
      case MusicFocusAction.pauseForGood:
        _resumeOnGain = false;
        _held = false;
        unawaited(_pause('focus_lost_to_another_app'));
      case MusicFocusAction.resume:
        _resumeOnGain = false;
        unawaited(_resume('focus_regained'));
    }
  }

  Future<void> _pause(String reason) async {
    try {
      await pausePlayback?.call(reason);
    } catch (error) {
      AppLog.warn(
        LogCategory.playback,
        'Music did not pause for an audio-focus change.',
        error: error,
        details: {'reason': reason},
      );
    }
  }

  Future<void> _resume(String reason) async {
    try {
      await resumePlayback?.call(reason);
    } catch (error) {
      AppLog.warn(
        LogCategory.playback,
        'Music did not resume after an interruption.',
        error: error,
        details: {'reason': reason},
      );
    }
  }
}
