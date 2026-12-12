import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';

/// Tells the dashboard why the app died last time.
///
/// A native crash, a freeze (ANR) or the system killing the app for memory
/// never reaches the app's own error handlers, so nothing was ever logged
/// for them. Android (11 and later) remembers how each earlier process
/// ended; this reads that on the next launch and logs the abnormal ones, so
/// they show up under Diagnostics with the device and app version attached.
class ExitReport {
  ExitReport._();

  static const _channel = MethodChannel('millitop/android_tv');
  static const _lastKey = 'exit_report_last_timestamp';

  /// Exit reasons that mean something went wrong. A user closing the app, an
  /// update, or the app quitting itself are normal and not reported.
  static const abnormal = {
    'CRASH',
    'CRASH_NATIVE',
    'ANR',
    'LOW_MEMORY',
    'EXCESSIVE_RESOURCE_USAGE',
    'SIGNALED',
    'INITIALIZATION_FAILURE',
    'DEPENDENCY_DIED',
  };

  /// Entries to report: abnormal and newer than [since].
  @visibleForTesting
  static List<Map<String, Object?>> select(
    List<Object?> raw, {
    required int since,
  }) {
    final out = <Map<String, Object?>>[];
    for (final item in raw) {
      if (item is! Map) {
        continue;
      }
      final entry = item.map((k, v) => MapEntry(k.toString(), v));
      final stamp = entry['timestamp'];
      if (stamp is! int || stamp <= since) {
        continue;
      }
      if (!abnormal.contains(entry['reason'])) {
        continue;
      }
      out.add(entry);
    }
    out.sort((a, b) => (a['timestamp']! as int).compareTo(b['timestamp']! as int));
    return out;
  }

  static Future<void> reportPreviousRun() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    try {
      await _reportSavedCrash();
    } catch (_) {
      // An older build without the crash recorder.
    }
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('exitReasons');
      if (raw == null || raw.isEmpty) {
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      // First time: only look back a few days so old history isn't dumped.
      final since = prefs.getInt(_lastKey) ??
          DateTime.now()
              .subtract(const Duration(days: 3))
              .millisecondsSinceEpoch;
      final fresh = select(raw, since: since);
      var newest = since;
      for (final entry in fresh) {
        final stamp = entry['timestamp']! as int;
        if (stamp > newest) {
          newest = stamp;
        }
        final trace = entry['trace']?.toString();
        AppLog.error(
          LogCategory.app,
          'Previous run ended unexpectedly: ${entry['reason']}',
          stackTrace: trace == null || trace.trim().isEmpty
              ? null
              : StackTrace.fromString(trace),
          details: {
            'endedAt': DateTime.fromMillisecondsSinceEpoch(
              stamp,
              isUtc: true,
            ).toIso8601String(),
            'description': entry['description']?.toString() ?? '',
            'importance': entry['importance'],
            'memoryRssMb': ((entry['rssKb'] as int?) ?? 0) ~/ 1024,
            'memoryPssMb': ((entry['pssKb'] as int?) ?? 0) ~/ 1024,
          },
        );
      }
      // Remember even when nothing was abnormal, so it isn't rescanned.
      final latest = raw
          .whereType<Map<Object?, Object?>>()
          .map((e) => e['timestamp'])
          .whereType<int>()
          .fold<int>(newest, (a, b) => a > b ? a : b);
      await prefs.setInt(_lastKey, latest);
    } on MissingPluginException {
      // Build without the native handler.
    } on PlatformException {
      // Not worth stopping startup for.
    }
  }

  /// A Java/Kotlin crash: the app saved its stack just before it died.
  static Future<void> _reportSavedCrash() async {
    final raw = await _channel.invokeMethod<Map<Object?, Object?>>('lastCrash');
    if (raw == null) {
      return;
    }
    final stack = raw['stack']?.toString() ?? '';
    final at = raw['at'];
    AppLog.error(
      LogCategory.app,
      'Previous run crashed (Android)',
      error: stack.split('\n').first,
      stackTrace: stack.isEmpty ? null : StackTrace.fromString(stack),
      details: {
        'thread': raw['thread']?.toString() ?? '',
        if (at is int)
          'crashedAt': DateTime.fromMillisecondsSinceEpoch(
            at,
            isUtc: true,
          ).toIso8601String(),
      },
    );
  }
}
