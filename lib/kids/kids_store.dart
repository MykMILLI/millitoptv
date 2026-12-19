import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../services/app_log.dart';
import '../services/device_connection.dart';
import '../services/live_tv_control.dart';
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
  static const _updatedKey = 'kids.updatedAt.v1';

  Future<int?> kidsProfileId() async =>
      (await SharedPreferences.getInstance()).getInt(_profileKey);

  Future<void> setKidsProfileId(int? id) async {
    final prefs = await SharedPreferences.getInstance();
    if (id == null) {
      await prefs.remove(_profileKey);
    } else {
      await prefs.setInt(_profileKey, id);
    }
    await _changed(prefs);
  }

  /// Every change is stamped and sent to the household, so the Kids profile
  /// is the same on every device and login.
  Future<void> _changed(SharedPreferences prefs) async {
    await prefs.setString(_updatedKey, DateTime.now().toUtc().toIso8601String());
    unawaited(KidsSync.push(this));
  }

  /// The whole Kids setup as the household stores it.
  Future<Map<String, dynamic>> snapshot() async {
    final prefs = await SharedPreferences.getInstance();
    Object? decode(String key) {
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return null;
      try {
        return jsonDecode(raw);
      } catch (_) {
        return null;
      }
    }

    return {
      'profileId': prefs.getInt(_profileKey),
      'sourceProfileId': prefs.getInt(_sourceProfileKey),
      'config': decode(_configKey),
      'turn': decode(_turnKey),
      'updatedAtUtc':
          prefs.getString(_updatedKey) ??
          DateTime.now().toUtc().toIso8601String(),
    };
  }

  Future<DateTime?> updatedAt() async => DateTime.tryParse(
    (await SharedPreferences.getInstance()).getString(_updatedKey) ?? '',
  );

  /// Replaces this device's Kids setup with the household's (no upload).
  Future<void> applyRemote(Map<String, dynamic> remote) async {
    final prefs = await SharedPreferences.getInstance();
    Future<void> number(String key, Object? value) async {
      final n = value is int ? value : int.tryParse('$value');
      if (n == null) {
        await prefs.remove(key);
      } else {
        await prefs.setInt(key, n);
      }
    }

    Future<void> json(String key, Object? value) async {
      if (value is Map) {
        await prefs.setString(key, jsonEncode(value));
      } else {
        await prefs.remove(key);
      }
    }

    await number(_profileKey, remote['profileId']);
    await number(_sourceProfileKey, remote['sourceProfileId']);
    await json(_configKey, remote['config']);
    await json(_turnKey, remote['turn']);
    await prefs.setString(
      _updatedKey,
      '${remote['updatedAtUtc'] ?? DateTime.now().toUtc().toIso8601String()}',
    );
  }

  /// The grown-up profile whose movie and show sources the Kids profile uses.
  Future<int?> sourceProfileId() async =>
      (await SharedPreferences.getInstance()).getInt(_sourceProfileKey);

  Future<void> setSourceProfileId(int id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_sourceProfileKey, id);
    await _changed(prefs);
  }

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
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_configKey, jsonEncode(config.toJson()));
    await _changed(prefs);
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
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_turnKey, jsonEncode(turn.toJson()));
    await _changed(prefs);
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in [_profileKey, _configKey, _turnKey, _sourceProfileKey]) {
      await prefs.remove(key);
    }
    await _changed(prefs);
  }
}

/// Keeps the Kids setup the same on every device in the household.
class KidsSync {
  const KidsSync._();

  static Future<void> push(KidsStore store) async {
    final link = DeviceConnection.instance;
    if (link.connectionKey.isEmpty || !link.isConnected) return;
    try {
      await LiveTvControlService().pushHouseholdKids(
        expectedConnection: link.connectionKey,
        kids: await store.snapshot(),
      );
    } catch (error, stack) {
      AppLog.warn(
        LogCategory.sync,
        'Could not save the Kids setup to the household; it will retry on '
        'the next change',
        error: error,
        stackTrace: stack,
      );
    }
  }

  /// Applies the household's Kids setup if it is newer than this device's, or
  /// uploads this device's if it is newer (or the household has none yet).
  /// Returns true when this device's setup was replaced.
  static Future<bool> apply(KidsStore store, Object? remote) async {
    final local = await store.updatedAt();
    if (remote is! Map) {
      // First time: a Kids profile made before this synced goes up now.
      if (await store.kidsProfileId() != null) unawaited(push(store));
      return false;
    }
    final stamp = DateTime.tryParse('${remote['updatedAtUtc']}');
    if (local == null || (stamp != null && stamp.isAfter(local))) {
      await store.applyRemote(Map<String, dynamic>.from(remote));
      return true;
    }
    if (stamp == null || local.isAfter(stamp)) unawaited(push(store));
    return false;
  }
}
