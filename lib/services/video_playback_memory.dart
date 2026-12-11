import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'sync_merge.dart';

class VideoPlaybackMemory {
  static const _progressPrefix = 'video.progress.v1.';
  static const _clearedPrefix = 'video.progress.cleared.v1.';
  static const _prefsPrefix = 'video.prefs.v1.';
  static const _bookmarksPrefix = 'video.bookmarks.v1.';
  static const _handoffPrefix = 'video.handoff.v1.';
  static const _statsPrefix = 'video.stats.v1.';

  /// Storage key for a stream. Short URLs keep their original key so saved
  /// progress survives the update. Longer ones used to be cut at 120
  /// characters, which made two episodes with a shared URL prefix overwrite
  /// each other's position; those now use a hash of the whole URL.
  String _safeKey(String streamUrl) {
    final encoded = base64UrlEncode(utf8.encode(streamUrl));
    return encoded.length > 120 ? 'h${SyncMerge.urlKey(streamUrl)}' : encoded;
  }

  /// When this device last saw a change for [url]: its saved progress or
  /// the moment it was marked unwatched, whichever is later.
  Future<String?> _localStamp(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final record = (await loadProgress(url))['updatedAtUtc']?.toString();
    final cleared = prefs.getString('$_clearedPrefix${_safeKey(url)}');
    if (record == null) return cleared;
    return SyncMerge.isNewer(cleared, record) ? cleared : record;
  }

  /// Saved progress for each of [urls], keyed by [SyncMerge.urlKey] (the full
  /// URL never leaves the device), for syncing to the other devices.
  Future<Map<String, dynamic>> exportProgress(Iterable<String> urls) async {
    final out = <String, dynamic>{};
    for (final url in urls.toSet()) {
      if (url.trim().isEmpty) {
        continue;
      }
      final record = await loadProgress(url);
      final stamp = await _localStamp(url);
      if (record.isNotEmpty && record['updatedAtUtc'] == stamp) {
        out[SyncMerge.urlKey(url)] = record;
      } else if (stamp != null) {
        // Marked unwatched here: tell the other devices so older progress
        // they still hold doesn't come back.
        out[SyncMerge.urlKey(url)] = {
          'positionMs': 0,
          'durationMs': 0,
          'complete': false,
          'cleared': true,
          'updatedAtUtc': stamp,
        };
      }
    }
    return out;
  }

  /// Applies progress received from another device, per stream, only where
  /// it is newer than what this device has. Returns how many were applied.
  Future<int> importProgress(
    Iterable<String> urls,
    Map<String, dynamic> remote,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    var applied = 0;
    for (final url in urls.toSet()) {
      final incoming = remote[SyncMerge.urlKey(url)];
      if (url.trim().isEmpty || incoming is! Map) {
        continue;
      }
      if (!SyncMerge.isNewer(incoming['updatedAtUtc'], await _localStamp(url))) {
        continue;
      }
      if (incoming['cleared'] == true) {
        await prefs.remove('$_progressPrefix${_safeKey(url)}');
        await prefs.setString(
          '$_clearedPrefix${_safeKey(url)}',
          incoming['updatedAtUtc'].toString(),
        );
        applied++;
        continue;
      }
      final payload = {
        'positionMs': max(0, (incoming['positionMs'] as num?)?.toInt() ?? 0),
        'durationMs': max(0, (incoming['durationMs'] as num?)?.toInt() ?? 0),
        'complete': incoming['complete'] == true,
        'updatedAtUtc': incoming['updatedAtUtc'].toString(),
      };
      if (await prefs.setString(
        '$_progressPrefix${_safeKey(url)}',
        jsonEncode(payload),
      )) {
        applied++;
      }
    }
    return applied;
  }

  Future<Map<String, dynamic>> loadProgress(String streamUrl) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      '$_progressPrefix${_safeKey(streamUrl)}',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const {};
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      return const {};
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<void> saveProgress(
    String streamUrl, {
    required int positionMs,
    required int durationMs,
    required bool complete,
  }) async {
    final payload = {
      'positionMs': max(0, positionMs),
      'durationMs': max(0, durationMs),
      'complete': complete,
      'updatedAtUtc': DateTime.now().toUtc().toIso8601String(),
    };
    if (!await (await SharedPreferences.getInstance()).setString(
      '$_progressPrefix${_safeKey(streamUrl)}',
      jsonEncode(payload),
    )) {
      throw StateError('Could not save video progress.');
    }
  }

  /// Marks something watched or unwatched by hand (works for every source).
  /// Watched keeps any known length and counts as finished; unwatched clears it.
  Future<void> setWatched(String streamUrl, bool watched) async {
    if (!watched) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('$_progressPrefix${_safeKey(streamUrl)}');
      // Remember when it was cleared so the reset wins over older progress
      // still held by other devices.
      await prefs.setString(
        '$_clearedPrefix${_safeKey(streamUrl)}',
        DateTime.now().toUtc().toIso8601String(),
      );
      return;
    }
    final current = await loadProgress(streamUrl);
    final duration = (current['durationMs'] as num?)?.toInt() ?? 0;
    await saveProgress(
      streamUrl,
      positionMs: duration > 0 ? duration : 1,
      durationMs: duration,
      complete: true,
    );
  }

  Future<Map<String, dynamic>> loadPrefs(String profileKey) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      '$_prefsPrefix$profileKey',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const {};
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      return const {};
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<void> savePrefs(String profileKey, Map<String, dynamic> prefs) async {
    if (!await (await SharedPreferences.getInstance()).setString(
      '$_prefsPrefix$profileKey',
      jsonEncode(prefs),
    )) {
      throw StateError('Could not save video playback preferences.');
    }
  }

  Future<List<int>> loadBookmarks(String streamUrl) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      '$_bookmarksPrefix${_safeKey(streamUrl)}',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const <int>[];
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      return const <int>[];
    }
    final values = <int>[];
    for (final item in decoded) {
      final parsed = int.tryParse(item.toString());
      if (parsed != null && parsed >= 0) {
        values.add(parsed);
      }
    }
    values.sort();
    return values.toSet().toList();
  }

  Future<void> saveBookmarks(String streamUrl, List<int> bookmarksMs) async {
    final normalized = bookmarksMs
        .where((item) => item >= 0)
        .toSet()
        .toList()
      ..sort();
    if (!await (await SharedPreferences.getInstance()).setString(
      '$_bookmarksPrefix${_safeKey(streamUrl)}',
      jsonEncode(normalized),
    )) {
      throw StateError('Could not save bookmarks.');
    }
  }

  Future<String> createSessionHandoff({
    required String title,
    required String streamUrl,
    required int positionMs,
    required int durationMs,
  }) async {
    final code = DateTime.now()
        .microsecondsSinceEpoch
        .toRadixString(36)
        .toUpperCase()
        .substring(0, 8);
    final payload = {
      'code': code,
      'title': title,
      'streamUrl': streamUrl,
      'positionMs': max(0, positionMs),
      'durationMs': max(0, durationMs),
      'createdAtUtc': DateTime.now().toUtc().toIso8601String(),
      'expiresAtUtc': DateTime.now()
          .toUtc()
          .add(const Duration(hours: 24))
          .toIso8601String(),
    };
    if (!await (await SharedPreferences.getInstance()).setString(
      '$_handoffPrefix$code',
      jsonEncode(payload),
    )) {
      throw StateError('Could not create playback handoff.');
    }
    return code;
  }

  Future<Map<String, dynamic>?> consumeSessionHandoff(String code) async {
    final normalized = code.trim().toUpperCase();
    if (normalized.isEmpty) {
      return null;
    }
    final key = '$_handoffPrefix$normalized';
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    await prefs.remove(key);
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      return null;
    }
    final map = Map<String, dynamic>.from(decoded);
    final expires = DateTime.tryParse(map['expiresAtUtc']?.toString() ?? '')
        ?.toUtc();
    if (expires == null || expires.isBefore(DateTime.now().toUtc())) {
      return null;
    }
    return map;
  }

  Future<void> appendStatsEvent(
    String profileKey, {
    required String type,
    required Map<String, dynamic> payload,
  }) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      '$_statsPrefix$profileKey',
    );
    final values = <Map<String, dynamic>>[];
    if (raw != null && raw.trim().isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        for (final item in decoded) {
          if (item is Map) {
            values.add(Map<String, dynamic>.from(item));
          }
        }
      }
    }
    values.insert(0, {
      'type': type,
      'payload': payload,
      'createdAtUtc': DateTime.now().toUtc().toIso8601String(),
    });
    if (!await (await SharedPreferences.getInstance()).setString(
      '$_statsPrefix$profileKey',
      jsonEncode(values.take(10000).toList()),
    )) {
      throw StateError('Could not persist video stats.');
    }
  }
}
