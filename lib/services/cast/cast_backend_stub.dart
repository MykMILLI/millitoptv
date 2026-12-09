import 'cast_models.dart';

/// Web and any build without the Cast plugin: no Cast button is shown.
CastBackend createCastBackend() => _UnsupportedCastBackend();

class _UnsupportedCastBackend implements CastBackend {
  @override
  bool get available => false;
  @override
  Future<void> initialize() async {}
  @override
  Stream<List<CastDeviceInfo>> get devices =>
      const Stream<List<CastDeviceInfo>>.empty();
  @override
  Future<void> startDiscovery() async {}
  @override
  Future<void> stopDiscovery() async {}
  @override
  bool get connected => false;
  @override
  String? get connectedName => null;
  @override
  Stream<bool> get connectionChanges => const Stream<bool>.empty();
  @override
  Future<bool> connect(CastDeviceInfo device) async => false;
  @override
  Future<void> disconnect() async {}
  @override
  Future<void> load(
    CastItem item, {
    Duration position = Duration.zero,
    bool autoPlay = true,
    String? contentType,
  }) async {}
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
  Stream<CastRemoteState> get remoteState =>
      const Stream<CastRemoteState>.empty();
}
