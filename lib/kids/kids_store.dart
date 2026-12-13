import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'kids_logic.dart';

/// Local storage for the one shared Kids profile.
///
/// The Kids profile is an ordinary household profile (so it appears in "Who is
/// watching?" and syncs its name); this store remembers which profile it is,
/// the parent settings, and whose turn it is.
class KidsStore {
  KidsStore();

  static const _profileKey = 'kids.profileId.v1';
  static const _configKey = 'kids.config.v1';
  static const _turnKey = 'kids.turn.v1';
  static const _sourceProfileKey = 'kids.sourceProfileId.v1';

  Future<int?> kidsProfileId() async =>
      (await SharedPreferences.getInstance()).getInt(_profileKey);

  Future<void> setKidsProfileId(int? id) async {
    final prefs = await SharedPreferences.getInstance();
    if (id == null) {
      await prefs.remove(_profileKey);
    } else {
      await prefs.setInt(_profileKey, id);
    }
  }

  /// The grown-up profile whose movie and show sources the Kids profile uses.
  Future<int?> sourceProfileId() async =>
      (await SharedPreferences.getInstance()).getInt(_sourceProfileKey);

  Future<void> setSourceProfileId(int id) async =>
      (await SharedPreferences.getInstance()).setInt(_sourceProfileKey, id);

  Future<KidsConfig> config() async {
    final raw = (await SharedPreferences.getInstance()).getString(_configKey);
    if (raw == null || raw.isEmpty) return const KidsConfig();
    try {
      return KidsConfig.fromJson(jsonDecode(raw));
    } catch (_) {
      return const KidsConfig();
    }
  }

  Future<void> saveConfig(KidsConfig config) async {
    await (await SharedPreferences.getInstance()).setString(
      _configKey,
      jsonEncode(config.toJson()),
    );
  }

  Future<KidsTurn> turn(KidsConfig config) async {
    final raw = (await SharedPreferences.getInstance()).getString(_turnKey);
    if (raw == null || raw.isEmpty) return KidsTurn.start(config);
    try {
      return KidsTurn.fromJson(jsonDecode(raw), config);
    } catch (_) {
      return KidsTurn.start(config);
    }
  }

  Future<void> saveTurn(KidsTurn turn) async {
    await (await SharedPreferences.getInstance()).setString(
      _turnKey,
      jsonEncode(turn.toJson()),
    );
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in [_profileKey, _configKey, _turnKey, _sourceProfileKey]) {
      await prefs.remove(key);
    }
  }
}
