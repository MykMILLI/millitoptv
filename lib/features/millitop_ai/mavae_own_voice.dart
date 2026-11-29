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
        voice: _useOwn ? null : voice,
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

  @override
  Future<void> speak(String text) async {
    final token = ++_token;
    if (_useOwn) {
      final url = await _speechUrl(text);
      if (token != _token) return; // stopped or replaced while fetching
      if (url != null) {
        _onStart?.call();
        try {
          await _player.play(url, volume: _volume);
          return;
        } catch (error) {
          AppLog.warn(LogCategory.app, "Mavae's voice clip did not play; using the device voice", error: error);
          if (token != _token) return;
        } finally {
          _onComplete?.call();
        }
      }
    }
    await _device.speak(text);
  }

  @override
  Future<void> stop() async {
    _token++;
    await _player.stop();
    await _device.stop();
  }
}
