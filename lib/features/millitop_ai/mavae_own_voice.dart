import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../../services/app_log.dart';
import '../../services/device_connection.dart';
import 'mavae_voice.dart';

/// The id of Mavae's own voice in the voice picker.
const mavaeOwnVoiceId = 'mavae|own';

/// Mavae's own voice, made on the MILLITOP server so she sounds the same in
/// MILLITOP TV (Android, Windows, web) and Home Hub.
const mavaeOwnVoice = MavaeTtsVoice(
  id: mavaeOwnVoiceId,
  name: "Mavae (her own voice)",
  locale: 'en-US',
  attributes: {'gender': 'female', 'quality': 'natural'},
);

const _femaleNames = [
  'ava', 'emma', 'jenny', 'aria', 'michelle', 'samantha', 'allison', 'susan', 'zira', 'hazel', 'libby', 'sonia',
  'natasha', 'clara', 'karen', 'moira', 'tessa', 'fiona', 'victoria', 'sara', 'eva', 'joanna', 'salli', 'kendra',
];
final _maleNames = RegExp(
  r'\b(david|mark|guy|george|james|daniel|alex|fred|ryan|eric|christopher|andrew|brian|roger|tony|thomas|male)\b',
  caseSensitive: false,
);

/// The best woman's voice this device has, for when Mavae's own voice can't
/// be reached. Null if it has none (the device then uses its default).
MavaeTtsVoice? mavaeFemaleBackupVoice(List<MavaeTtsVoice> voices) {
  int score(MavaeTtsVoice v) {
    final name = v.name.toLowerCase();
    if (_maleNames.hasMatch(name) && !v.likelyFemale) return -1;
    var s = 0;
    if (v.likelyFemale) s += 6;
    final i = _femaleNames.indexWhere((n) => RegExp('\\b$n\\b').hasMatch(name));
    if (i >= 0) s += 5 + (_femaleNames.length - i) ~/ 6;
    if (v.likelyWarm) s += 2;
    if (v.languageCode == 'en') s += 3;
    if (v.locale.toLowerCase() == 'en-us') s += 1;
    return s;
  }

  MavaeTtsVoice? best;
  var bestScore = 5; // must at least look female
  for (final v in voices) {
    if (v.id == mavaeOwnVoiceId) continue;
    final s = score(v);
    if (s > bestScore) {
      best = v;
      bestScore = s;
    }
  }
  return best;
}

/// Splits a reply into sentences to speak one after another (very short ones
/// are joined to the next, and there are at most six parts).
List<String> mavaeSentences(String text) {
  final raw = RegExp(r'[^.!?…]+(?:[.!?…]+["”’)\]]*|$)\s*')
      .allMatches(text)
      .map((m) => m.group(0)!.trim())
      .where((p) => p.isNotEmpty);
  final out = <String>[];
  for (final p in raw) {
    // Every sentence is its own clip: her expressive voice makes speech a bit
    // slower than it plays, so one long lumped clip would keep people waiting.
    if (out.isNotEmpty && out.last.length < 18) {
      out[out.length - 1] = '${out.last} $p';
    } else {
      out.add(p);
    }
  }
  return out.isEmpty ? [text] : out;
}

/// Plays one short clip and completes when it has finished.
abstract class MavaeClipPlayer {
  Future<void> play(Uri url, {required double volume});
  Future<void> stop();
}

class MediaKitClipPlayer implements MavaeClipPlayer {
  Player? _player;
  Completer<void>? _done;
  StreamSubscription<bool>? _completed;
  StreamSubscription<String>? _errors;

  @override
  Future<void> play(Uri url, {required double volume}) async {
    await stop();
    MediaKit.ensureInitialized();
    final player = Player();
    _player = player;
    final done = Completer<void>();
    _done = done;
    _completed = player.stream.completed.listen((finished) {
      if (finished && !done.isCompleted) done.complete();
    });
    _errors = player.stream.error.listen((message) {
      if (!done.isCompleted) done.completeError(StateError(message));
    });
    await player.setVolume(volume.clamp(0.0, 1.0).toDouble() * 100);
    await player.open(Media(url.toString()));
    try {
      await done.future.timeout(const Duration(minutes: 2));
    } finally {
      await _release(player);
    }
  }

  Future<void> _release(Player player) async {
    await _completed?.cancel();
    await _errors?.cancel();
    _completed = null;
    _errors = null;
    if (identical(_player, player)) _player = null;
    try {
      await player.dispose();
    } catch (_) {}
  }

  @override
  Future<void> stop() async {
    final player = _player;
    final done = _done;
    if (done != null && !done.isCompleted) done.complete();
    if (player != null) {
      try {
        await player.stop();
      } catch (_) {}
    }
  }
}

/// Speaks with Mavae's own voice when it's picked (the default), and with
/// the device's voices otherwise. If her voice can't be reached (offline,
/// server down) she still answers, in the device's best voice.
class MavaeOwnVoiceSynthesizer implements MavaeSpeechSynthesizer {
  MavaeOwnVoiceSynthesizer({
    MavaeSpeechSynthesizer? device,
    Future<Uri?> Function(String text)? speechUrl,
    MavaeClipPlayer? player,
  }) : _device = device ?? FlutterTtsSynthesizer(),
       _speechUrl = speechUrl ?? DeviceConnection.instance.mavaeSpeechUrl,
       _player = player ?? MediaKitClipPlayer();

  final MavaeSpeechSynthesizer _device;
  final Future<Uri?> Function(String text) _speechUrl;
  final MavaeClipPlayer _player;
  VoidCallback? _onStart;
  VoidCallback? _onComplete;
  bool _useOwn = true;
  List<MavaeTtsVoice> _deviceVoices = const [];
  double _volume = 1.0;
  int _token = 0;

  @override
  Future<bool> initialize({
    required VoidCallback onStart,
    required VoidCallback onComplete,
    required void Function(String message) onError,
  }) async {
    _onStart = onStart;
    _onComplete = onComplete;
    await _device.initialize(
      onStart: onStart,
      onComplete: onComplete,
      onError: onError,
    );
    // Her own voice works even where the device has no speech engine.
    return true;
  }

  @override
  Future<List<MavaeTtsVoice>> listVoices() async {
    var deviceVoices = const <MavaeTtsVoice>[];
    try {
      deviceVoices = await _device.listVoices();
    } catch (error) {
      AppLog.warn(LogCategory.app, 'Device voices unavailable; Mavae keeps her own voice', error: error);
    }
    _deviceVoices = deviceVoices;
    return [mavaeOwnVoice, ...deviceVoices];
  }

  @override
  Future<void> applyVoiceSettings({
    required MavaeTtsVoice? voice,
    required double rate,
    required double volume,
    required double pitch,
    required bool usePitch,
  }) async {
    _useOwn = voice == null || voice.id == mavaeOwnVoiceId;
    _volume = volume;
    try {
      await _device.applyVoiceSettings(
        // Her backup is always a woman's voice, never the device default.
        voice: _useOwn ? mavaeFemaleBackupVoice(_deviceVoices) : voice,
        rate: rate,
        volume: volume,
        pitch: pitch,
        usePitch: usePitch,
      );
    } catch (_) {
      // Settings for the fallback voice only.
    }
  }

  @override
  bool get supportsPitch => _device.supportsPitch;

  /// Speaks a sentence at a time: the first (short) sentence starts playing
  /// as soon as it's ready while the next one is being made, so she starts
  /// talking almost right away.
  @override
  Future<void> speak(String text) async {
    final token = ++_token;
    if (!_useOwn) {
      await _device.speak(text);
      return;
    }
    final parts = mavaeSentences(text);
    var next = _speechUrl(parts.first);
    var started = false;
    try {
      for (var i = 0; i < parts.length; i++) {
        final url = await next;
        if (token != _token) return; // stopped or replaced
        if (url == null) {
          if (started) _onComplete?.call();
          started = false;
          await _device.speak(parts.sublist(i).join(' '));
          return;
        }
        if (i + 1 < parts.length) next = _speechUrl(parts[i + 1]);
        if (!started) {
          started = true;
          _onStart?.call();
        }
        try {
          await _player.play(url, volume: _volume);
        } catch (error) {
          AppLog.warn(LogCategory.app, "Mavae's voice clip did not play; using the device voice", error: error);
          if (token != _token) return;
          _onComplete?.call();
          started = false;
          await _device.speak(parts.sublist(i).join(' '));
          return;
        }
        if (token != _token) return;
      }
    } finally {
      if (started) _onComplete?.call();
    }
  }

  @override
  Future<void> stop() async {
    _token++;
    await _player.stop();
    await _device.stop();
  }
}
