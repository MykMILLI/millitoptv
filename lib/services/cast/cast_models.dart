import 'dart:async';

/// A Cast receiver found on the network (Chromecast, Google TV, Nest Hub,
/// Cast-enabled speakers and TVs).
class CastDeviceInfo {
  const CastDeviceInfo({
    required this.id,
    required this.name,
    this.model,
    this.handle,
  });

  final String id;
  final String name;
  final String? model;

  /// Backend-specific object handed back to [CastBackend.connect].
  final Object? handle;
}

/// One thing to play on the receiver.
class CastItem {
  const CastItem({
    required this.url,
    required this.title,
    this.subtitle,
    this.artist,
    this.album,
    this.posterUrl,
    this.live = false,
    this.audioOnly = false,
    this.duration,
  });

  final String url;
  final String title;
  final String? subtitle;
  final String? artist;
  final String? album;
  final String? posterUrl;
  final bool live;
  final bool audioOnly;
  final Duration? duration;
}

enum CastPlayback { idle, loading, buffering, playing, paused }

class CastRemoteState {
  const CastRemoteState({
    this.playback = CastPlayback.idle,
    this.position = Duration.zero,
  });

  final CastPlayback playback;
  final Duration position;
}

/// Marks a backend whose list of receivers is the platform's own picker (the
/// browser's Cast dialog), so the app has no device list to show and must
/// call [CastBackend.connect] straight from a tap.
abstract interface class NativePickerBackend {}

/// The only layer that touches the Cast plugin, so the rest of the app (and
/// the web and Windows builds) never import it.
abstract class CastBackend {
  /// False where the platform has no Cast sender (desktop, iOS, or a browser
  /// that is not Chromium based).
  bool get available;

  Future<void> initialize();

  Stream<List<CastDeviceInfo>> get devices;
  Future<void> startDiscovery();
  Future<void> stopDiscovery();

  bool get connected;
  String? get connectedName;

  /// Emits whenever a session connects or ends.
  Stream<bool> get connectionChanges;
  Future<bool> connect(CastDeviceInfo device);
  Future<void> disconnect();

  Future<void> load(
    CastItem item, {
    Duration position = Duration.zero,
    bool autoPlay = true,
    String? contentType,
  });
  Future<void> play();
  Future<void> pause();
  Future<void> stop();
  Future<void> seek(Duration position);
  void setVolume(double volume);

  Stream<CastRemoteState> get remoteState;
}
