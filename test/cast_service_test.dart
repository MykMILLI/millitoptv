import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/cast/cast_service.dart';
import 'package:millitop_tv/services/watch_party/watch_party_models.dart';

class _FakeBackend implements CastBackend {
  final loads = <CastItem>[];
  final loadPositions = <Duration>[];
  final contentTypes = <String?>[];
  final connection = StreamController<bool>.broadcast();
  final remote = StreamController<CastRemoteState>.broadcast();
  final devicesController = StreamController<List<CastDeviceInfo>>.broadcast();
  var _connected = false;
  var disconnects = 0;
  var failLoad = false;
  var connectResult = true;
  var failInit = false;

  @override
  bool get available => true;
  @override
  Future<void> initialize() async {
    if (failInit) throw StateError('Cast service unavailable');
  }
  @override
  Stream<List<CastDeviceInfo>> get devices => devicesController.stream;
  @override
  Future<void> startDiscovery() async {}
  @override
  Future<void> stopDiscovery() async {}
  @override
  bool get connected => _connected;
  @override
  String? get connectedName => 'Living Room TV';
  @override
  Stream<bool> get connectionChanges => connection.stream;
  @override
  Future<bool> connect(CastDeviceInfo device) async {
    if (!connectResult) return false;
    _connected = true;
    connection.add(true);
    return true;
  }

  @override
  Future<void> disconnect() async {
    disconnects++;
    _connected = false;
    connection.add(false);
  }

  @override
  Future<void> load(
    CastItem item, {
    Duration position = Duration.zero,
    bool autoPlay = true,
    String? contentType,
  }) async {
    if (failLoad) throw StateError('receiver refused');
    loads.add(item);
    loadPositions.add(position);
    contentTypes.add(contentType);
  }

  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  void setVolume(double volume) {}
  @override
  Stream<CastRemoteState> get remoteState => remote.stream;
}

/// A browser-style backend: the platform shows its own device dialog.
class _PickerBackend extends _FakeBackend implements NativePickerBackend {}

const _tv = CastDeviceInfo(id: 'tv', name: 'Living Room TV');

CastItem _song(String n, {String host = 'music.example'}) => CastItem(
  url: 'https://$host/rest/stream?id=$n',
  title: 'Song $n',
  artist: 'Band',
  audioOnly: true,
  duration: const Duration(minutes: 3),
);

void main() {
  group('itemFromMedia', () {
    test('uses the upstream address and keeps audio and duration', () {
      final item = CastService.itemFromMedia(
        const WatchPartyMedia(
          kind: 'podcast',
          title: 'Episode 1',
          subtitle: 'Show',
          audioOnly: true,
          durationMs: 90000,
          upstreamUrl: 'https://cdn.example/ep1.mp3',
        ),
      )!;
      expect(item.url, 'https://cdn.example/ep1.mp3');
      expect(item.audioOnly, isTrue);
      expect(item.duration, const Duration(seconds: 90));
      expect(item.live, isFalse);
    });

    test('live channels ask for HLS instead of raw transport streams', () {
      final item = CastService.itemFromMedia(
        const WatchPartyMedia(
          kind: 'live',
          title: 'News',
          live: true,
          upstreamUrl: 'http://panel.example:8080/user/pass/1234.ts',
        ),
      )!;
      expect(item.url, 'http://panel.example:8080/user/pass/1234.m3u8');
      expect(item.live, isTrue);
      expect(item.duration, isNull);
    });

    test('has nothing to send for YouTube or an unknown address', () {
      expect(
        CastService.itemFromMedia(
          const WatchPartyMedia(kind: 'youtube', title: 'Clip', youtubeId: 'x'),
        ),
        isNull,
      );
      expect(
        CastService.itemFromMedia(
          const WatchPartyMedia(kind: 'movie', title: 'No url'),
        ),
        isNull,
      );
    });
  });

  group('castabilityProblem', () {
    test('accepts a public http(s) address', () {
      expect(CastService.castabilityProblem(_song('1')), isNull);
    });

    test('rejects addresses a TV cannot reach', () {
      for (final host in ['localhost', '127.0.0.1', 'nas.local']) {
        expect(
          CastService.castabilityProblem(_song('1', host: host)),
          contains('can\'t'),
          reason: host,
        );
      }
      expect(
        CastService.castabilityProblem(
          const CastItem(url: 'file:///a.mp3', title: 'Local'),
        ),
        isNotNull,
      );
    });
  });

  group('contentTypeFor', () {
    CastItem at(String url, {bool live = false, bool audio = false}) =>
        CastItem(url: url, title: 't', live: live, audioOnly: audio);

    test('maps by extension, then falls back by kind', () {
      expect(CastService.contentTypeFor(at('https://a/x.m3u8')),
          'application/x-mpegURL');
      expect(CastService.contentTypeFor(at('https://a/x.mp4')), 'video/mp4');
      expect(CastService.contentTypeFor(at('https://a/x.flac', audio: true)),
          'audio/flac');
      expect(CastService.contentTypeFor(at('https://a/stream?id=9', audio: true)),
          'audio/mpeg');
      expect(CastService.contentTypeFor(at('https://a/play/9', live: true)),
          'application/x-mpegURL');
      expect(CastService.contentTypeFor(at('https://a/play/9')), 'video/mp4');
    });
  });

  group('starting', () {
    test('a failed start keeps the button available and can be retried', () async {
      final backend = _FakeBackend()..failInit = true;
      final service = CastService.forTesting(backend);
      await service.initialize();
      expect(service.enabled, isFalse);
      expect(service.supported, isTrue, reason: 'the button must not vanish');
      expect(service.initError, contains('Cast service unavailable'));

      backend.failInit = false;
      expect(await service.ensureReady(), isTrue);
      expect(service.enabled, isTrue);
      expect(service.initError, isNull);
    });

    test('a browser-style backend uses its own picker and a closed dialog is silent', () async {
      final backend = _PickerBackend();
      final service = CastService.forTesting(backend);
      await service.initialize();
      expect(service.usesNativePicker, isTrue);

      backend.connectResult = false; // the person closed the dialog
      expect(await service.castWithNativePicker(), isFalse);
      expect(service.error, isNull);
      expect(service.connected, isFalse);

      backend.connectResult = true;
      final ok = await service.castWithNativePicker(
        request: CastRequest(items: [_song('a')]),
      );
      expect(ok, isTrue);
      expect(service.deviceName, 'Living Room TV');
      expect(backend.loads.single.title, isNotEmpty);
    });
  });

  group('session', () {
    late _FakeBackend backend;
    late CastService service;

    setUp(() async {
      backend = _FakeBackend();
      service = CastService.forTesting(backend);
      await service.initialize();
    });

    test('is enabled on a device that can cast', () {
      expect(service.enabled, isTrue);
      expect(service.connected, isFalse);
    });

    test('connecting sends the requested queue from the start position', () async {
      final ok = await service.connectAndCast(
        _tv,
        request: CastRequest(
          items: [_song('a'), _song('b'), _song('c')],
          position: const Duration(seconds: 42),
        ),
      );
      expect(ok, isTrue);
      expect(service.connected, isTrue);
      expect(service.deviceName, 'Living Room TV');
      expect(backend.loads.map((i) => i.title), ['Song a']);
      expect(backend.loadPositions.single, const Duration(seconds: 42));
      expect(backend.contentTypes.single, 'audio/mpeg');
      expect(service.hasNext, isTrue);
    });

    test('next and previous move through the queue', () async {
      await service.connectAndCast(
        _tv,
        request: CastRequest(items: [_song('a'), _song('b'), _song('c')]),
      );
      await service.skipNext();
      await service.skipNext();
      expect(service.hasNext, isFalse);
      await service.skipPrevious();
      expect(backend.loads.map((i) => i.title),
          ['Song a', 'Song b', 'Song c', 'Song b']);
    });

    test('an item a TV cannot reach is refused with a clear message', () async {
      final ok = await service.connectAndCast(
        _tv,
        request: CastRequest(items: [_song('a', host: 'nas.local')]),
      );
      expect(ok, isFalse);
      expect(service.error, contains('served from this device'));
      expect(backend.loads, isEmpty);
    });

    test('a receiver that refuses the load reports it', () async {
      backend.failLoad = true;
      final ok = await service.connectAndCast(
        _tv,
        request: CastRequest(items: [_song('a')]),
      );
      expect(ok, isFalse);
      expect(service.error, contains('couldn\'t be sent'));
    });

    test('a failed connection is reported and nothing is sent', () async {
      backend.connectResult = false;
      final ok = await service.connectAndCast(
        _tv,
        request: CastRequest(items: [_song('a')]),
      );
      expect(ok, isFalse);
      expect(service.connected, isFalse);
      expect(service.error, contains('Could not start a session'));
    });

    test('the receiver ending the session clears the state', () async {
      await service.connectAndCast(
        _tv,
        request: CastRequest(items: [_song('a')]),
      );
      backend.connection.add(false);
      await Future<void>.delayed(Duration.zero);
      expect(service.connected, isFalse);
      expect(service.current, isNull);
    });

    test('stop casting disconnects', () async {
      await service.connectAndCast(
        _tv,
        request: CastRequest(items: [_song('a')]),
      );
      await service.stopCasting();
      expect(backend.disconnects, 1);
      expect(service.connected, isFalse);
    });

    test('connecting with nothing playing is fine; the next item follows', () async {
      final ok = await service.connectAndCast(_tv);
      expect(ok, isTrue);
      expect(service.connected, isTrue);
      expect(backend.loads, isEmpty);
    });
  });
}
