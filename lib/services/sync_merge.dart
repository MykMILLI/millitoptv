import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Pure, order-independent merge rules for the profile data that several
/// devices edit. Every rule is "newest timestamp wins, per item", so two
/// devices that merge each other's data end up with identical results no
/// matter who syncs first, and an old snapshot can never overwrite newer data.
///
/// The same rules are implemented on the server in
/// `tmp_remote_dashboard/server/profile-state-merge.mjs`.
class SyncMerge {
  const SyncMerge._();

  static final DateTime _epoch = DateTime.fromMillisecondsSinceEpoch(
    0,
    isUtc: true,
  );

  static DateTime? parseUtc(Object? value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty) {
      return null;
    }
    return DateTime.tryParse(text)?.toUtc();
  }

  /// True when [remote] is strictly newer than [local]. A missing remote
  /// stamp is never newer; a missing local stamp loses to any remote stamp.
  static bool isNewer(Object? remote, Object? local) {
    final r = parseUtc(remote);
    if (r == null) {
      return false;
    }
    final l = parseUtc(local);
    return l == null || r.isAfter(l);
  }

  /// A stable, fixed-length identity for a stream URL. The full URL is
  /// hashed, so long URLs that share a prefix never collide.
  static String urlKey(String url) =>
      sha256.convert(utf8.encode(url.trim())).toString();

  static String recentKey(Map<String, dynamic> entry) =>
      '${entry['sourceId']}|${entry['mediaType']}|${entry['mediaId']}';

  /// Union of two watch histories. For the same title the entry watched most
  /// recently wins, so the episode you just finished on the PC replaces the
  /// older episode saved on the tablet. Newest first, capped at [limit].
  static List<Map<String, dynamic>> mergeRecentMedia(
    Iterable<Map<String, dynamic>> local,
    Iterable<Map<String, dynamic>> remote, {
    int limit = 80,
    Map<String, dynamic> removed = const {},
  }) {
    final byKey = <String, Map<String, dynamic>>{};
    for (final entry in [...local, ...remote]) {
      final key = recentKey(entry);
      // Removed on some device after it was last watched: stays removed.
      final removedAt = removed[key];
      if (removedAt != null &&
          !isNewer(entry['watchedAtUtc'], removedAt)) {
        continue;
      }
      final current = byKey[key];
      if (current == null ||
          isNewer(entry['watchedAtUtc'], current['watchedAtUtc'])) {
        byKey[key] = entry;
      }
    }
    final merged = byKey.values.toList()
      ..sort((a, b) {
        final at = parseUtc(a['watchedAtUtc']) ?? _epoch;
        final bt = parseUtc(b['watchedAtUtc']) ?? _epoch;
        return bt.compareTo(at);
      });
    return merged.take(limit).toList();
  }

  /// Merges `key -> removedAtUtc` maps, newest removal per key, newest
  /// [limit] kept.
  static Map<String, dynamic> mergeRemoved(
    Map<String, dynamic> a,
    Map<String, dynamic> b, {
    int limit = 300,
  }) {
    final out = <String, String>{};
    for (final source in [a, b]) {
      for (final entry in source.entries) {
        final stamp = parseUtc(entry.value);
        if (stamp == null) {
          continue;
        }
        if (isNewer(stamp.toIso8601String(), out[entry.key])) {
          out[entry.key] = stamp.toIso8601String();
        }
      }
    }
    if (out.length <= limit) {
      return out;
    }
    final sorted = out.entries.toList()
      ..sort((x, y) => y.value.compareTo(x.value));
    return {for (final e in sorted.take(limit)) e.key: e.value};
  }

  /// Merges maps of `key -> {…, updatedAtUtc}` (playback positions): per key
  /// the record with the newest `updatedAtUtc` wins. Newest [limit] are kept.
  static Map<String, dynamic> mergeStampedMaps(
    Map<String, dynamic> local,
    Map<String, dynamic> remote, {
    int limit = 1000,
  }) {
    final out = <String, dynamic>{};
    for (final source in [local, remote]) {
      for (final entry in source.entries) {
        final value = entry.value;
        if (value is! Map) {
          continue;
        }
        final current = out[entry.key];
        if (current == null ||
            isNewer(
              value['updatedAtUtc'],
              (current as Map)['updatedAtUtc'],
            )) {
          out[entry.key] = value;
        }
      }
    }
    if (out.length <= limit) {
      return out;
    }
    final sorted = out.entries.toList()
      ..sort((a, b) {
        final at = parseUtc((a.value as Map)['updatedAtUtc']) ?? _epoch;
        final bt = parseUtc((b.value as Map)['updatedAtUtc']) ?? _epoch;
        return bt.compareTo(at);
      });
    return {for (final entry in sorted.take(limit)) entry.key: entry.value};
  }
}
