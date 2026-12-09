import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';

import 'cast_models.dart';

CastBackend createCastBackend() => GoogleCastBackend();

/// Google Cast through `flutter_chrome_cast`, Android only: that is the phone
/// and tablet target, and the Android classes are the ones this app builds.
class GoogleCastBackend implements CastBackend {
  bool _initialized = false;

  @override
  bool get available =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<void> initialize() async {
    if (!available || _initialized) {
      return;
    }
    GoogleCastLogger.level = CastLogLevel.error;
    const appId = GoogleCastDiscoveryCriteria.kDefaultApplicationId;
    final options = GoogleCastOptionsAndroid(appId: appId);
    await Future<void>.sync(
      () => GoogleCastContext.instance.setSharedInstanceWithOptions(options),
    );
    _initialized = true;
  }

  @override
  Stream<List<CastDeviceInfo>> get devices =>
      GoogleCastDiscoveryManager.instance.devicesStream.map(
        (found) => [
          for (final device in found)
            CastDeviceInfo(
              id: device.uniqueID,
              name: device.friendlyName,
              model: device.modelName,
              handle: device,
            ),
        ],
      );

  @override
  Future<void> startDiscovery() => Future<void>.sync(
    () => GoogleCastDiscoveryManager.instance.startDiscovery(),
  );

  @override
  Future<void> stopDiscovery() => Future<void>.sync(
    () => GoogleCastDiscoveryManager.instance.stopDiscovery(),
  );

  @override
  bool get connected => GoogleCastSessionManager.instance.hasConnectedSession;

  @override
  String? get connectedName =>
      GoogleCastSessionManager.instance.currentSession?.device?.friendlyName;

  @override
  Stream<bool> get connectionChanges => GoogleCastSessionManager
      .instance
      .currentSessionStream
      .map((_) => GoogleCastSessionManager.instance.hasConnectedSession)
      .distinct();

  @override
  Future<bool> connect(CastDeviceInfo device) async {
    final handle = device.handle;
    if (handle is! GoogleCastDevice) {
      return false;
    }
    return GoogleCastSessionManager.instance.startSessionWithDevice(handle);
  }

  @override
  Future<void> disconnect() async {
    await GoogleCastSessionManager.instance.endSessionAndStopCasting();
  }

  @override
  Future<void> load(
    CastItem item, {
    Duration position = Duration.zero,
    bool autoPlay = true,
    String? contentType,
  }) {
    final poster = item.posterUrl == null ? null : Uri.tryParse(item.posterUrl!);
    final images = <GoogleCastImage>[
      if (poster != null && poster.hasScheme)
        GoogleCastImage(url: poster, height: 640, width: 640),
    ];
    final GoogleCastMediaMetadata metadata;
    if (item.audioOnly && !item.live) {
      metadata = GoogleCastMusicMediaMetadataAndroid(
        title: item.title,
        artist: item.artist ?? item.subtitle,
        albumName: item.album,
        images: images,
      );
    } else if (item.live) {
      metadata = GoogleCastGenericMediaMetadataAndroid(
        title: item.title,
        subtitle: item.subtitle,
        images: images,
      );
    } else {
      metadata = GoogleCastMovieMediaMetadataAndroid(
        title: item.title,
        subtitle: item.subtitle,
        images: images,
      );
    }
    final info = GoogleCastMediaInformationAndroid(
      contentId: item.url,
      contentUrl: Uri.parse(item.url),
      streamType: item.live
          ? CastMediaStreamType.live
          : CastMediaStreamType.buffered,
      contentType:
          contentType ?? (item.audioOnly ? 'audio/mpeg' : 'video/mp4'),
      duration: item.duration,
      metadata: metadata,
    );
    return GoogleCastRemoteMediaClient.instance.loadMedia(
      info,
      autoPlay: autoPlay,
      playPosition: position,
    );
  }

  @override
  Future<void> play() => GoogleCastRemoteMediaClient.instance.play();

  @override
  Future<void> pause() => GoogleCastRemoteMediaClient.instance.pause();

  @override
  Future<void> stop() => GoogleCastRemoteMediaClient.instance.stop();

  @override
  Future<void> seek(Duration position) => GoogleCastRemoteMediaClient.instance
      .seek(GoogleCastMediaSeekOption(position: position));

  @override
  void setVolume(double volume) =>
      GoogleCastSessionManager.instance.setDeviceVolume(volume.clamp(0.0, 1.0));

  @override
  Stream<CastRemoteState> get remoteState {
    late StreamController<CastRemoteState> controller;
    StreamSubscription<Object?>? statusSub;
    StreamSubscription<Object?>? positionSub;
    var playback = CastPlayback.idle;
    var position = Duration.zero;
    void emit() {
      if (!controller.isClosed) {
        controller.add(CastRemoteState(playback: playback, position: position));
      }
    }

    controller = StreamController<CastRemoteState>.broadcast(
      onListen: () {
        statusSub = GoogleCastRemoteMediaClient.instance.mediaStatusStream
            .listen((status) {
              playback = switch (status?.playerState) {
                CastMediaPlayerState.playing => CastPlayback.playing,
                CastMediaPlayerState.paused => CastPlayback.paused,
                CastMediaPlayerState.buffering => CastPlayback.buffering,
                CastMediaPlayerState.loading => CastPlayback.loading,
                _ => CastPlayback.idle,
              };
              emit();
            });
        positionSub = GoogleCastRemoteMediaClient.instance.playerPositionStream
            .listen((value) {
              position = value;
              emit();
            });
      },
      onCancel: () async {
        await statusSub?.cancel();
        await positionSub?.cancel();
      },
    );
    return controller.stream;
  }
}
