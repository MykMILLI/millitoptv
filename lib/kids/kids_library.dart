import '../services/device_connection.dart';
import '../services/home_preferences.dart';
import '../services/live_tv_control.dart';
import '../services/live_tv_playlist.dart';
import '../services/media_catalog_cache.dart';
import '../services/media_catalog_warmup.dart';

/// The movies and shows the Kids profile can draw from, and the profile whose
/// saved catalog they came from.
class KidsCatalog {
  const KidsCatalog(this.profileId, this.entries);

  final int profileId;

  /// (source id, item) pairs.
  final List<(String, LiveTvMediaItem)> entries;
}

/// Gives the Kids profile its own library, so nobody has to open a grown-up
/// profile first.
class KidsLibrary {
  const KidsLibrary._();

  /// A new Kids profile starts with no sources. Copies the household's movie
  /// and show sources (and TMDB key) from the first profile that has them,
  /// once, so the Kids profile owns its own copy from then on.
  static Future<void> ensureSources(
    int kidsProfileId,
    Iterable<int> donorProfileIds, {
    bool ownSources = false,
  }) async {
    // A parent gave the Kids profile sources of its own: never copy a
    // grown-up's login into it again, even if the list is empty.
    if (ownSources) return;
    final prefs = HomePreferences();
    final hasSources = (await prefs.liveTvSources(kidsProfileId)).isNotEmpty;
    final hasKey = (await prefs.tmdbApiKey(kidsProfileId)).trim().isNotEmpty;
    if (hasSources && hasKey) return;
    for (final donor in donorProfileIds) {
      if (donor == kidsProfileId) continue;
      if (!hasSources) {
        final sources = await prefs.liveTvSources(donor);
        if (sources.isEmpty) continue;
        await prefs.saveLiveTvSources(kidsProfileId, sources);
      }
      if (!hasKey) {
        final key = (await prefs.tmdbApiKey(donor)).trim();
        if (key.isNotEmpty) await prefs.setTmdbApiKey(kidsProfileId, key);
      }
      return;
    }
  }

  /// Makes sure the Kids profile has a TMDB key (posters and age ratings):
  /// from a grown-up profile on this device, or else from the dashboard,
  /// which is where the key lives until a profile opens Movies & Series.
  static Future<void> ensureTmdbKey(
    int kidsProfileId,
    Iterable<int> donorProfileIds,
  ) async {
    final prefs = HomePreferences();
    if ((await prefs.tmdbApiKey(kidsProfileId)).trim().isNotEmpty) return;
    final valid = RegExp(r'^[A-Za-z0-9]+$');
    for (final donor in donorProfileIds) {
      final key = (await prefs.tmdbApiKey(donor)).trim();
      if (key.isNotEmpty) {
        await prefs.setTmdbApiKey(kidsProfileId, key);
        return;
      }
    }
    final connection = DeviceConnection.instance;
    if (connection.connectionKey.isEmpty || !connection.isConnected) return;
    for (final id in [kidsProfileId, ...donorProfileIds]) {
      try {
        final remote = await LiveTvControlService()
            .pullConfig(
              expectedConnection: connection.connectionKey,
              profileId: id,
            )
            .timeout(const Duration(seconds: 8));
        final key = remote['tmdbApiKey']?.toString().trim() ?? '';
        if (key.isNotEmpty && valid.hasMatch(key)) {
          await prefs.setTmdbApiKey(kidsProfileId, key);
          return;
        }
      } catch (_) {
        // Try the next profile.
      }
    }
  }

  /// Reads the saved catalog of the first profile in [profileIds] that has
  /// one. The Kids profile comes first; a grown-up profile's catalog, which
  /// the app already keeps fresh, covers the time before the Kids profile has
  /// loaded its own.
  static Future<KidsCatalog> read(List<int> profileIds) async {
    final prefs = HomePreferences();
    final cache = MediaCatalogCache();
    for (final profileId in profileIds) {
      final entries = <(String, LiveTvMediaItem)>[];
      final sources = await prefs.liveTvSources(profileId);
      for (final source in sources) {
        final entry = await cache.source(profileId, source);
        if (entry == null) continue;
        for (final item in entry.movies) {
          entries.add((source.id, item));
        }
        for (final item in entry.series) {
          entries.add((source.id, item));
        }
      }
      if (entries.isNotEmpty) return KidsCatalog(profileId, entries);
    }
    return KidsCatalog(profileIds.first, const []);
  }

  /// Loads and saves the Kids profile's own catalog.
  static Future<void> warm(int kidsProfileId) =>
      MediaCatalogWarmupService.instance.warmProfile(kidsProfileId);
}
