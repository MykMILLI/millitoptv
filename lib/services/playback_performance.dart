import 'package:millitop_tv/services/android_tv_platform.dart';
import 'package:millitop_tv/services/io_compat.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:millitop_tv/services/app_log.dart';
// ignore: unused_import
import 'package:millitop_tv/services/mpv_property_access.dart';

enum HardwareDecodingMode { auto, enabled, disabled }

class PlaybackPerformanceSettings {
  final HardwareDecodingMode hardwareDecoding;
  final bool androidAggressiveMode;
  final int desktopBufferMb;
  final int androidBufferMb;

  const PlaybackPerformanceSettings({
    this.hardwareDecoding = HardwareDecodingMode.auto,
    this.androidAggressiveMode = true,
    this.desktopBufferMb = 64,
    this.androidBufferMb = 96,
  });

  bool get canTuneHardwareDecoding => Platform.isWindows || Platform.isAndroid;

  PlaybackPerformanceSettings copyWith({
    HardwareDecodingMode? hardwareDecoding,
    bool? androidAggressiveMode,
    int? desktopBufferMb,
    int? androidBufferMb,
  }) {
    return PlaybackPerformanceSettings(
      hardwareDecoding: hardwareDecoding ?? this.hardwareDecoding,
      androidAggressiveMode:
          androidAggressiveMode ?? this.androidAggressiveMode,
      desktopBufferMb: desktopBufferMb ?? this.desktopBufferMb,
      androidBufferMb: androidBufferMb ?? this.androidBufferMb,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'hardwareDecoding': switch (hardwareDecoding) {
        HardwareDecodingMode.auto => 'auto',
        HardwareDecodingMode.enabled => 'enabled',
        HardwareDecodingMode.disabled => 'disabled',
      },
      'androidAggressiveMode': androidAggressiveMode,
      'desktopBufferMb': desktopBufferMb,
      'androidBufferMb': androidBufferMb,
    };
  }

  static PlaybackPerformanceSettings fromJson(Map<String, dynamic> json) {
    final mode = switch (json['hardwareDecoding']?.toString().trim()) {
      'enabled' => HardwareDecodingMode.enabled,
      'disabled' => HardwareDecodingMode.disabled,
      _ => HardwareDecodingMode.auto,
    };

    int bufferMb(dynamic value, int fallback) {
      final parsed = int.tryParse(value?.toString() ?? '');
      if (parsed == null || parsed < 16 || parsed > 512) {
        return fallback;
      }
      return parsed;
    }

    return PlaybackPerformanceSettings(
      hardwareDecoding: mode,
      androidAggressiveMode: json['androidAggressiveMode'] != false,
      desktopBufferMb: bufferMb(json['desktopBufferMb'], 64),
      androidBufferMb: bufferMb(json['androidBufferMb'], 96),
    );
  }
}

/// Most memory (MB) the video cache may use on a TV box. These are mostly
/// 32-bit processes on 2-3 GB devices; with the 96 MB default the app was
/// already near 500 MB when Live TV opened, and Android ended it with a native
/// crash a few seconds after playback started.
const int tvBufferCapMb = 48;

PlayerConfiguration playerConfigurationFor(
  PlaybackPerformanceSettings settings, {
  bool? tv,
}) {
  var bufferMb = Platform.isAndroid
      ? settings.androidBufferMb
      : settings.desktopBufferMb;
  if ((tv ?? AndroidTvPlatform.instance.isTv) && bufferMb > tvBufferCapMb) {
    bufferMb = tvBufferCapMb;
  }
  return PlayerConfiguration(
    bufferSize: bufferMb * 1024 * 1024,
    // Warnings carry the network details (connection reset, HTTP errors)
    // that playback diagnostics records.
    logLevel: MPVLogLevel.warn,
  );
}

/// The hardware decoder mode Android TV boxes use.
///
/// The player library's Android default (`auto-safe`) picks `mediacodec`,
/// which hands decoded frames straight to a video surface. On many TV boxes
/// the decoder starts before that surface exists and logs
/// "h264_mediacodec: Both surface and native_window are NULL"; the player
/// then falls back to software decoding, which is far too slow for live
/// sports. `mediacodec-copy` still decodes in hardware but copies frames
/// back, so it does not need the surface at start-up.
const String tvHardwareDecoder = 'mediacodec-copy';

/// [tvHardwareDecoder] on Android TV unless hardware decoding is switched
/// off in the settings; null everywhere else (the library's own default).
String? tvHardwareDecoderFor(PlaybackPerformanceSettings? settings, {bool? tv}) {
  if (!Platform.isAndroid || !(tv ?? AndroidTvPlatform.instance.isTv)) {
    return null;
  }
  if (settings?.hardwareDecoding == HardwareDecodingMode.disabled) {
    return null;
  }
  return _tvDecoderLadder[_learnedRung];
}

/// Decoder modes tried in order on a TV box. On some boxes the first two log
/// "h264_mediacodec: Both surface and native_window are NULL" and mpv drops
/// to software decoding, so playback tries the next mode until one really
/// decodes in hardware, and later players start with the mode that worked.
const List<String> _tvDecoderLadder = [tvHardwareDecoder, 'mediacodec', 'no'];
int _learnedRung = 0;
final Expando<int> _decoderRung = Expando<int>('decoderRung');
final Expando<DateTime> _decoderSince = Expando<DateTime>('decoderSince');

/// Resets what was learned (for tests).
void resetTvDecoderLearningForTest() => _learnedRung = 0;

Future<void> _tuneSoftwareDecoding(NativePlayer platform) async {
  for (final entry in const {
    'vd-lavc-fast': 'yes',
    'vd-lavc-skiploopfilter': 'all',
    'vd-lavc-threads': '4',
  }.entries) {
    try {
      await platform.setProperty(entry.key, entry.value);
    } catch (_) {}
  }
}

/// Called while a video plays. When the decoder in use is not hardware and
/// the box is a TV, switches to the next mode in [_tvDecoderLadder].
Future<void> _adaptTvDecoder(
  Player player,
  NativePlayer platform,
  bool hardwareActive,
  PlaybackPerformanceSettings settings,
) async {
  if (tvHardwareDecoderFor(settings) == null) return;
  if ((player.state.width ?? 0) == 0 || !player.state.playing) return;
  final rung = _decoderRung[player] ?? _learnedRung;
  if (hardwareActive) {
    _learnedRung = rung;
    _decoderRung[player] = rung;
    return;
  }
  final since = _decoderSince[player];
  final now = DateTime.now();
  if (since == null) {
    _decoderSince[player] = now;
    return;
  }
  if (now.difference(since) < const Duration(seconds: 6)) return;
  final next = rung + 1;
  if (next >= _tvDecoderLadder.length) return;
  final mode = _tvDecoderLadder[next];
  _decoderRung[player] = next;
  _decoderSince[player] = now;
  try {
    await platform.setProperty('hwdec', mode);
    if (mode == 'no') {
      _learnedRung = next;
      await _tuneSoftwareDecoding(platform);
    }
    AppLog.warn(
      LogCategory.playback,
      'Video decoder: trying $mode',
      details: {'previous': _tvDecoderLadder[rung]},
    );
  } catch (_) {}
}

/// Use for every [VideoController] that plays video, so the decoder choice
/// is made when the controller is created (it would overwrite a property
/// set earlier).
VideoControllerConfiguration videoControllerConfigurationFor([
  PlaybackPerformanceSettings? settings,
]) {
  final hwdec = tvHardwareDecoderFor(settings);
  return hwdec == null
      ? const VideoControllerConfiguration()
      : VideoControllerConfiguration(hwdec: hwdec);
}

Future<void> applyNativePlaybackPerformance(
  Player player,
  PlaybackPerformanceSettings settings,
) async {
  final platform = player.platform;
  if (platform is! NativePlayer) {
    return;
  }

  final hwdec =
      tvHardwareDecoderFor(settings) ??
      switch (settings.hardwareDecoding) {
        HardwareDecodingMode.auto => 'auto-safe',
        HardwareDecodingMode.enabled => 'yes',
        HardwareDecodingMode.disabled => 'no',
      };
  await platform.setProperty('hwdec', hwdec);

  if (Platform.isAndroid && AndroidTvPlatform.instance.isTv) {
    // Cheap scalers and no post-processing: a TV box's GPU and CPU are
    // already busy with live 1080p.
    for (final entry in const {
      'scale': 'bilinear',
      'cscale': 'bilinear',
      'dscale': 'bilinear',
      'correct-downscaling': 'no',
      'linear-downscaling': 'no',
      'sigmoid-upscaling': 'no',
      'deband': 'no',
      'interpolation': 'no',
    }.entries) {
      try {
        await platform.setProperty(entry.key, entry.value);
      } catch (_) {}
    }
    if (hwdec == 'no') await _tuneSoftwareDecoding(platform);
  }

  if (Platform.isAndroid) {
    await platform.setProperty(
      'framedrop',
      settings.androidAggressiveMode ? 'vo' : 'decoder',
    );
    await platform.setProperty(
      'vd-lavc-skiploopfilter',
      settings.androidAggressiveMode ? 'nonkey' : 'default',
    );
    await platform.setProperty('video-sync', 'audio');
  }
}

/// Makes network playback hold up on cellular (5G/LTE) connections.
///
/// Wi-Fi rarely drops a connection, so mpv's defaults are fine there. On
/// cellular the link stalls or resets every so often (tower hand-offs, NAT
/// timeouts); without these settings a live stream simply ends and the app
/// has to start over, which a 1-connection Xtream account often refuses.
/// * reconnect: ffmpeg reopens the same stream itself, in the background;
/// * buffer ahead: keep more video in memory to ride out slow patches;
/// * start/resume only once a couple of seconds are buffered, so short dips
///   don't turn into stutter.
Future<void> applyNetworkResilience(Player player, {required bool live}) async {
  final platform = player.platform;
  if (platform is! NativePlayer) {
    return;
  }
  Future<void> set(String name, String value) async {
    try {
      await platform.setProperty(name, value);
    } catch (_) {
      // Older libmpv builds may not know an option; the rest still apply.
    }
  }

  await set(
    'stream-lavf-o',
    'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,'
        'reconnect_delay_max=4,rw_timeout=15000000',
  );
  await set('network-timeout', '20');
  await set('cache', 'yes');
  if (Platform.isAndroid) {
    // The player library turns the disk cache on with nowhere to write it,
    // which logs "Failed to create file cache." on every open. Memory only.
    await set('cache-on-disk', 'no');
  }
  await set('cache-secs', live ? '30' : '120');
  await set('demuxer-readahead-secs', live ? '10' : '30');
  await set('cache-pause', 'yes');
  await set('cache-pause-initial', 'yes');
  await set('cache-pause-wait', live ? '2' : '3');
}

/// Sets up the music player for phones: it rides out mobile-data drops the
/// way video does, and uses Android's current audio output.
Future<void> applyMusicPlaybackSetup(Player player) async {
  final platform = player.platform;
  if (platform is! NativePlayer) {
    return;
  }
  // Without this the music player had a 5 second network timeout and no
  // reconnect, so a short stall ended the song and the next one started.
  await applyNetworkResilience(player, live: false);
  Future<void> set(String name, String value) async {
    try {
      await platform.setProperty(name, value);
    } catch (_) {}
  }

  // Songs should start at once rather than wait for a few seconds of buffer.
  await set('cache-pause-initial', 'no');
  await set('cache-pause-wait', '1');
  if (Platform.isAndroid) {
    // AudioTrack is Android's supported output. OpenSL ES, the library's
    // default, is deprecated; it stays as the fallback.
    await set('ao', 'audiotrack,opensles');
  }
}

/// The audio output mpv is really using ("audiotrack", "opensles"), for
/// diagnosing silence. Empty when unknown.
Future<String> currentAudioOutput(Player player) async {
  final platform = player.platform;
  if (platform is! NativePlayer) {
    return '';
  }
  try {
    return (await platform.getProperty('current-ao')).trim();
  } catch (_) {
    return '';
  }
}

final Expando<String> _loggedDecoder = Expando<String>('loggedDecoder');

/// Records which decoder is really running (once per change per player), so
/// choppy playback can be traced to software decoding from the log.
void _logActiveDecoder(
  Player player,
  String current,
  bool hardware,
  PlaybackPerformanceSettings settings,
) {
  final shown = current.isEmpty ? 'none' : current;
  if (_loggedDecoder[player] == shown) {
    return;
  }
  _loggedDecoder[player] = shown;
  final details = <String, Object?>{
    'hwdec-current': shown,
    'requested': tvHardwareDecoderFor(settings) ?? settings.hardwareDecoding.name,
    'tv': AndroidTvPlatform.instance.isTv,
  };
  if (hardware) {
    AppLog.info(LogCategory.playback, 'Video decoder: hardware', details: details);
  } else {
    AppLog.warn(
      LogCategory.playback,
      'Video decoder: software (may stutter on live sports)',
      details: details,
    );
  }
}

Future<String> playbackEngineStatusLabel(
  Player player,
  PlaybackPerformanceSettings settings,
) async {
  final platform = player.platform;
  if (platform is! NativePlayer) {
    return 'GPU decode: unavailable';
  }
  String current = '';
  try {
    current = (await platform.getProperty('hwdec-current')).trim().toLowerCase();
  } catch (_) {
    return 'GPU decode: unavailable';
  }
  final active =
      current.isNotEmpty &&
      current != 'no' &&
      current != 'null' &&
      current != 'unknown';
  _logActiveDecoder(player, current, active, settings);
  await _adaptTvDecoder(player, platform, active, settings);
  switch (settings.hardwareDecoding) {
    case HardwareDecodingMode.disabled:
      return active ? 'GPU decode: active' : 'GPU decode: disabled';
    case HardwareDecodingMode.enabled:
      return active ? 'GPU decode: active' : 'GPU decode: fallback';
    case HardwareDecodingMode.auto:
      return active ? 'GPU decode: active' : 'GPU decode: fallback';
  }
}
