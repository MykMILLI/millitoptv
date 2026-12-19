import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../profiles/avatar_image.dart';
import '../profiles/household_store.dart';
import 'live_tv_source.dart';
import 'sync_merge.dart';
import 'video_playback_memory.dart';
import 'music_service.dart';
import 'playback_performance.dart';
import 'jellyfin_client.dart';
import 'shared_family_album_service.dart';
import 'podcast_service.dart';
import 'podcast_downloads.dart';
import 'tube_library.dart';
import 'global_playlists.dart';
import 'tube_downloads.dart';
import 'dart:convert';
import 'dart:io';
import '../car/car_refresh.dart';

const int _maxSyncedAvatarBytes = 32 * 1024 * 1024;

/// Pictures larger than this are not copied into every profile upload (a 400 KB
/// picture pushed the whole profile past the server's upload limit). They still
/// sync on their own through the household profile list.
const int _maxInlineSyncedAvatarBytes = 64 * 1024;

class LiveTvRecentChannel {
  final String sourceId;
  final String sourceName;
  final String channelId;
  final String channelName;
  final DateTime watchedAtUtc;

  /// The address the channel last played from, so Home can start it at once
  /// instead of waiting for the whole channel list to load. Optional: older
  /// entries do not have it.
  final String? streamUrl;
  final String? logo;
  final String? group;
  const LiveTvRecentChannel({
    required this.sourceId,
    required this.sourceName,
    required this.channelId,
    required this.channelName,
    required this.watchedAtUtc,
    this.streamUrl,
    this.logo,
    this.group,
  });

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'sourceName': sourceName,
    'channelId': channelId,
    'channelName': channelName,
    'watchedAtUtc': watchedAtUtc.toIso8601String(),
    if (streamUrl != null && streamUrl!.isNotEmpty) 'streamUrl': streamUrl,
    if (logo != null && logo!.isNotEmpty) 'logo': logo,
    if (group != null && group!.isNotEmpty) 'group': group,
  };

  static LiveTvRecentChannel fromJson(Map<String, dynamic> json) {
    final sourceId = json['sourceId']?.toString().trim() ?? '';
    final channelId = json['channelId']?.toString().trim() ?? '';
    final channelName = json['channelName']?.toString().trim() ?? '';
    if (sourceId.isEmpty || channelId.isEmpty || channelName.isEmpty) {
      throw const FormatException('Recent channel entry is incomplete.');
    }
    final watchedRaw = json['watchedAtUtc']?.toString().trim() ?? '';
    final watchedAt = DateTime.tryParse(watchedRaw)?.toUtc();
    if (watchedAt == null) {
      throw const FormatException('Recent channel timestamp is invalid.');
    }
    return LiveTvRecentChannel(
      sourceId: sourceId,
      sourceName: json['sourceName']?.toString().trim() ?? sourceId,
      channelId: channelId,
      channelName: channelName,
      watchedAtUtc: watchedAt,
      streamUrl: _optional(json['streamUrl']),
      logo: _optional(json['logo']),
      group: _optional(json['group']),
    );
  }

  static String? _optional(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }
}

/// One episode in a series' "up next" queue, small enough to travel with the
/// watch history from device to device.
class QueuedEpisode {
  final String id;
  final String title;
  final String streamUrl;
  final int season;
  final int episode;
  const QueuedEpisode({
    required this.id,
    required this.title,
    required this.streamUrl,
    required this.season,
    required this.episode,
  });

  /// "S2E5 · Title".
  String get label => 'S${season}E$episode · $title';

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'streamUrl': streamUrl,
    'season': season,
    'episode': episode,
  };

  static QueuedEpisode? fromJson(Object? raw) {
    if (raw is! Map) {
      return null;
    }
    final url = raw['streamUrl']?.toString().trim() ?? '';
    if (url.isEmpty) {
      return null;
    }
    int number(Object? value) =>
        value is num ? value.toInt() : int.tryParse('$value') ?? 0;
    return QueuedEpisode(
      id: raw['id']?.toString() ?? '',
      title: raw['title']?.toString() ?? '',
      streamUrl: url,
      season: number(raw['season']),
      episode: number(raw['episode']),
    );
  }
}

class LiveTvRecentMedia {
  /// How many episodes travel with a history entry: the one being watched and
  /// the ones right after it.
  static const int queueLimit = 6;

  final String sourceId;
  final String? sourceName;
  final String mediaType;
  final String mediaId;
  final String title;
  final String? subtitle;
  final String? posterUrl;
  final String? streamUrl;
  final DateTime watchedAtUtc;

  /// For a series: the episode in [streamUrl] first, then the next few in
  /// order. It syncs with the history, so any device can play what is next
  /// even if it never opened the series.
  final List<QueuedEpisode> upNext;
  const LiveTvRecentMedia({
    required this.sourceId,
    this.sourceName,
    required this.mediaType,
    required this.mediaId,
    required this.title,
    this.subtitle,
    this.posterUrl,
    this.streamUrl,
    required this.watchedAtUtc,
    this.upNext = const <QueuedEpisode>[],
  });

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'sourceName': sourceName,
    'mediaType': mediaType,
    'mediaId': mediaId,
    'title': title,
    'subtitle': subtitle,
    'posterUrl': posterUrl,
    'streamUrl': streamUrl,
    'watchedAtUtc': watchedAtUtc.toIso8601String(),
    if (upNext.isNotEmpty) 'upNext': [for (final e in upNext) e.toJson()],
  };

  static LiveTvRecentMedia fromJson(Map<String, dynamic> json) {
    final sourceId = json['sourceId']?.toString().trim() ?? '';
    final mediaType = json['mediaType']?.toString().trim() ?? '';
    final mediaId = json['mediaId']?.toString().trim() ?? '';
    final title = json['title']?.toString().trim() ?? '';
    if (sourceId.isEmpty ||
        mediaType.isEmpty ||
        mediaId.isEmpty ||
        title.isEmpty) {
      throw const FormatException('Recent media entry is incomplete.');
    }
    final watchedRaw = json['watchedAtUtc']?.toString().trim() ?? '';
    final watchedAt = DateTime.tryParse(watchedRaw)?.toUtc();
    if (watchedAt == null) {
      throw const FormatException('Recent media timestamp is invalid.');
    }
    final subtitle = json['subtitle']?.toString().trim();
    final sourceName = json['sourceName']?.toString().trim();
    final posterUrl = json['posterUrl']?.toString().trim();
    final streamUrl = json['streamUrl']?.toString().trim();
    return LiveTvRecentMedia(
      sourceId: sourceId,
      sourceName: sourceName == null || sourceName.isEmpty ? null : sourceName,
      mediaType: mediaType,
      mediaId: mediaId,
      title: title,
      subtitle: subtitle == null || subtitle.isEmpty ? null : subtitle,
      posterUrl: posterUrl == null || posterUrl.isEmpty ? null : posterUrl,
      streamUrl: streamUrl == null || streamUrl.isEmpty ? null : streamUrl,
      watchedAtUtc: watchedAt,
      upNext: [
        if (json['upNext'] is List)
          for (final raw in json['upNext'] as List)
            if (QueuedEpisode.fromJson(raw) case final episode?) episode,
      ].take(queueLimit).toList(),
    );
  }
}

class LiveTvLibraryItem {
  final String sourceId;
  final String sourceName;
  final String mediaType;
  final String mediaId;
  final String title;
  final String? subtitle;
  final String? posterUrl;
  final String? streamUrl;
  final String? seriesId;
  const LiveTvLibraryItem({
    required this.sourceId,
    required this.sourceName,
    required this.mediaType,
    required this.mediaId,
    required this.title,
    this.subtitle,
    this.posterUrl,
    this.streamUrl,
    this.seriesId,
  });

  String get key => '$sourceId|$mediaType|$mediaId';

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'sourceName': sourceName,
    'mediaType': mediaType,
    'mediaId': mediaId,
    'title': title,
    'subtitle': subtitle,
    'posterUrl': posterUrl,
    'streamUrl': streamUrl,
    'seriesId': seriesId,
  };

  static LiveTvLibraryItem fromJson(Map<String, dynamic> json) {
    final sourceId = json['sourceId']?.toString().trim() ?? '';
    final sourceName = json['sourceName']?.toString().trim() ?? sourceId;
    final mediaType = json['mediaType']?.toString().trim() ?? '';
    final mediaId = json['mediaId']?.toString().trim() ?? '';
    final title = json['title']?.toString().trim() ?? '';
    if (sourceId.isEmpty ||
        mediaType.isEmpty ||
        mediaId.isEmpty ||
        title.isEmpty) {
      throw const FormatException('Library item is incomplete.');
    }
    final subtitle = json['subtitle']?.toString().trim();
    final posterUrl = json['posterUrl']?.toString().trim();
    final streamUrl = json['streamUrl']?.toString().trim();
    final seriesId = json['seriesId']?.toString().trim();
    return LiveTvLibraryItem(
      sourceId: sourceId,
      sourceName: sourceName.isEmpty ? sourceId : sourceName,
      mediaType: mediaType,
      mediaId: mediaId,
      title: title,
      subtitle: subtitle == null || subtitle.isEmpty ? null : subtitle,
      posterUrl: posterUrl == null || posterUrl.isEmpty ? null : posterUrl,
      streamUrl: streamUrl == null || streamUrl.isEmpty ? null : streamUrl,
      seriesId: seriesId == null || seriesId.isEmpty ? null : seriesId,
    );
  }
}

class LiveTvUserPlaylist {
  final String id;
  final String name;
  final List<LiveTvLibraryItem> items;
  final DateTime updatedAtUtc;
  const LiveTvUserPlaylist({
    required this.id,
    required this.name,
    required this.items,
    required this.updatedAtUtc,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'items': items.map((item) => item.toJson()).toList(),
    'updatedAtUtc': updatedAtUtc.toIso8601String(),
  };

  static LiveTvUserPlaylist fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final name = json['name']?.toString().trim() ?? '';
    if (id.isEmpty || name.isEmpty) {
      throw const FormatException('Playlist is incomplete.');
    }
    final rawItems = json['items'];
    final items = <LiveTvLibraryItem>[
      if (rawItems is List)
        ...rawItems.whereType<Map>().map(
          (item) => LiveTvLibraryItem.fromJson(Map<String, dynamic>.from(item)),
        ),
    ];
    final updatedRaw = json['updatedAtUtc']?.toString().trim() ?? '';
    final updatedAt =
        DateTime.tryParse(updatedRaw)?.toUtc() ?? DateTime.now().toUtc();
    return LiveTvUserPlaylist(
      id: id,
      name: name,
      items: items,
      updatedAtUtc: updatedAt,
    );
  }
}

class LiveTvTmdbOverride {
  final String sourceId;
  final String mediaType;
  final String mediaId;
  final int tmdbId;
  final bool series;
  final String? title;
  final String? posterUrl;
  final String? backdropUrl;
  final String? overview;
  final int? year;
  final List<String> genres;
  final DateTime? releaseDate;
  final DateTime updatedAtUtc;
  const LiveTvTmdbOverride({
    required this.sourceId,
    required this.mediaType,
    required this.mediaId,
    required this.tmdbId,
    required this.series,
    this.title,
    this.posterUrl,
    this.backdropUrl,
    this.overview,
    this.year,
    this.genres = const [],
    this.releaseDate,
    required this.updatedAtUtc,
  });

  String get key => tmdbOverrideKey(sourceId, mediaType, mediaId);

  static String tmdbOverrideKey(
    String sourceId,
    String mediaType,
    String mediaId,
  ) => '$sourceId|$mediaType|$mediaId';

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'mediaType': mediaType,
    'mediaId': mediaId,
    'tmdbId': tmdbId,
    'series': series,
    if (title != null) 'title': title,
    if (posterUrl != null) 'posterUrl': posterUrl,
    if (backdropUrl != null) 'backdropUrl': backdropUrl,
    if (overview != null) 'overview': overview,
    if (year != null) 'year': year,
    if (genres.isNotEmpty) 'genres': genres,
    if (releaseDate != null) 'releaseDate': releaseDate!.toIso8601String(),
    'updatedAtUtc': updatedAtUtc.toIso8601String(),
  };

  static LiveTvTmdbOverride fromJson(Map<String, dynamic> json) {
    final sourceId = json['sourceId']?.toString().trim() ?? '';
    final mediaType = json['mediaType']?.toString().trim() ?? '';
    final mediaId = json['mediaId']?.toString().trim() ?? '';
    final tmdbId = int.tryParse(json['tmdbId']?.toString() ?? '') ?? 0;
    if (sourceId.isEmpty ||
        mediaType.isEmpty ||
        mediaId.isEmpty ||
        tmdbId < 1) {
      throw const FormatException('TMDB override is incomplete.');
    }
    final updatedAt =
        DateTime.tryParse(json['updatedAtUtc']?.toString() ?? '')?.toUtc() ??
        DateTime.now().toUtc();
    final releaseDate = DateTime.tryParse(
      json['releaseDate']?.toString() ?? '',
    )?.toUtc();
    final genres = [...(json['genres'] as List? ?? const [])]
        .map((value) => value.toString().trim())
        .where((value) => value.isNotEmpty)
        .toList();
    String? clean(String field) {
      final value = json[field]?.toString().trim();
      return value == null || value.isEmpty ? null : value;
    }

    return LiveTvTmdbOverride(
      sourceId: sourceId,
      mediaType: mediaType,
      mediaId: mediaId,
      tmdbId: tmdbId,
      series: json['series'] == true,
      title: clean('title'),
      posterUrl: clean('posterUrl'),
      backdropUrl: clean('backdropUrl'),
      overview: clean('overview'),
      year: int.tryParse(json['year']?.toString() ?? ''),
      genres: genres,
      releaseDate: releaseDate,
      updatedAtUtc: updatedAt,
    );
  }
}

List<String> mergeAppOrder(List<String> available, List<String> saved) {
  final allowed = available.toSet();
  return [
    ...saved.where(allowed.contains).toSet(),
    ...available.where((id) => !saved.contains(id)),
  ];
}

class HomePreferences {
  final music = MusicService();
  Future<String> visualTheme(int profile) async =>
      (await SharedPreferences.getInstance()).getString(
        'home.visualTheme.v1.$profile',
      ) ??
      'millitop-midnight';

  /// Called after a theme arrived from another device and was applied, so the
  /// open screen can repaint. Set by the profile's home screen.
  static void Function(int profile, String themeId)? themeApplied;

  /// When the theme was last chosen (UTC ISO-8601), or null if never chosen
  /// on any device. Sync compares this, so the newest choice always wins.
  Future<String?> visualThemeStamp(int profile) async =>
      (await SharedPreferences.getInstance()).getString(
        'home.visualTheme.updatedAt.v1.$profile',
      );

  /// Saves the theme. A choice made by the user is stamped "now"; a theme
  /// received from another device keeps that device's stamp.
  Future<void> setVisualTheme(
    int profile,
    String value, {
    String? updatedAtUtc,
  }) async {
    final normalized = value.trim();
    if (normalized.isEmpty) {
      throw const FormatException('Theme id cannot be empty.');
    }
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString('home.visualTheme.v1.$profile', normalized)) {
      throw StateError('Could not save app theme.');
    }
    await prefs.setString(
      'home.visualTheme.updatedAt.v1.$profile',
      updatedAtUtc ?? DateTime.now().toUtc().toIso8601String(),
    );
  }

  /// Applies a theme from the server only if it was chosen after the one on
  /// this device. Returns true when it changed.
  Future<bool> applyRemoteVisualTheme(
    int profile,
    Object? theme,
    Object? updatedAtUtc,
  ) async {
    final value = theme?.toString().trim() ?? '';
    if (value.isEmpty) {
      return false;
    }
    final localStamp = await visualThemeStamp(profile);
    final remoteStamp = SyncMerge.parseUtc(updatedAtUtc);
    if (remoteStamp == null) {
      // An older app version pushed this with no timestamp: it may only fill
      // in a theme the user has never chosen on this device.
      if (localStamp != null) {
        return false;
      }
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString('home.visualTheme.v1.$profile') == value) {
        return false;
      }
      await prefs.setString('home.visualTheme.v1.$profile', value);
      themeApplied?.call(profile, value);
      return true;
    }
    if (!SyncMerge.isNewer(updatedAtUtc, localStamp)) {
      return false;
    }
    final changed = await visualTheme(profile) != value;
    await setVisualTheme(
      profile,
      value,
      updatedAtUtc: remoteStamp.toIso8601String(),
    );
    if (changed) {
      themeApplied?.call(profile, value);
    }
    return changed;
  }

  Future<int?> lastActiveProfileId() async {
    final raw = (await SharedPreferences.getInstance()).getInt(
      'home.lastActiveProfileId.v1',
    );
    if (raw == null || raw < 1) {
      return null;
    }
    return raw;
  }

  Future<void> setLastActiveProfileId(int profileId) async {
    if (profileId < 1) {
      throw const FormatException('Profile ID is invalid.');
    }
    if (!await (await SharedPreferences.getInstance()).setInt(
      'home.lastActiveProfileId.v1',
      profileId,
    )) {
      throw StateError('Could not save active profile.');
    }
    notifyCarBrowseChanged();
  }

  Future<DateTime?> launcherPromptSnoozeUntil(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.launcherPromptSnoozeUntil.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    return DateTime.tryParse(raw)?.toUtc();
  }

  Future<void> setLauncherPromptSnoozeUntil(
    int profile,
    DateTime? value,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    if (value == null) {
      if (!await prefs.remove('home.launcherPromptSnoozeUntil.v1.$profile')) {
        throw StateError('Could not clear launcher reminder.');
      }
      return;
    }
    if (!await prefs.setString(
      'home.launcherPromptSnoozeUntil.v1.$profile',
      value.toUtc().toIso8601String(),
    )) {
      throw StateError('Could not save launcher reminder.');
    }
  }

  Future<List<String>> order(int profile) async =>
      (await SharedPreferences.getInstance()).getStringList(
        'home.appOrder.v1.$profile',
      ) ??
      [];

  Future<Set<String>> hiddenApps(int profile) async =>
      ((await SharedPreferences.getInstance()).getStringList(
            'home.hiddenApps.v1.$profile',
          ) ??
          const <String>[])
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toSet();

  Future<void> setHiddenApps(int profile, Set<String> ids) async {
    final values = ids
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    if (!await (await SharedPreferences.getInstance()).setStringList(
      'home.hiddenApps.v1.$profile',
      values,
    )) {
      throw StateError('Could not save hidden apps.');
    }
  }

  Future<void> setAppHidden(int profile, String appId, bool hidden) async {
    final id = appId.trim();
    if (id.isEmpty) {
      throw const FormatException('App ID cannot be empty.');
    }
    final values = await hiddenApps(profile);
    if (hidden) {
      values.add(id);
    } else {
      values.remove(id);
    }
    await setHiddenApps(profile, values);
  }
  Future<void> saveOrder(int profile, List<String> ids) async {
    if (ids.toSet().length != ids.length) {
      throw ArgumentError('Duplicate tile IDs.');
    }
    if (!await (await SharedPreferences.getInstance()).setStringList(
      'home.appOrder.v1.$profile',
      ids,
    )) {
      throw StateError('Could not save app order.');
    }
  }

  Future<String> sleepUrl(int profile) async =>
      (await SharedPreferences.getInstance()).getString(
        'home.sleepUrl.v1.$profile',
      ) ??
      'https://sleep.millitop.net';
  Future<void> setSleepUrl(int profile, String url) async {
    final parsed = Uri.parse(url);
    if (parsed.scheme != 'https' ||
        parsed.host.isEmpty ||
        parsed.userInfo.isNotEmpty) {
      throw const FormatException(
        'Use an HTTPS website without embedded credentials.',
      );
    }
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.sleepUrl.v1.$profile',
      url,
    )) {
      throw StateError('Could not save Sleep Sounds address.');
    }
  }

  /// The person's Moodist mix (Moodist's saved settings as key/value text),
  /// kept per profile so it is the same every night on every device.
  Future<Map<String, String>?> sleepMoodistState(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.sleepMoodist.v1.$profile',
    );
    if (raw == null || raw.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return null;
      }
      return {
        for (final entry in decoded.entries)
          if (entry.value is String) entry.key.toString(): entry.value as String,
      };
    } catch (_) {
      return null;
    }
  }

  Future<void> setSleepMoodistState(
    int profile,
    Map<String, String> state,
  ) async {
    final text = jsonEncode(state);
    if (text.length > 400 * 1024) {
      throw StateError('Moodist settings are too large to save.');
    }
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.sleepMoodist.v1.$profile',
      text,
    )) {
      throw StateError('Could not save the Moodist mix.');
    }
  }

  Future<String> sleepSoundsPreset(int profile) async =>
      (await SharedPreferences.getInstance()).getString(
        'home.sleepSoundsPreset.v1.$profile',
      ) ??
      'overnight-storm';

  Future<void> setSleepSoundsPreset(int profile, String preset) async {
    final normalized = preset.trim();
    if (normalized.isEmpty) {
      throw const FormatException('Sleep Sounds preset cannot be empty.');
    }
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.sleepSoundsPreset.v1.$profile',
      normalized,
    )) {
      throw StateError('Could not save Sleep Sounds preset.');
    }
  }

  Future<double> sleepSoundsVolume(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getDouble(
      'home.sleepSoundsVolume.v1.$profile',
    );
    return (raw ?? 70).clamp(0, 100).toDouble();
  }

  Future<void> setSleepSoundsVolume(int profile, double value) async {
    final normalized = value.clamp(0, 100).toDouble();
    if (!await (await SharedPreferences.getInstance()).setDouble(
      'home.sleepSoundsVolume.v1.$profile',
      normalized,
    )) {
      throw StateError('Could not save Sleep Sounds volume.');
    }
  }

  Future<String> sleepSoundsBackend(int profile) async =>
      (await SharedPreferences.getInstance()).getString(
        'home.sleepSoundsBackend.v1.$profile',
      ) ??
      'embedded';

  Future<void> setSleepSoundsBackend(int profile, String backend) async {
    final normalized = backend.trim().toLowerCase();
    if (normalized != 'browser' && normalized != 'embedded') {
      throw const FormatException(
        'Sleep Sounds backend must be "browser" or "embedded".',
      );
    }
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.sleepSoundsBackend.v1.$profile',
      normalized,
    )) {
      throw StateError('Could not save Sleep Sounds backend.');
    }
  }

  Future<Map<String, double>> sleepSoundsPerSoundVolumes(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.sleepSoundsPerSoundVolumes.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const <String, double>{
        'heavy-rain': 70,
        'thunder': 35,
        'white-noise': 25,
        'pink-noise': 40,
      };
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException(
          'Sleep Sounds per-sound volume map is invalid.',
        );
      }
      final result = <String, double>{};
      for (final entry in decoded.entries) {
        final key = entry.key.toString().trim().toLowerCase();
        final value = (entry.value as num?)?.toDouble();
        if (key.isEmpty || value == null) {
          continue;
        }
        result[key] = value.clamp(0, 100).toDouble();
      }
      if (result.isEmpty) {
        throw const FormatException(
          'Sleep Sounds per-sound volume map is empty.',
        );
      }
      return result;
    } catch (_) {
      return const <String, double>{
        'heavy-rain': 70,
        'thunder': 35,
        'white-noise': 25,
        'pink-noise': 40,
      };
    }
  }

  Future<void> setSleepSoundsPerSoundVolumes(
    int profile,
    Map<String, double> values,
  ) async {
    final normalized = <String, double>{};
    for (final entry in values.entries) {
      final key = entry.key.trim().toLowerCase();
      if (key.isEmpty) {
        continue;
      }
      normalized[key] = entry.value.clamp(0, 100).toDouble();
    }
    if (normalized.isEmpty) {
      throw const FormatException(
        'Sleep Sounds per-sound volume map cannot be empty.',
      );
    }
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.sleepSoundsPerSoundVolumes.v1.$profile',
      jsonEncode(normalized),
    )) {
      throw StateError('Could not save Sleep Sounds per-sound volumes.');
    }
  }

  Future<Map<String, bool>> sleepSoundsEnabledMap(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.sleepSoundsEnabled.v1.$profile',
    );
    const defaults = <String, bool>{
      'heavy-rain': true,
      'thunder': true,
      'white-noise': true,
      'pink-noise': true,
    };
    if (raw == null || raw.trim().isEmpty) {
      return defaults;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return defaults;
      }
      final next = <String, bool>{};
      for (final entry in decoded.entries) {
        final key = entry.key.toString().trim().toLowerCase();
        final value = entry.value;
        if (key.isEmpty || value is! bool) {
          continue;
        }
        next[key] = value;
      }
      if (next.isEmpty) {
        return defaults;
      }
      return next;
    } catch (_) {
      return defaults;
    }
  }

  Future<void> setSleepSoundsEnabledMap(
    int profile,
    Map<String, bool> values,
  ) async {
    final normalized = <String, bool>{};
    for (final entry in values.entries) {
      final key = entry.key.trim().toLowerCase();
      if (key.isEmpty) {
        continue;
      }
      normalized[key] = entry.value;
    }
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.sleepSoundsEnabled.v1.$profile',
      jsonEncode(normalized),
    )) {
      throw StateError('Could not save Sleep Sounds enabled map.');
    }
  }

  Future<int?> sleepSoundsStopAtWeekdayMinutes(int profile) async {
    final value = (await SharedPreferences.getInstance()).getInt(
      'home.sleepSoundsStopAtWeekdayMinutes.v1.$profile',
    );
    if (value == null || value < 0 || value > 1439) {
      return null;
    }
    return value;
  }

  Future<void> setSleepSoundsStopAtWeekdayMinutes(
    int profile,
    int? value,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'home.sleepSoundsStopAtWeekdayMinutes.v1.$profile';
    if (value == null) {
      if (!await prefs.remove(key)) {
        throw StateError('Could not clear Sleep Sounds weekday stop time.');
      }
      return;
    }
    final normalized = value.clamp(0, 1439);
    if (!await prefs.setInt(key, normalized)) {
      throw StateError('Could not save Sleep Sounds weekday stop time.');
    }
  }

  Future<int?> sleepSoundsStopAtWeekendMinutes(int profile) async {
    final value = (await SharedPreferences.getInstance()).getInt(
      'home.sleepSoundsStopAtWeekendMinutes.v1.$profile',
    );
    if (value == null || value < 0 || value > 1439) {
      return null;
    }
    return value;
  }

  Future<void> setSleepSoundsStopAtWeekendMinutes(
    int profile,
    int? value,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'home.sleepSoundsStopAtWeekendMinutes.v1.$profile';
    if (value == null) {
      if (!await prefs.remove(key)) {
        throw StateError('Could not clear Sleep Sounds weekend stop time.');
      }
      return;
    }
    final normalized = value.clamp(0, 1439);
    if (!await prefs.setInt(key, normalized)) {
      throw StateError('Could not save Sleep Sounds weekend stop time.');
    }
  }

  Future<String> liveTvPlaylistUrl(int profile) async =>
      (await SharedPreferences.getInstance()).getString(
        'home.liveTvPlaylistUrl.v1.$profile',
      ) ??
      '';

  Future<void> setLiveTvPlaylistUrl(int profile, String url) async {
    final normalized = validateLiveTvSourceUrl(url);
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.liveTvPlaylistUrl.v1.$profile',
      normalized,
    )) {
      throw StateError('Could not save Live TV playlist address.');
    }
  }

  /// Adult titles (IPTV "XXX -" / "For Adults", Jellyfin "Adult") are
  /// hidden unless the profile turns this on. Synced with the profile.
  Future<bool> showAdultContent(int profile) async =>
      (await SharedPreferences.getInstance()).getBool(
        'media.showAdult.v1.$profile',
      ) ??
      false;

  Future<void> setShowAdultContent(int profile, bool value) async {
    await (await SharedPreferences.getInstance()).setBool(
      'media.showAdult.v1.$profile',
      value,
    );
  }

  Future<String> tmdbApiKey(int profile) async =>
      (await SharedPreferences.getInstance()).getString(
        'home.tmdbApiKey.v1.$profile',
      ) ??
      '';

  Future<void> setTmdbApiKey(int profile, String apiKey) async {
    final cleaned = apiKey.trim();
    if (cleaned.isNotEmpty && !RegExp(r'^[A-Za-z0-9]+$').hasMatch(cleaned)) {
      throw const FormatException(
        'TMDB API key must contain only letters and numbers.',
      );
    }
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.tmdbApiKey.v1.$profile',
      cleaned,
    )) {
      throw StateError('Could not save TMDB API key.');
    }
  }

  Future<SharedFamilyAlbumSettings> sharedFamilyAlbumSettings(
    int profile,
  ) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.sharedFamilyAlbum.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const SharedFamilyAlbumSettings();
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Shared Family Album settings are invalid.');
    }
    return SharedFamilyAlbumSettings.fromJson(
      Map<String, dynamic>.from(decoded),
    );
  }

  Future<void> saveSharedFamilyAlbumSettings(
    int profile,
    SharedFamilyAlbumSettings settings,
  ) async {
    final encoded = jsonEncode(settings.toJson());
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.sharedFamilyAlbum.v1.$profile',
      encoded,
    )) {
      throw StateError('Could not save Shared Family Album settings.');
    }
  }

  Future<PlaybackPerformanceSettings> playbackPerformance(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.playbackPerformance.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const PlaybackPerformanceSettings();
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Playback performance settings are invalid.');
    }
    return PlaybackPerformanceSettings.fromJson(
      Map<String, dynamic>.from(decoded),
    );
  }

  Future<void> savePlaybackPerformance(
    int profile,
    PlaybackPerformanceSettings value,
  ) async {
    final raw = jsonEncode(value.toJson());
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.playbackPerformance.v1.$profile',
      raw,
    )) {
      throw StateError('Could not save playback performance settings.');
    }
  }

  Future<Map<String, dynamic>> subtitleProviderSettings(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.subtitleProviders.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const {};
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Subtitle provider settings are invalid.');
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<void> saveSubtitleProviderSettings(
    int profile,
    Map<String, dynamic> settings,
  ) async {
    final sanitized = <String, dynamic>{};
    for (final entry in settings.entries) {
      final key = entry.key.trim();
      if (key.isEmpty) {
        continue;
      }
      final value = entry.value;
      if (value == null) {
        continue;
      }
      if (value is String) {
        sanitized[key] = value.trim();
      } else if (value is num || value is bool) {
        sanitized[key] = value;
      }
    }
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.subtitleProviders.v1.$profile',
      jsonEncode(sanitized),
    )) {
      throw StateError('Could not save subtitle provider settings.');
    }
  }

  Future<Map<String, dynamic>> liveTvPlayerDefaults(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.liveTvPlayerDefaults.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const {};
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Live TV player defaults are invalid.');
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<void> saveLiveTvPlayerDefaults(
    int profile,
    Map<String, dynamic> settings,
  ) async {
    final sanitized = <String, dynamic>{};
    for (final entry in settings.entries) {
      final key = entry.key.trim();
      if (key.isEmpty) {
        continue;
      }
      final value = entry.value;
      if (value == null) {
        continue;
      }
      if (value is String) {
        sanitized[key] = value.trim();
      } else if (value is num || value is bool) {
        sanitized[key] = value;
      }
    }
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.liveTvPlayerDefaults.v1.$profile',
      jsonEncode(sanitized),
    )) {
      throw StateError('Could not save Live TV player defaults.');
    }
  }

  Future<List<LiveTvSource>> liveTvSources(int profile) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('home.liveTvSources.v1.$profile');
    if (raw == null || raw.trim().isEmpty) {
      final legacy = prefs.getString('home.liveTvPlaylistUrl.v1.$profile');
      if (legacy == null || legacy.trim().isEmpty) {
        return const [];
      }
      final migrated = [
        LiveTvSource(
          id: 'm3u-default',
          name: 'Default Playlist',
          type: 'm3u',
          m3uUrl: legacy.trim(),
        ),
      ];
      await saveLiveTvSources(profile, migrated);
      return migrated;
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('Live TV sources format is invalid.');
    }
    final values = decoded
        .map(
          (entry) =>
              LiveTvSource.fromJson(Map<String, dynamic>.from(entry as Map)),
        )
        .toList();
    if (values.map((source) => source.id).toSet().length != values.length) {
      throw const FormatException('Live TV sources contain duplicate IDs.');
    }
    return values;
  }

  Future<Map<String, dynamic>?> liveTvProviderCatalog(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.liveTvProviderCatalog.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Live TV provider catalog is invalid.');
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<void> saveLiveTvProviderCatalog(
    int profile,
    Map<String, dynamic> payload,
  ) async {
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.liveTvProviderCatalog.v1.$profile',
      jsonEncode(payload),
    )) {
      throw StateError('Could not save Live TV provider catalog.');
    }
  }

  Future<void> saveLiveTvSources(
    int profile,
    List<LiveTvSource> sources,
  ) async {
    if (sources.map((source) => source.id).toSet().length != sources.length) {
      throw const FormatException('Live TV sources contain duplicate IDs.');
    }
    final raw = jsonEncode(sources.map((source) => source.toJson()).toList());
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.liveTvSources.v1.$profile',
      raw,
    )) {
      throw StateError('Could not save Live TV sources.');
    }
  }

  Future<List<LiveTvRecentChannel>> liveTvRecentChannels(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.liveTvRecent.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const [];
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('Recent Live TV format is invalid.');
    }
    final values = <LiveTvRecentChannel>[];
    for (final entry in decoded) {
      if (entry is! Map) {
        continue;
      }
      try {
        values.add(
          LiveTvRecentChannel.fromJson(Map<String, dynamic>.from(entry)),
        );
      } catch (_) {}
    }
    values.sort((a, b) => b.watchedAtUtc.compareTo(a.watchedAtUtc));
    return values;
  }

  Future<void> upsertLiveTvRecentChannel(
    int profile,
    LiveTvRecentChannel channel, {
    int keep = 40,
  }) async {
    final current = await liveTvRecentChannels(profile);
    final merged = [
      channel,
      ...current.where(
        (item) =>
            !(item.sourceId == channel.sourceId &&
                item.channelId == channel.channelId),
      ),
    ].take(keep).toList();
    await _saveLiveTvRecentChannels(profile, merged);
  }

  Future<void> removeLiveTvRecentChannel(
    int profile, {
    required String sourceId,
    required String channelId,
  }) async {
    final current = await liveTvRecentChannels(profile);
    final filtered = current
        .where(
          (item) => !(item.sourceId == sourceId && item.channelId == channelId),
        )
        .toList();
    await _saveLiveTvRecentChannels(profile, filtered);
  }

  Future<List<LiveTvRecentMedia>> liveTvRecentMedia(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.liveTvRecentMedia.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const [];
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('Recent media format is invalid.');
    }
    final values = <LiveTvRecentMedia>[];
    for (final entry in decoded) {
      if (entry is! Map) {
        continue;
      }
      try {
        values.add(
          LiveTvRecentMedia.fromJson(Map<String, dynamic>.from(entry)),
        );
      } catch (_) {}
    }
    values.sort((a, b) => b.watchedAtUtc.compareTo(a.watchedAtUtc));
    return values;
  }

  Future<void> upsertLiveTvRecentMedia(
    int profile,
    LiveTvRecentMedia media, {
    int keep = 80,
  }) async {
    final current = await liveTvRecentMedia(profile);
    final merged = [
      media,
      ...current.where(
        (item) =>
            !(item.sourceId == media.sourceId &&
                item.mediaType == media.mediaType &&
                item.mediaId == media.mediaId),
      ),
    ].take(keep).toList();
    await _saveLiveTvRecentMedia(profile, merged);
  }

  /// The player moved on to another episode of the title that was already in
  /// the history: point that entry at the new episode, so another device
  /// opens the episode being watched rather than one already finished.
  /// Returns false when no history entry belonged to [episodeUrls].
  Future<bool> advanceLiveTvRecentMediaEpisode(
    int profile, {
    required Set<String> episodeUrls,
    required String streamUrl,
    String? subtitle,
    List<QueuedEpisode> upNext = const <QueuedEpisode>[],
  }) async {
    final current = await liveTvRecentMedia(profile);
    final index = current.indexWhere(
      (item) => item.streamUrl != null && episodeUrls.contains(item.streamUrl),
    );
    if (index < 0) {
      return false;
    }
    final old = current[index];
    final updated = LiveTvRecentMedia(
      sourceId: old.sourceId,
      sourceName: old.sourceName,
      mediaType: old.mediaType,
      mediaId: old.mediaId,
      title: old.title,
      subtitle: (subtitle ?? '').trim().isEmpty ? old.subtitle : subtitle,
      posterUrl: old.posterUrl,
      streamUrl: streamUrl,
      watchedAtUtc: DateTime.now().toUtc(),
      // The old queue starts at the wrong episode now: replace it, never keep it.
      upNext: upNext.take(LiveTvRecentMedia.queueLimit).toList(),
    );
    await upsertLiveTvRecentMedia(profile, updated);
    return true;
  }

  Future<void> removeLiveTvRecentMedia(
    int profile, {
    required String sourceId,
    required String mediaType,
    required String mediaId,
  }) async {
    final current = await liveTvRecentMedia(profile);
    final filtered = current
        .where(
          (item) =>
              !(item.sourceId == sourceId &&
                  item.mediaType == mediaType &&
                  item.mediaId == mediaId),
        )
        .toList();
    await _saveLiveTvRecentMedia(profile, filtered);
    // Remember the removal so another device's older copy can't bring it back.
    final removed = await _recentMediaRemoved(profile);
    removed['$sourceId|$mediaType|$mediaId'] = DateTime.now()
        .toUtc()
        .toIso8601String();
    await _saveRecentMediaRemoved(profile, removed);
  }

  Future<Map<String, dynamic>> _recentMediaRemoved(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.liveTvRecentMediaRemoved.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return <String, dynamic>{};
    }
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<void> _saveRecentMediaRemoved(
    int profile,
    Map<String, dynamic> removed,
  ) async {
    await (await SharedPreferences.getInstance()).setString(
      'home.liveTvRecentMediaRemoved.v1.$profile',
      jsonEncode(SyncMerge.mergeRemoved(removed, const {})),
    );
  }

  /// Merges just the watch state of a server snapshot (history, positions,
  /// removals, library playback) into this device. Unlike
  /// [applyLiveTvProfileSyncState] it leaves every other setting alone, so it
  /// is safe to run often in the background.
  Future<void> mergeWatchState(int profile, Map<String, dynamic> state) =>
      _mergeHistoryState(profile, state);

  /// Folds another device's watch history, playback positions and removals
  /// into this device, newest-wins per item. Never discards newer local data.
  Future<void> _mergeHistoryState(
    int profile,
    Map<String, dynamic> state,
  ) async {
    final remoteRemoved = state['recentMediaRemoved'];
    final removed = SyncMerge.mergeRemoved(
      await _recentMediaRemoved(profile),
      remoteRemoved is Map
          ? Map<String, dynamic>.from(remoteRemoved)
          : const <String, dynamic>{},
    );
    await _saveRecentMediaRemoved(profile, removed);

    final local = await liveTvRecentMedia(profile);
    final remoteRecent = state['recentMedia'];
    final remoteEntries = <Map<String, dynamic>>[
      if (remoteRecent is List)
        for (final entry in remoteRecent)
          if (entry is Map) Map<String, dynamic>.from(entry),
    ];
    final mergedRaw = SyncMerge.mergeRecentMedia(
      local.map((item) => item.toJson()),
      remoteEntries,
      removed: removed,
    );
    final merged = <LiveTvRecentMedia>[];
    for (final entry in mergedRaw) {
      try {
        merged.add(LiveTvRecentMedia.fromJson(entry));
      } catch (_) {}
    }
    await _saveLiveTvRecentMedia(profile, merged);

    final remotePlayback = state['libraryPlayback'];
    if (remotePlayback is Map) {
      await _applyLibraryPlaybackState(
        profile,
        Map<String, dynamic>.from(remotePlayback),
      );
    }

    final remoteProgress = state['videoProgress'];
    if (remoteProgress is Map) {
      await VideoPlaybackMemory().importProgress(
        merged.map((item) => item.streamUrl ?? ''),
        Map<String, dynamic>.from(remoteProgress),
      );
    }
  }

  /// Saved playback positions for this profile's history, keyed by
  /// [SyncMerge.urlKey], so another device can resume at the same spot.
  Future<Map<String, dynamic>> _videoProgressSyncState(int profile) async {
    final history = await liveTvRecentMedia(profile);
    return VideoPlaybackMemory().exportProgress(
      history.map((item) => item.streamUrl ?? ''),
    );
  }

  Future<void> _saveLiveTvRecentChannels(
    int profile,
    List<LiveTvRecentChannel> values,
  ) async {
    final encoded = jsonEncode(values.map((item) => item.toJson()).toList());
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.liveTvRecent.v1.$profile',
      encoded,
    )) {
      throw StateError('Could not save recent Live TV channels.');
    }
  }

  Future<void> _saveLiveTvRecentMedia(
    int profile,
    List<LiveTvRecentMedia> values,
  ) async {
    final encoded = jsonEncode(values.map((item) => item.toJson()).toList());
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.liveTvRecentMedia.v1.$profile',
      encoded,
    )) {
      throw StateError('Could not save recent Live TV media.');
    }
  }

  Future<List<LiveTvLibraryItem>> liveTvFavorites(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.liveTvFavorites.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const [];
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('Favorites format is invalid.');
    }
    final items = <LiveTvLibraryItem>[];
    for (final entry in decoded) {
      if (entry is! Map) {
        continue;
      }
      try {
        items.add(LiveTvLibraryItem.fromJson(Map<String, dynamic>.from(entry)));
      } catch (_) {}
    }
    return items;
  }

  Future<void> upsertLiveTvFavorite(
    int profile,
    LiveTvLibraryItem item, {
    int keep = 300,
  }) async {
    final current = await liveTvFavorites(profile);
    final merged = [
      item,
      ...current.where((entry) => entry.key != item.key),
    ].take(keep).toList();
    await _saveLiveTvFavorites(profile, merged);
  }

  Future<void> removeLiveTvFavorite(
    int profile, {
    required String sourceId,
    required String mediaType,
    required String mediaId,
  }) async {
    final current = await liveTvFavorites(profile);
    final key = '$sourceId|$mediaType|$mediaId';
    final filtered = current.where((item) => item.key != key).toList();
    await _saveLiveTvFavorites(profile, filtered);
  }

  Future<void> _saveLiveTvFavorites(
    int profile,
    List<LiveTvLibraryItem> items,
  ) async {
    final encoded = jsonEncode(items.map((item) => item.toJson()).toList());
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.liveTvFavorites.v1.$profile',
      encoded,
    )) {
      throw StateError('Could not save favorites.');
    }
  }

  Future<List<LiveTvUserPlaylist>> liveTvPlaylists(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.liveTvPlaylists.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const [];
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('Playlists format is invalid.');
    }
    final playlists = <LiveTvUserPlaylist>[];
    for (final entry in decoded) {
      if (entry is! Map) {
        continue;
      }
      try {
        playlists.add(
          LiveTvUserPlaylist.fromJson(Map<String, dynamic>.from(entry)),
        );
      } catch (_) {}
    }
    playlists.sort((a, b) => b.updatedAtUtc.compareTo(a.updatedAtUtc));
    return playlists;
  }

  Future<void> upsertLiveTvPlaylist(
    int profile,
    LiveTvUserPlaylist playlist,
  ) async {
    final current = await liveTvPlaylists(profile);
    final merged = [
      playlist,
      ...current.where((entry) => entry.id != playlist.id),
    ];
    await _saveLiveTvPlaylists(profile, merged);
  }

  Future<void> removeLiveTvPlaylist(int profile, String playlistId) async {
    final current = await liveTvPlaylists(profile);
    final filtered = current.where((entry) => entry.id != playlistId).toList();
    await _saveLiveTvPlaylists(profile, filtered);
  }

  Future<void> _saveLiveTvPlaylists(
    int profile,
    List<LiveTvUserPlaylist> playlists,
  ) async {
    final encoded = jsonEncode(playlists.map((item) => item.toJson()).toList());
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.liveTvPlaylists.v1.$profile',
      encoded,
    )) {
      throw StateError('Could not save playlists.');
    }
  }

  Future<Map<String, dynamic>> liveTvUiState(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.liveTvUiState.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const {};
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Live TV UI state format is invalid.');
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<void> saveLiveTvUiState(
    int profile,
    Map<String, dynamic> state,
  ) async {
    final encoded = jsonEncode(state);
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.liveTvUiState.v1.$profile',
      encoded,
    )) {
      throw StateError('Could not save Live TV UI state.');
    }
  }

  Future<Map<String, dynamic>> mavaeVoiceSettings(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.mavaeVoiceSettings.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const {
        'speakResponses': false,
        'speakSensitiveResponses': false,
        'preferredVoiceId': null,
        'preferredVoiceName': null,
        'preferredVoiceLocale': null,
        'speechRate': 0.48,
        'speechVolume': 1.0,
        'speechPitch': 1.0,
      };
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Mavae voice settings format is invalid.');
    }
    return <String, dynamic>{
      'speakResponses': decoded['speakResponses'] == true,
      'speakSensitiveResponses': decoded['speakSensitiveResponses'] == true,
      'preferredVoiceId': decoded['preferredVoiceId']?.toString(),
      'preferredVoiceName': decoded['preferredVoiceName']?.toString(),
      'preferredVoiceLocale': decoded['preferredVoiceLocale']?.toString(),
      'speechRate': double.tryParse(decoded['speechRate']?.toString() ?? ''),
      'speechVolume': double.tryParse(decoded['speechVolume']?.toString() ?? ''),
      'speechPitch': double.tryParse(decoded['speechPitch']?.toString() ?? ''),
    };
  }

  Future<void> saveMavaeVoiceSettings(
    int profile,
    Map<String, dynamic> settings,
  ) async {
    final payload = {
      'speakResponses': settings['speakResponses'] == true,
      'speakSensitiveResponses': settings['speakSensitiveResponses'] == true,
      'preferredVoiceId': settings['preferredVoiceId']?.toString(),
      'preferredVoiceName': settings['preferredVoiceName']?.toString(),
      'preferredVoiceLocale': settings['preferredVoiceLocale']?.toString(),
      'speechRate': double.tryParse(settings['speechRate']?.toString() ?? ''),
      'speechVolume': double.tryParse(
        settings['speechVolume']?.toString() ?? '',
      ),
      'speechPitch': double.tryParse(settings['speechPitch']?.toString() ?? ''),
    };
    final encoded = jsonEncode(payload);
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.mavaeVoiceSettings.v1.$profile',
      encoded,
    )) {
      throw StateError('Could not save Mavae voice settings.');
    }
  }

  Future<List<LiveTvTmdbOverride>> liveTvTmdbOverrides(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'home.liveTvTmdbOverrides.v1.$profile',
    );
    if (raw == null || raw.trim().isEmpty) {
      return const [];
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('TMDB overrides format is invalid.');
    }
    final values = <LiveTvTmdbOverride>[];
    for (final entry in decoded) {
      if (entry is! Map) {
        continue;
      }
      try {
        values.add(
          LiveTvTmdbOverride.fromJson(Map<String, dynamic>.from(entry)),
        );
      } catch (_) {}
    }
    values.sort((a, b) => b.updatedAtUtc.compareTo(a.updatedAtUtc));
    return values;
  }

  Future<void> upsertLiveTvTmdbOverride(
    int profile,
    LiveTvTmdbOverride override,
  ) async {
    final current = await liveTvTmdbOverrides(profile);
    final merged = [
      override,
      ...current.where((entry) => entry.key != override.key),
    ];
    await _saveLiveTvTmdbOverrides(profile, merged.take(1500).toList());
  }

  Future<void> removeLiveTvTmdbOverride(
    int profile, {
    required String sourceId,
    required String mediaType,
    required String mediaId,
  }) async {
    final key = LiveTvTmdbOverride.tmdbOverrideKey(
      sourceId,
      mediaType,
      mediaId,
    );
    final current = await liveTvTmdbOverrides(profile);
    final filtered = current.where((entry) => entry.key != key).toList();
    await _saveLiveTvTmdbOverrides(profile, filtered);
  }

  Future<void> _saveLiveTvTmdbOverrides(
    int profile,
    List<LiveTvTmdbOverride> values,
  ) async {
    final encoded = jsonEncode(values.map((item) => item.toJson()).toList());
    if (!await (await SharedPreferences.getInstance()).setString(
      'home.liveTvTmdbOverrides.v1.$profile',
      encoded,
    )) {
      throw StateError('Could not save TMDB overrides.');
    }
  }

  Future<Map<String, dynamic>> liveTvProfileSyncState(int profile) async {
    Map<String, dynamic>? profileIdentity;
    Map<String, dynamic>? jellyfinAccount;
    try {
      await HouseholdStore.instance.initialize();
      final profileRecord = await HouseholdStore.instance.profileById(profile);
      if (profileRecord != null) {
        String? avatarBase64;
        String? avatarExtension;
        final avatarPath = profileRecord.avatarPath?.trim();
        final inline = avatarDataUriBytes(avatarPath);
        if (inline != null) {
          // Web app: the picture is stored inline.
          if (inline.bytes.length <= _maxInlineSyncedAvatarBytes) {
            avatarBase64 = base64Encode(inline.bytes);
            avatarExtension = inline.extension;
          }
        } else if (!kIsWeb && avatarPath != null && avatarPath.isNotEmpty) {
          final avatarFile = File(avatarPath);
          if (await avatarFile.exists()) {
            final bytes = await avatarFile.readAsBytes();
            if (bytes.length <= _maxInlineSyncedAvatarBytes) {
              avatarBase64 = base64Encode(bytes);
              final dot = avatarPath.lastIndexOf('.');
              if (dot >= 0 && dot < avatarPath.length - 1) {
                avatarExtension = avatarPath.substring(dot + 1).toLowerCase();
              }
            }
          }
        }
        profileIdentity = {
          'id': profileRecord.id,
          'name': profileRecord.name,
          if (avatarBase64 != null) 'avatarBase64': avatarBase64,
          if (avatarExtension != null) 'avatarExtension': avatarExtension,
        };
      }
    } catch (_) {}
    try {
      final account = await JellyfinAccountStore.instance().load(profile);
      if (account != null) {
        jellyfinAccount = {
          ...account.toConfigJson(),
          'accessToken': account.accessToken,
        };
      }
    } catch (_) {}
    final libraryFolders = await _libraryFolderSyncPayload(profile);
    return {
      'visualTheme': await visualTheme(profile),
      if (await visualThemeStamp(profile) case final stamp?)
        'visualThemeUpdatedAtUtc': stamp,
      'appOrder': await order(profile),
      'hiddenApps': (await hiddenApps(profile)).toList()..sort(),
      'recentChannels': (await liveTvRecentChannels(
        profile,
      )).map((item) => item.toJson()).toList(),
      'recentMedia': (await liveTvRecentMedia(
        profile,
      )).map((item) => item.toJson()).toList(),
      'favorites': (await liveTvFavorites(
        profile,
      )).map((item) => item.toJson()).toList(),
      'playlists': (await liveTvPlaylists(
        profile,
      )).map((item) => item.toJson()).toList(),
      'tmdbOverrides': (await liveTvTmdbOverrides(
        profile,
      )).map((item) => item.toJson()).toList(),
      'uiState': await liveTvUiState(profile),
      'showAdultContent': await showAdultContent(profile),
      'playbackPerformance': (await playbackPerformance(profile)).toJson(),
      'subtitleProviders': await subtitleProviderSettings(profile),
      'playerDefaults': await liveTvPlayerDefaults(profile),
      if (await sleepMoodistState(profile) case final moodist?)
        'sleepMoodist': moodist,
      'sharedFamilyAlbum': (await sharedFamilyAlbumSettings(profile)).toJson(),
      'music': await music.profileSyncState(profile),
      'podcasts': (await PodcastStore().load(profile)).toJson(),
      'youtube': (await TubeStore().load(profile)).toJson(),
      'globalPlaylists': (await GlobalPlaylistStore().load(profile)).toJson(),
      if (libraryFolders.isNotEmpty) 'libraryFolders': libraryFolders,
      'libraryPlayback': await libraryPlaybackState(profile),
      'videoProgress': await _videoProgressSyncState(profile),
      'recentMediaRemoved': await _recentMediaRemoved(profile),
      if (profileIdentity != null) 'profileIdentity': profileIdentity,
      if (jellyfinAccount != null) 'jellyfinAccount': jellyfinAccount,
      'syncedAtUtc': DateTime.now().toUtc().toIso8601String(),
    };
  }

  /// The per-item, timestamp-merged parts of the profile sync state.
  Future<Map<String, dynamic>> collectionSyncState(int profile) async => {
    'youtube': (await TubeStore().load(profile)).toJson(),
    'globalPlaylists': (await GlobalPlaylistStore().load(profile)).toJson(),
    'podcasts': (await PodcastStore().load(profile)).toJson(),
    'recentMedia': (await liveTvRecentMedia(
      profile,
    )).map((item) => item.toJson()).toList(),
    'recentMediaRemoved': await _recentMediaRemoved(profile),
    'libraryPlayback': await libraryPlaybackState(profile),
    'videoProgress': await _videoProgressSyncState(profile),
    'visualTheme': await visualTheme(profile),
    if (await visualThemeStamp(profile) case final stamp?)
      'visualThemeUpdatedAtUtc': stamp,
  };

  /// Merges only the per-item, timestamped parts of [state]: collections,
  /// watch history and positions, and the theme (applied only if it was
  /// chosen after this device's). Other settings are left untouched.
  Future<void> mergeCollectionSyncState(
    int profile,
    Map<String, dynamic> state,
  ) async {
    await _mergeHistoryState(profile, state);
    await applyRemoteVisualTheme(
      profile,
      state['visualTheme'],
      state['visualThemeUpdatedAtUtc'],
    );
    final globalPlaylistsRaw = state['globalPlaylists'];
    if (globalPlaylistsRaw is Map) {
      await GlobalPlaylistStore().applySync(
        profile,
        Map<String, dynamic>.from(globalPlaylistsRaw),
      );
    }
    final youtubeRaw = state['youtube'];
    if (youtubeRaw is Map) {
      await TubeStore().applySync(
        profile,
        Map<String, dynamic>.from(youtubeRaw),
      );
    }
    final podcastsRaw = state['podcasts'];
    if (podcastsRaw is Map) {
      await PodcastStore().applySync(
        profile,
        Map<String, dynamic>.from(podcastsRaw),
      );
    }
  }

  Future<void> applyLiveTvProfileSyncState(
    int profile,
    Map<String, dynamic> state,
  ) async {
    await applyRemoteVisualTheme(
      profile,
      state['visualTheme'],
      state['visualThemeUpdatedAtUtc'],
    );

    final appOrderRaw = state['appOrder'];
    if (appOrderRaw is List) {
      final ids = <String>[];
      for (final entry in appOrderRaw) {
        final value = entry.toString().trim();
        if (value.isEmpty || ids.contains(value)) {
          continue;
        }
        ids.add(value);
      }
      await saveOrder(profile, ids);
    }

    final hiddenAppsRaw = state['hiddenApps'];
    if (hiddenAppsRaw is List) {
      final values = <String>{};
      for (final entry in hiddenAppsRaw) {
        final id = entry.toString().trim();
        if (id.isEmpty) {
          continue;
        }
        values.add(id);
      }
      await setHiddenApps(profile, values);
    }

    final recentChannelsRaw = state['recentChannels'];
    if (recentChannelsRaw is List) {
      final channels = <LiveTvRecentChannel>[];
      for (final entry in recentChannelsRaw) {
        if (entry is! Map) {
          continue;
        }
        try {
          channels.add(
            LiveTvRecentChannel.fromJson(Map<String, dynamic>.from(entry)),
          );
        } catch (_) {}
      }
      channels.sort((a, b) => b.watchedAtUtc.compareTo(a.watchedAtUtc));
      await _saveLiveTvRecentChannels(profile, channels.take(40).toList());
    }

    final showAdultRaw = state['showAdultContent'];
    if (showAdultRaw is bool) {
      await setShowAdultContent(profile, showAdultRaw);
    }

    await _mergeHistoryState(profile, state);

    final favoritesRaw = state['favorites'];
    if (favoritesRaw is List) {
      final favorites = <LiveTvLibraryItem>[];
      for (final entry in favoritesRaw) {
        if (entry is! Map) {
          continue;
        }
        try {
          favorites.add(
            LiveTvLibraryItem.fromJson(Map<String, dynamic>.from(entry)),
          );
        } catch (_) {}
      }
      await _saveLiveTvFavorites(profile, favorites.take(300).toList());
    }

    final playlistsRaw = state['playlists'];
    if (playlistsRaw is List) {
      final playlists = <LiveTvUserPlaylist>[];
      for (final entry in playlistsRaw) {
        if (entry is! Map) {
          continue;
        }
        try {
          playlists.add(
            LiveTvUserPlaylist.fromJson(Map<String, dynamic>.from(entry)),
          );
        } catch (_) {}
      }
      await _saveLiveTvPlaylists(profile, playlists);
    }

    final tmdbOverridesRaw = state['tmdbOverrides'];
    if (tmdbOverridesRaw is List) {
      final overrides = <LiveTvTmdbOverride>[];
      for (final entry in tmdbOverridesRaw) {
        if (entry is! Map) {
          continue;
        }
        try {
          overrides.add(
            LiveTvTmdbOverride.fromJson(Map<String, dynamic>.from(entry)),
          );
        } catch (_) {}
      }
      await _saveLiveTvTmdbOverrides(profile, overrides.take(1500).toList());
    }

    final uiStateRaw = state['uiState'];
    if (uiStateRaw is Map) {
      await saveLiveTvUiState(profile, Map<String, dynamic>.from(uiStateRaw));
    }

    final playbackRaw = state['playbackPerformance'];
    if (playbackRaw is Map) {
      await savePlaybackPerformance(
        profile,
        PlaybackPerformanceSettings.fromJson(
          Map<String, dynamic>.from(playbackRaw),
        ),
      );
    }

    final subtitleProviderRaw = state['subtitleProviders'];
    if (subtitleProviderRaw is Map) {
      await saveSubtitleProviderSettings(
        profile,
        Map<String, dynamic>.from(subtitleProviderRaw),
      );
    }

    final sleepMoodistRaw = state['sleepMoodist'];
    if (sleepMoodistRaw is Map) {
      try {
        await setSleepMoodistState(profile, {
          for (final entry in sleepMoodistRaw.entries)
            if (entry.value is String)
              entry.key.toString(): entry.value as String,
        });
      } catch (_) {}
    }

    final playerDefaultsRaw = state['playerDefaults'];
    if (playerDefaultsRaw is Map) {
      await saveLiveTvPlayerDefaults(
        profile,
        Map<String, dynamic>.from(playerDefaultsRaw),
      );
    }

    final familyAlbumRaw = state['sharedFamilyAlbum'];
    if (familyAlbumRaw is Map) {
      await saveSharedFamilyAlbumSettings(
        profile,
        SharedFamilyAlbumSettings.fromJson(
          Map<String, dynamic>.from(familyAlbumRaw),
        ),
      );
    }

    final musicRaw = state['music'];
    if (musicRaw is Map) {
      try {
        await music.applyProfileSyncState(
          profile,
          Map<String, dynamic>.from(musicRaw),
        );
      } catch (_) {}
    }

    final youtubeRaw = state['youtube'];
    final globalPlaylistsRaw = state['globalPlaylists'];
    if (globalPlaylistsRaw is Map) {
      await GlobalPlaylistStore().applySync(
        profile,
        Map<String, dynamic>.from(globalPlaylistsRaw),
      );
    }
    if (youtubeRaw is Map) {
      await TubeStore().applySync(
        profile,
        Map<String, dynamic>.from(youtubeRaw),
      );
    }
    final podcastsRaw = state['podcasts'];
    if (podcastsRaw is Map) {
      await PodcastStore().applySync(
        profile,
        Map<String, dynamic>.from(podcastsRaw),
      );
    }

    final libraryFoldersRaw = state['libraryFolders'];
    if (libraryFoldersRaw is List) {
      await _applyLibraryFolderSyncPayload(profile, libraryFoldersRaw);
    }

    final identityRaw = state['profileIdentity'];
    if (identityRaw is Map) {
      try {
        await HouseholdStore.instance.initialize();
        final localProfile = await HouseholdStore.instance.profileById(profile);
        if (localProfile != null) {
          final name = identityRaw['name']?.toString().trim() ?? '';
          if (name.isNotEmpty && name != localProfile.name) {
            await HouseholdStore.instance.rename(profile, name);
          }
          final avatarBase64 =
              identityRaw['avatarBase64']?.toString().trim() ?? '';
          if (avatarBase64.isNotEmpty) {
            final bytes = base64Decode(avatarBase64);
            if (bytes.length <= _maxSyncedAvatarBytes) {
              final ext = identityRaw['avatarExtension']?.toString().trim();
              await HouseholdStore.instance.setAvatarBytes(
                profile,
                bytes,
                extension: ext == null || ext.isEmpty ? '.png' : ext,
              );
            }
          }

          final jellyfinRaw = state['jellyfinAccount'];
          if (jellyfinRaw is Map) {
            try {
              final payload = Map<String, dynamic>.from(jellyfinRaw);
              final accessToken = payload['accessToken']?.toString() ?? '';
              if (payload['signedOut'] == true) {
                await JellyfinAccountStore.instance().clear(profile);
              } else if (accessToken.isNotEmpty) {
                final account = JellyfinAccount.fromConfigJson(
                  payload,
                  accessToken,
                );
                if (account != null) {
                  await JellyfinAccountStore.instance().save(profile, account);
                }
              }
            } catch (_) {}
          }
        }
      } catch (_) {}
    }
  }

  Future<List<Map<String, dynamic>>> _libraryFolderSyncPayload(
    int profile,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('library.folders.v1.$profile');
    if (raw == null || raw.trim().isEmpty) {
      return const [];
    }
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      return const [];
    }
    final values = <Map<String, dynamic>>[];
    for (final entry in decoded) {
      if (entry is! Map) {
        continue;
      }
      final map = Map<String, dynamic>.from(entry);
      final id = map['id']?.toString().trim() ?? '';
      final label = map['label']?.toString().trim() ?? '';
      final path = map['path']?.toString().trim() ?? '';
      if (id.isEmpty || label.isEmpty || path.isEmpty) {
        continue;
      }
      values.add({
        'id': id,
        'label': label,
        'path': path,
        'recordings': map['recordings'] == true,
      });
      if (values.length >= 100) {
        break;
      }
    }
    return values;
  }

  Future<void> _applyLibraryFolderSyncPayload(
    int profile,
    List<dynamic> rawEntries,
  ) async {
    final values = <Map<String, dynamic>>[];
    final seenIds = <String>{};
    for (final entry in rawEntries) {
      if (entry is! Map) {
        continue;
      }
      final map = Map<String, dynamic>.from(entry);
      final id = map['id']?.toString().trim() ?? '';
      final label = map['label']?.toString().trim() ?? '';
      final path = map['path']?.toString().trim() ?? '';
      if (id.isEmpty || label.isEmpty || path.isEmpty || seenIds.contains(id)) {
        continue;
      }
      seenIds.add(id);
      values.add({
        'id': id,
        'label': label.length > 80 ? label.substring(0, 80) : label,
        'path': path,
        'recordings': map['recordings'] == true,
      });
      if (values.length >= 100) {
        break;
      }
    }
    final prefs = await SharedPreferences.getInstance();
    if (values.isEmpty) {
      await prefs.remove('library.folders.v1.$profile');
      return;
    }
    await prefs.setString('library.folders.v1.$profile', jsonEncode(values));
  }

  Future<Map<String, dynamic>> libraryPlaybackState(int profile) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'library.playback.v1.$profile',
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

  Future<void> saveLibraryPlaybackState(
    int profile, {
    required String itemPath,
    required String title,
    required int positionMs,
    required int durationMs,
    required bool complete,
  }) async {
    final current = await libraryPlaybackState(profile);
    current[itemPath] = {
      'title': title,
      'positionMs': positionMs < 0 ? 0 : positionMs,
      'durationMs': durationMs < 0 ? 0 : durationMs,
      'complete': complete,
      'updatedAtUtc': DateTime.now().toUtc().toIso8601String(),
    };
    if (current.length > 1200) {
      final entries = current.entries.toList()
        ..sort((a, b) {
          final aTime =
              DateTime.tryParse(
                (a.value is Map ? (a.value as Map)['updatedAtUtc'] : null)
                        ?.toString() ??
                    '',
              )?.toUtc() ??
              DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
          final bTime =
              DateTime.tryParse(
                (b.value is Map ? (b.value as Map)['updatedAtUtc'] : null)
                        ?.toString() ??
                    '',
              )?.toUtc() ??
              DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
          return bTime.compareTo(aTime);
        });
      final trimmed = <String, dynamic>{};
      for (final entry in entries.take(1000)) {
        trimmed[entry.key] = entry.value;
      }
      current
        ..clear()
        ..addAll(trimmed);
    }
    await (await SharedPreferences.getInstance()).setString(
      'library.playback.v1.$profile',
      jsonEncode(current),
    );
  }

  Future<void> _applyLibraryPlaybackState(
    int profile,
    Map<String, dynamic> remote,
  ) async {
    final normalized = <String, dynamic>{};
    for (final entry in remote.entries) {
      final key = entry.key.trim();
      if (key.isEmpty || key.length > 2048 || entry.value is! Map) {
        continue;
      }
      final map = Map<String, dynamic>.from(entry.value as Map);
      normalized[key] = {
        'title': map['title']?.toString() ?? '',
        'positionMs': int.tryParse(map['positionMs']?.toString() ?? '') ?? 0,
        'durationMs': int.tryParse(map['durationMs']?.toString() ?? '') ?? 0,
        'complete': map['complete'] == true,
        // No stamp means an old client: it loses to anything stamped.
        'updatedAtUtc':
            map['updatedAtUtc']?.toString() ?? '1970-01-01T00:00:00.000Z',
      };
      if (normalized.length >= 1000) {
        break;
      }
    }
    // Per file, the newest position wins: never replace the whole map.
    final merged = SyncMerge.mergeStampedMaps(
      await libraryPlaybackState(profile),
      normalized,
    );
    await (await SharedPreferences.getInstance()).setString(
      'library.playback.v1.$profile',
      jsonEncode(merged),
    );
  }

  Future<String> tubePipedUrl(int profile) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('youtube.pipedUrl.v1.$profile') ??
        'https://api.piped.private.coffee';
  }

  Future<void> setTubePipedUrl(int profile, String value) async {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.query.isNotEmpty ||
        uri.fragment.isNotEmpty) {
      throw const FormatException(
        'Piped server must be an HTTP(S) URL without credentials, query or fragment.',
      );
    }
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString('youtube.pipedUrl.v1.$profile', value)) {
      throw StateError('Could not save the Piped server.');
    }
  }

  Future<void> clearProfileData(
    int profile, {
    PodcastDownloads? podcastDownloads,
    TubeDownloads? tubeDownloads,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final keys = <String>[
      'home.visualTheme.v1.$profile',
      'podcasts.v1.$profile',
      'youtube.v1.$profile',
      'youtube.pipedUrl.v1.$profile',
      'home.appOrder.v1.$profile',
      'home.hiddenApps.v1.$profile',
      'home.sleepUrl.v1.$profile',
      'home.sleepSoundsPreset.v1.$profile',
      'home.sleepSoundsVolume.v1.$profile',
      'home.sleepSoundsBackend.v1.$profile',
      'home.sleepSoundsPerSoundVolumes.v1.$profile',
      'home.sleepSoundsEnabled.v1.$profile',
      'home.liveTvPlaylistUrl.v1.$profile',
      'home.tmdbApiKey.v1.$profile',
      'home.sharedFamilyAlbum.v1.$profile',
      'home.playbackPerformance.v1.$profile',
      'home.liveTvSources.v1.$profile',
      'home.liveTvRecent.v1.$profile',
      'home.liveTvRecentMedia.v1.$profile',
      'home.liveTvFavorites.v1.$profile',
      'home.liveTvPlaylists.v1.$profile',
      'home.liveTvTmdbOverrides.v1.$profile',
      'home.liveTvUiState.v1.$profile',
      'home.liveTvPlayerDefaults.v1.$profile',
      'weather.auto.v1.$profile.enabled',
      'weather.auto.v1.$profile.forecast',
      'library.folders.v1.$profile',
      'library.playback.v1.$profile',
      'library.tmdb.cache.v1.$profile',
    ];
    for (final key in keys) {
      if (!await prefs.remove(key)) {
        throw StateError('Could not clear profile data for key: $key');
      }
    }
    await (podcastDownloads ?? PodcastDownloads()).clearProfile(profile);
    await (tubeDownloads ?? TubeDownloads()).clearProfile(profile);
  }
}
