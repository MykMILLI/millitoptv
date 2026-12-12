import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'live_tv_epg.dart';
import 'live_tv_playlist.dart';
import 'live_tv_source.dart';
import 'media_catalog_cache.dart';

/// A source's channel list as it was the last time it loaded.
class LiveTvChannelCacheEntry {
  final DateTime savedAt;
  final List<LiveTvChannel> channels;
  const LiveTvChannelCacheEntry({
    required this.savedAt,
    required this.channels,
  });

  Duration age(DateTime now) => now.difference(savedAt);
}

/// Remembers each Live TV source's channel list so the channels screen opens
/// with the last list at once and refreshes behind it, instead of showing an
/// empty screen while every provider's playlist downloads again.
///
/// Each entry is tied to a fingerprint of the source's settings, so editing a
/// source's address or login discards its cached list.
class LiveTvChannelCache {
  /// Older than this and a background refresh is worth doing; the list is
  /// still shown while it runs.
  static const Duration freshFor = Duration(minutes: 15);

  /// Lists older than this are not trusted at all (channels may be gone).
  static const Duration maxAge = Duration(days: 14);

  static final Map<String, LiveTvChannelCacheEntry> _memory = {};

  final Future<Directory> Function()? _directory;
  final Map<String, LiveTvChannelCacheEntry> _store;

  /// [memory] gives tests a private store; [persist] false skips the disk.
  LiveTvChannelCache({
    Future<Directory> Function()? directory,
    Map<String, LiveTvChannelCacheEntry>? memory,
    bool persist = true,
  }) : _directory = (persist && !kIsWeb)
           ? (directory ?? getApplicationSupportDirectory)
           : null,
       _store = memory ?? _memory;

  static void resetMemoryForTest() => _memory.clear();

  static String keyFor(LiveTvSource source) =>
      MediaCatalogCache.sourceFingerprint(source);

  Future<File?> _file(String key) async {
    final directory = _directory;
    if (directory == null) {
      return null;
    }
    final root = await directory();
    return File(p.join(root.path, 'live_tv_channel_cache', '$key.json'));
  }

  Future<LiveTvChannelCacheEntry?> read(
    LiveTvSource source, {
    DateTime? now,
  }) async {
    final key = keyFor(source);
    var entry = _store[key];
    if (entry == null) {
      try {
        final file = await _file(key);
        if (file != null && await file.exists()) {
          final text = await file.readAsString();
          entry = await compute(decodeChannelCache, text);
          if (entry != null) {
            _store[key] = entry;
          }
        }
      } catch (_) {
        entry = null;
      }
    }
    if (entry == null || entry.channels.isEmpty) {
      return null;
    }
    if (entry.age(now ?? DateTime.now()) > maxAge) {
      return null;
    }
    return entry;
  }

  Future<void> save(
    LiveTvSource source,
    List<LiveTvChannel> channels, {
    DateTime? savedAt,
  }) async {
    if (channels.isEmpty) {
      // An empty answer is more likely a provider hiccup than a real empty
      // list; keep the last good one.
      return;
    }
    final key = keyFor(source);
    final entry = LiveTvChannelCacheEntry(
      savedAt: savedAt ?? DateTime.now(),
      channels: List<LiveTvChannel>.unmodifiable(channels),
    );
    _store[key] = entry;
    try {
      final file = await _file(key);
      if (file == null) {
        return;
      }
      await file.parent.create(recursive: true);
      final text = await compute(encodeChannelCache, entry);
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(text, flush: true);
      await temp.rename(file.path);
    } catch (_) {
      // The in-memory copy still serves this run.
    }
  }

  Future<void> clear(LiveTvSource source) async {
    final key = keyFor(source);
    _store.remove(key);
    try {
      final file = await _file(key);
      if (file != null && await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}

String encodeChannelCache(LiveTvChannelCacheEntry entry) => jsonEncode({
  'v': 1,
  'savedAt': entry.savedAt.toUtc().toIso8601String(),
  'channels': [
    for (final channel in entry.channels)
      {
        't': channel.title,
        'u': channel.streamUrl,
        if (channel.group != null) 'g': channel.group,
        if (channel.logo != null) 'l': channel.logo,
        if (channel.tvgId != null) 'i': channel.tvgId,
        if (channel.streamId != null) 's': channel.streamId,
      },
  ],
});

LiveTvChannelCacheEntry? decodeChannelCache(String text) {
  try {
    final decoded = jsonDecode(text);
    if (decoded is! Map || decoded['v'] != 1) {
      return null;
    }
    final savedAt = DateTime.tryParse('${decoded['savedAt']}')?.toUtc();
    final raw = decoded['channels'];
    if (savedAt == null || raw is! List) {
      return null;
    }
    final channels = <LiveTvChannel>[];
    for (final item in raw) {
      if (item is! Map) {
        continue;
      }
      final title = item['t']?.toString() ?? '';
      final url = item['u']?.toString() ?? '';
      if (title.isEmpty || url.isEmpty) {
        continue;
      }
      channels.add(
        LiveTvChannel(
          title: title,
          streamUrl: url,
          group: item['g']?.toString(),
          logo: item['l']?.toString(),
          tvgId: item['i']?.toString(),
          streamId: item['s']?.toString(),
        ),
      );
    }
    return LiveTvChannelCacheEntry(savedAt: savedAt, channels: channels);
  } catch (_) {
    return null;
  }
}

/// Programme guides kept for the life of the app, so leaving Live TV and
/// coming back does not download and parse the whole guide again.
class LiveTvEpgMemory {
  static const Duration freshFor = Duration(minutes: 30);
  static final Map<String, (DateTime, LiveTvEpg)> _byKey = {};

  static LiveTvEpg? get(LiveTvSource source, {DateTime? now}) {
    final entry = _byKey[LiveTvChannelCache.keyFor(source)];
    if (entry == null) {
      return null;
    }
    final at = now ?? DateTime.now();
    return at.difference(entry.$1) <= freshFor ? entry.$2 : null;
  }

  static void put(LiveTvSource source, LiveTvEpg epg, {DateTime? now}) {
    _byKey[LiveTvChannelCache.keyFor(source)] = (now ?? DateTime.now(), epg);
  }

  static void resetForTest() => _byKey.clear();
}
