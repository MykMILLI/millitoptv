import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which optional extras this household may use. The dashboard decides (Service
/// controls); devices learn it from `/api/device/service/access`. A feature the
/// server doesn't mention stays on, so an older server or a device that isn't
/// connected to a dashboard keeps everything. Once a server answers, a feature
/// that isn't switched on is hidden.
class ServiceFeatures extends ChangeNotifier {
  ServiceFeatures._();
  static final ServiceFeatures instance = ServiceFeatures._();

  static const music = 'music';
  static const youtube = 'youtube';
  static const podcasts = 'podcasts';
  static const all = [music, youtube, podcasts];
  static const _prefsKey = 'service_features_v1';

  Map<String, bool> _flags = const {};
  bool _loaded = false;

  /// True when [feature] may be shown.
  bool allows(String feature) => _flags[feature] ?? true;

  bool get musicOn => allows(music);
  bool get youtubeOn => allows(youtube);
  bool get podcastsOn => allows(podcasts);

  /// The home tile id that belongs to a feature, or null if it isn't gated.
  static String? featureForTile(String tileId) => switch (tileId) {
    'native:music' => music,
    'native:youtube' => youtube,
    'native:podcasts' => podcasts,
    _ => null,
  };

  /// True when the tile with [tileId] should be shown.
  bool tileAllowed(String tileId) {
    final feature = featureForTile(tileId);
    return feature == null || allows(feature);
  }

  /// Reads the last answer the server gave, so the right tiles show before the
  /// first request finishes. The server stays the source of truth.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final parsed = jsonDecode(raw);
      if (parsed is Map && _flags.isEmpty) {
        _setFlags(_clean(parsed), notify: true);
      }
    } catch (_) {}
  }

  /// Applies the `features` map from the server. Anything that isn't a map
  /// (an older server) leaves the current answer alone.
  Future<void> apply(Object? raw) async {
    if (raw is! Map) return;
    final next = _clean(raw);
    final changed = _setFlags(next, notify: true);
    if (!changed) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(next));
    } catch (_) {}
  }

  /// Back to "everything on", for a device that isn't connected to a dashboard.
  void reset() {
    _setFlags(const {}, notify: true);
  }

  Map<String, bool> _clean(Map raw) => {
    for (final name in all) name: raw[name] == true,
  };

  bool _setFlags(Map<String, bool> next, {required bool notify}) {
    if (mapEquals(_flags, next)) return false;
    _flags = Map.unmodifiable(next);
    if (notify) notifyListeners();
    return true;
  }

  @visibleForTesting
  void debugReset() {
    _flags = const {};
    _loaded = false;
    notifyListeners();
  }
}
