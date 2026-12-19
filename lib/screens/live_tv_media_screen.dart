import 'package:millitop_tv/widgets/net_image.dart';
import 'package:http/http.dart' as http;
import '../services/subtitle_cues.dart';
import 'package:millitop_tv/services/web_fullscreen.dart';
import 'package:millitop_tv/services/player_fullscreen.dart';
import 'package:millitop_tv/services/android_tv_platform.dart';
// ignore_for_file: deprecated_member_use, use_build_context_synchronously, prefer_collection_literals, unnecessary_brace_in_string_interps, unnecessary_string_interpolations

// ignore_for_file: unused_element

import 'dart:async';
import 'dart:convert';
import 'package:millitop_tv/services/io_compat.dart';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_selector/file_selector.dart';
import 'package:media_kit/media_kit.dart';
// ignore: unused_import
import 'package:millitop_tv/services/mpv_property_access.dart';
import 'package:millitop_tv/services/web_proxy.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:window_manager/window_manager.dart';
import '../library/managed_stream_url.dart';
import '../services/web_play_errors.dart';
import '../services/native_play_errors.dart';
import '../library/seasonal_themes.dart';
import '../widgets/redesign/catalog_status.dart';
import '../widgets/redesign/genre_shuffle_chips.dart';
import '../widgets/redesign/seasonal_banner.dart';
import '../services/watch_party/watch_party_service.dart';
import '../services/playlist_hub.dart';
import '../services/global_playlists.dart';
import '../widgets/mixed_playlist_picker.dart';
import '../services/device_connection.dart';
import '../services/firefox_browser.dart';
import '../services/continue_watching.dart';
import '../services/series_episode_cache.dart';
import '../services/home_preferences.dart';
import '../services/playback_progress_rules.dart';
import '../services/sync_merge.dart';
import '../services/profile_sync.dart';
import '../services/jellyfin_client.dart';
import '../services/live_tv_control.dart';
import '../services/live_tv_playlist.dart';
import '../services/m3u_series_grouping.dart';
import '../services/playback_diagnostics.dart';
import '../services/playback_performance.dart';
import '../services/pip_playback.dart';
import '../services/playlist_playback.dart';
import '../services/viewing_sessions.dart';
import '../features/millitop_ai/mavae_access.dart';
import '../features/millitop_ai/mavae_catalog_service.dart' show mediaSearchScore;
import '../services/sleep_mode.dart';
import '../services/live_tv_source.dart';
import '../services/media_catalog_cache.dart';
import '../services/adult_content.dart';
import '../services/app_log.dart';
import 'jellyfin_connect_screen.dart';
import 'diagnostics_screen.dart';
import 'media_home_view.dart';
import '../widgets/tv_media_title_dialog.dart';
import 'playlists_screen.dart';
import 'sleep_mode_panel.dart';
import '../services/subtitle_provider_service.dart';
import '../services/subtitle_query.dart';
import '../services/online_subtitles.dart';
import '../services/video_playback_memory.dart';
import '../theme/millitop_visual_theme.dart';
import '../widgets/redesign/media_library_shell.dart';
import '../widgets/redesign/media_player_chrome.dart';
import '../widgets/redesign/media_side_panels.dart';
import '../profiles/profile_gate.dart';

enum _MediaTab { movies, series, collections, adult }

class _MovieCollectionCluster {
  final String id;
  final String title;
  final List<LiveTvMediaItem> items;
  const _MovieCollectionCluster({
    required this.id,
    required this.title,
    required this.items,
  });
}

enum _MediaSortMode { relevance, title, source, inTheaters, recentlyAdded }

const String _managedSourcePrefix = 'managed:';

/// A date-gated themed collection (e.g. Halloween, Thanksgiving, Christmas).
/// Matches items either by genre name or by a title/description keyword.
class _SeasonalCollection {
  final String id;
  final String label;
  final IconData icon;
  final int startMonth;
  final int startDay;
  final int endMonth;
  final int endDay;
  final Set<String> genres;
  final List<String> keywords;
  const _SeasonalCollection({
    required this.id,
    required this.label,
    required this.icon,
    required this.startMonth,
    required this.startDay,
    required this.endMonth,
    required this.endDay,
    this.genres = const {},
    this.keywords = const [],
  });

  bool isActiveOn(DateTime date) {
    final start = DateTime(date.year, startMonth, startDay);
    final end = DateTime(date.year, endMonth, endDay, 23, 59, 59);
    final probe = DateTime(date.year, date.month, date.day);
    return !probe.isBefore(start) && !probe.isAfter(end);
  }

  int daysUntilEnd(DateTime date) {
    final end = DateTime(date.year, endMonth, endDay);
    return end.difference(DateTime(date.year, date.month, date.day)).inDays;
  }

  bool matches(LiveTvMediaItem item) {
    if (genres.isNotEmpty &&
        item.genres.any(
          (genre) => genres.any((g) => g.toLowerCase() == genre.toLowerCase()),
        )) {
      return true;
    }
    if (keywords.isEmpty) {
      return false;
    }
    final haystack =
        '${item.title} ${item.description ?? ''} ${item.group ?? ''}'
            .toLowerCase();
    return keywords.any((keyword) => haystack.contains(keyword));
  }
}

const List<_SeasonalCollection> _seasonalCollections = [
  _SeasonalCollection(
    id: 'halloween',
    label: 'Halloween',
    icon: Icons.nightlight_round,
    startMonth: 10,
    startDay: 1,
    endMonth: 11,
    endDay: 15,
    genres: {'Horror'},
    keywords: ['halloween'],
  ),
  _SeasonalCollection(
    id: 'thanksgiving',
    label: 'Thanksgiving',
    icon: Icons.restaurant,
    startMonth: 11,
    startDay: 1,
    endMonth: 11,
    endDay: 30,
    keywords: ['thanksgiving'],
  ),
  _SeasonalCollection(
    id: 'christmas',
    label: 'Christmas',
    icon: Icons.ac_unit,
    startMonth: 11,
    startDay: 15,
    endMonth: 12,
    endDay: 31,
    keywords: ['christmas', 'xmas', 'holiday'],
  ),
  _SeasonalCollection(
    id: 'romance',
    label: 'Romance',
    icon: Icons.favorite,
    startMonth: 2,
    startDay: 1,
    endMonth: 2,
    endDay: 28,
    genres: {'Romance'},
    keywords: ['valentine'],
  ),
];

class _ManagedCatalogLibrary {
  final String id;
  final String name;
  final List<LiveTvMediaItem> movies;
  final List<LiveTvMediaItem> series;
  final Map<String, LiveTvSeriesDetails> seriesDetailsById;
  const _ManagedCatalogLibrary({
    required this.id,
    required this.name,
    required this.movies,
    required this.series,
    required this.seriesDetailsById,
  });
}

class _MediaItemSourceOrigin {
  final String sourceId;
  final String sourceName;
  final LiveTvSource? source;
  const _MediaItemSourceOrigin({
    required this.sourceId,
    required this.sourceName,
    this.source,
  });
}

class _LiveTvMediaPaint {
  static MillitopThemeSpec get _spec =>
      MillitopThemeController.instance.current;
  static ColorScheme get _scheme =>
      MillitopThemeController.instance.materialTheme.colorScheme;
  static Color get accent => _spec.accent;
  static Color get panel => _spec.surfaceVariant;
  static Color get onSurface => _scheme.onSurface;
  static Color get onSurface70 => onSurface.withAlpha(179);
  static Color get onSurface60 => onSurface.withAlpha(153);
  static Color get onSurface54 => onSurface.withAlpha(138);
  static Color get onSurface24 => onSurface.withAlpha(61);
  static Color get warning => _scheme.secondary;
  static Color get error => _scheme.error;
  static Color get overlayMuted => _scheme.surface.withAlpha(170);
  static Color get overlayStrong => _scheme.surface.withAlpha(204);
  static Color get overlayOpaque => _scheme.surface.withAlpha(208);
  static Color get transparent => onSurface.withAlpha(0);
}

class _CatalogLoadingModal extends StatefulWidget {
  final String phase;
  final String? sourceName;
  final int stepsCompleted;
  final int stepsTotal;
  final int moviesLoaded;
  final int seriesLoaded;

  const _CatalogLoadingModal({
    required this.phase,
    required this.sourceName,
    required this.stepsCompleted,
    required this.stepsTotal,
    required this.moviesLoaded,
    required this.seriesLoaded,
  });

  @override
  State<_CatalogLoadingModal> createState() => _CatalogLoadingModalState();
}

class _CatalogLoadingModalState extends State<_CatalogLoadingModal> {
  final elapsed = Stopwatch();
  Timer? ticker;

  @override
  void initState() {
    super.initState();
    elapsed.start();
    ticker = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    ticker?.cancel();
    elapsed.stop();
    super.dispose();
  }

  String _timeText(Duration value) =>
      '${value.inMinutes}:${(value.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final progress = widget.stepsTotal > 0
        ? widget.stepsCompleted / widget.stepsTotal
        : null;
    final remaining = progress != null && progress > 0
        ? Duration(
            milliseconds:
                (elapsed.elapsedMilliseconds * (1 - progress) / progress)
                    .round(),
          )
        : null;
    final theme = Theme.of(context);
    return Stack(
      key: const Key('catalog-loading-modal'),
      children: [
        ModalBarrier(
          dismissible: false,
          color: theme.colorScheme.scrim.withAlpha(166),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final large = constraints.maxWidth >= 1100;
            final bodySize = large ? 20.0 : 16.0;
            return Center(
              child: SingleChildScrollView(
                child: Dialog(
                  insetPadding: const EdgeInsets.all(16),
                  constraints: BoxConstraints(maxWidth: large ? 720 : 560),
                  child: Padding(
                    padding: EdgeInsets.all(large ? 32 : 20),
                    child: DefaultTextStyle(
                      style: theme.textTheme.bodyLarge!.copyWith(
                        fontSize: bodySize,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Loading Movies & Series',
                            style: theme.textTheme.headlineSmall!.copyWith(
                              fontSize: large ? 32 : 24,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 20),
                          Semantics(
                            liveRegion: true,
                            child: Text(widget.phase),
                          ),
                          if (widget.sourceName != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              widget.sourceName!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                          const SizedBox(height: 20),
                          LinearProgressIndicator(value: progress),
                          const SizedBox(height: 16),
                          Text(
                            widget.stepsTotal == 0
                                ? 'Discovering your libraries...'
                                : 'Sources loaded: ${widget.stepsCompleted ~/ 2} / ${widget.stepsTotal ~/ 2}',
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 24,
                            runSpacing: 8,
                            children: [
                              Text('Movies: ${widget.moviesLoaded}'),
                              Text('Series: ${widget.seriesLoaded}'),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Text('Elapsed: ${_timeText(elapsed.elapsed)}'),
                          Text(
                            remaining == null
                                ? 'Estimated remaining: calculating...'
                                : 'Estimated remaining: ${_timeText(remaining)}',
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Extra addresses to try for a stream (local files and SMB shares need a
/// platform-specific spelling on Windows).
List<String> playbackUrlCandidates(String rawUrl) {
  final candidates = <String>[];
  final input = rawUrl.trim();
  if (input.isEmpty) {
    return candidates;
  }
  void addCandidate(String value) {
    final normalized = value.trim();
    if (normalized.isEmpty || candidates.contains(normalized)) {
      return;
    }
    candidates.add(normalized);
  }

  addCandidate(input);
  final parsed = Uri.tryParse(input);
  if (parsed != null && parsed.scheme.toLowerCase() == 'file') {
    final localPath = parsed.toFilePath(windows: Platform.isWindows);
    addCandidate(localPath);
    if (Platform.isWindows) {
      addCandidate(Uri.file(localPath, windows: true).toString());
    }
  } else if (parsed != null &&
      parsed.scheme.toLowerCase() == 'smb' &&
      Platform.isWindows &&
      parsed.host.trim().isNotEmpty) {
    final sharePath = parsed.pathSegments
        .where((item) => item.trim().isNotEmpty)
        .map((item) => decodeLeniently(item).trim())
        .join(r'\');
    if (sharePath.isNotEmpty) {
      final uncPath = r'\\' + parsed.host + r'\' + sharePath;
      addCandidate(uncPath);
      addCandidate(Uri.file(uncPath, windows: true).toString());
    }
  }

  return candidates;
}

class LiveTvMediaScreen extends StatefulWidget {
  final int profileId;
  final String? initialSourceId;
  final String? initialMediaType;
  final String? initialMediaId;
  final bool autoResume;

  /// Used by the Kids profile: opens [initialMediaId] and closes itself when
  /// playback ends, never showing the browsable Movies & Series page.
  final bool kidsMode;
  final LiveTvLibraryItem? initialLibraryItem;
  final LiveTvPlaylistService? playlistService;
  final Future<List<LiveTvSource>> Function(int profileId)?
  loadConfiguredSources;
  final DateTime Function()? now;
  final MediaCatalogCache? catalogCache;
  final JellyfinAccountStore? jellyfinStore;
  final JellyfinTransport? jellyfinTransport;
  final PlaylistPlaybackSession? mixedSession;
  final String? mixedSessionEntryId;
  final PlaylistSegmentOpener? playlistSegmentOpener;
  const LiveTvMediaScreen({
    super.key,
    required this.profileId,
    this.initialSourceId,
    this.initialMediaType,
    this.initialMediaId,
    this.autoResume = false,
    this.kidsMode = false,
    this.initialLibraryItem,
    this.playlistService,
    this.loadConfiguredSources,
    this.now,
    this.catalogCache,
    this.jellyfinStore,
    this.jellyfinTransport,
    this.mixedSession,
    this.mixedSessionEntryId,
    this.playlistSegmentOpener,
  });

  @override
  State<LiveTvMediaScreen> createState() => _LiveTvMediaScreenState();
}

class _LiveTvMediaScreenState extends State<LiveTvMediaScreen> {
  late final LiveTvPlaylistService service;
  final liveTvControl = LiveTvControlService();
  final playbackMemory = VideoPlaybackMemory();
  final search = TextEditingController();
  final searchFocus = FocusNode();
  final Map<LiveTvMediaItem, _MediaItemSourceOrigin> mediaItemOrigins = {};
  final Map<String, LiveTvSeriesDetails> _m3uSeriesDetails = {};
  final Map<String, String> _m3uLegacyParents = {};
  Future<void>? _metadataProfileSync;

  List<LiveTvMediaItem> _groupSourceSeries(
    LiveTvSource sourceItem,
    List<LiveTvMediaItem> values,
  ) {
    if (!sourceItem.isM3u) return values;
    final grouped = groupM3uSeries(sourceItem.id, values);
    for (final entry in grouped.details.entries) {
      _m3uSeriesDetails['${sourceItem.id}|${entry.key}'] = entry.value;
    }
    for (final entry in grouped.legacyParents.entries) {
      _m3uLegacyParents['${sourceItem.id}|${entry.key}'] = entry.value;
    }
    for (final item in grouped.items) {
      mediaItemOrigins[item] = _MediaItemSourceOrigin(
        sourceId: sourceItem.id,
        sourceName: sourceItem.name,
        source: sourceItem,
      );
    }
    return grouped.items;
  }

  List<LiveTvSource> sources = [];
  final Map<String, _ManagedCatalogLibrary> managedCatalogBySourceId = {};
  late final MediaCatalogCache catalogCache =
      widget.catalogCache ?? MediaCatalogCache();
  bool managedCatalogLoaded = false;
  bool managedCatalogFromCache = false;
  String? managedCatalogVersion;
  bool checkingForCatalogUpdates = false;

  /// Per-source load state and freshness for the source status strip.
  final Map<String, CatalogSourceState> sourceStates = {};
  final Map<String, DateTime> sourceUpdatedAt = {};

  /// Which seasonal collection Home features: 'auto' (by date), 'off', or a
  /// collection id the user pinned.
  String seasonalPreference = 'auto';
  late final JellyfinAccountStore jellyfinStore =
      widget.jellyfinStore ?? JellyfinAccountStore.instance();
  JellyfinAccount? jellyfinAccount;
  JellyfinApi? jellyfinApi;
  bool jellyfinAccountLoaded = false;
  final Map<String, Future<List<JellyfinEntry>>> jellyfinLibraryFetches = {};
  final Map<String, JellyfinUserData> jellyfinUserData = {};
  List<JellyfinEntry> jellyfinResume = const [];
  Map<String, Map<String, dynamic>> _continueProgress = const {};
  DateTime? _continueLoadedAt;
  List<JellyfinEntry> jellyfinNextUp = const [];
  List<JellyfinEntry> jellyfinLatest = const [];
  List<JellyfinEntry> jellyfinSimilar = const [];
  List<JellyfinEntry> jellyfinAdultResume = const [];
  List<JellyfinEntry> jellyfinAdultLatest = const [];
  String? jellyfinSimilarTo;
  String jellyfinHomeError = '';
  LiveTvSource? source;
  List<LiveTvMediaItem> movies = [];
  List<LiveTvMediaItem> series = [];

  /// Adult titles (IPTV "XXX -" / "For Adults", Jellyfin "Adult" library)
  /// never mix with [movies]/[series]; they only appear in their own tab
  /// and Home row when [showAdult] is on.
  List<LiveTvMediaItem> adultMovies = [];
  List<LiveTvMediaItem> adultSeries = [];
  Set<String> adultIds = {};
  bool showAdult = false;
  List<LiveTvRecentMedia> history = [];
  List<LiveTvLibraryItem> favorites = [];
  List<LiveTvUserPlaylist> playlists = [];
  final Map<String, LiveTvTmdbOverride> _tmdbOverridesByKey = {};
  _MediaTab tab = _MediaTab.movies;

  /// Home hub (rows) vs. the poster grid. Home is the default landing page.
  bool homeView = true;
  _MediaSortMode sortMode = _MediaSortMode.relevance;
  String groupFilter = 'All';
  Set<String> selectedGenres = {};
  bool myListOnly = false;
  String? activeCollectionId;
  bool versionAwareOnly = false;
  bool loading = true;
  bool resumedInitial = false;
  bool allSourcesSelected = false;
  int catalogLoadGeneration = 0;
  String status = '';
  String error = '';
  String catalogPhase = 'Syncing your profile and preparing sources...';
  String? catalogSourceName;
  int catalogStepsCompleted = 0;
  int catalogStepsTotal = 0;
  int catalogMoviesLoaded = 0;
  int catalogSeriesLoaded = 0;
  String? focusedMediaId;
  bool filtersOpen = false;
  double posterCardScale = 1.0;
  final ScrollController _catalogScrollController = ScrollController();
  String? _selectedAlphabetLetter;
  final Map<String, int> _alphabetFirstIndex = <String, int>{};
  int _alphabetCrossAxisCount = 1;
  double _alphabetTileStride = 1;
  Timer? profileSyncDebounce;
  PlaybackPerformanceSettings playbackPerformance =
      const PlaybackPerformanceSettings();

  bool get _isTextInputFocused {
    final focused = FocusManager.instance.primaryFocus;
    final context = focused?.context;
    if (context == null) {
      return false;
    }
    return context.widget is EditableText ||
        context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  @override
  void initState() {
    super.initState();
    service = widget.playlistService ?? const LiveTvPlaylistService();
    unawaited(_loadPosterCardScalePreference());
    _catalogScrollController.addListener(() {
      _updateAlphabetSelectionFromScroll(visibleItems);
    });
    search.addListener(() {
      setState(() {});
      _logSearchSoon();
    });
    unawaited(_initialize());
  }

  Timer? _searchLogDebounce;

  /// Records what people search for (after they stop typing) and whether it
  /// found anything, to improve search and catalog matching later.
  void _logSearchSoon() {
    _searchLogDebounce?.cancel();
    final text = search.text.trim();
    if (text.length < 2) {
      return;
    }
    _searchLogDebounce = Timer(const Duration(milliseconds: 1500), () {
      if (!mounted || search.text.trim() != text) {
        return;
      }
      AppLog.event(
        'media.search',
        props: {
          'query': text,
          'results': visibleItems.length,
          'tab': homeView ? 'home' : tab.name,
        },
      );
    });
  }

  @override
  void dispose() {
    _searchLogDebounce?.cancel();
    profileSyncDebounce?.cancel();
    _catalogScrollController.dispose();
    searchFocus.dispose();
    search.dispose();
    super.dispose();
  }

  DateTime _now() => widget.now?.call() ?? DateTime.now();

  bool _isManagedSource(LiveTvSource item) =>
      item.id.startsWith(_managedSourcePrefix) || item.type == 'managed';

  Future<List<LiveTvSource>> _configuredSources() =>
      widget.loadConfiguredSources?.call(widget.profileId) ??
      HomePreferences().liveTvSources(widget.profileId);

  bool _isManagedSourceId(String value) =>
      value.startsWith(_managedSourcePrefix);

  String _managedSourceId(String libraryId) =>
      '$_managedSourcePrefix$libraryId';

  // ---- Jellyfin -----------------------------------------------------------

  Future<List<LiveTvSource>> _jellyfinSources({bool reload = false}) async {
    if (!jellyfinAccountLoaded || reload) {
      jellyfinAccount = await jellyfinStore.load(widget.profileId);
      jellyfinApi = jellyfinAccount == null
          ? null
          : JellyfinApi.forAccount(
              jellyfinAccount!,
              transport: widget.jellyfinTransport,
            );
      jellyfinAccountLoaded = true;
    }
    return jellyfinAccount?.sources ?? const [];
  }

  bool _isJellyfinSource(LiveTvSource item) => isJellyfinSourceId(item.id);

  void _rememberJellyfin(Iterable<JellyfinEntry> entries) {
    for (final entry in entries) {
      jellyfinUserData[entry.itemId] = entry.userData;
    }
  }

  /// Downloads one Jellyfin library. Movies and series come from the same
  /// request, so concurrent callers share it.
  Future<List<JellyfinEntry>> _jellyfinLibraryEntries(LiveTvSource source) {
    return jellyfinLibraryFetches.putIfAbsent(source.id, () async {
      final account = jellyfinAccount;
      final api = jellyfinApi;
      if (account == null || api == null) {
        return const <JellyfinEntry>[];
      }
      final libraryId = source.id.substring(jellyfinSourcePrefix.length);
      final library = account.libraries.firstWhere(
        (item) => item.id == libraryId,
        orElse: () => JellyfinLibrary(
          id: libraryId,
          name: source.name,
          collectionType: '',
        ),
      );
      try {
        final entries = await api.libraryItems(account.userId, library);
        _rememberJellyfin(entries);
        return entries;
      } catch (_) {
        jellyfinLibraryFetches.remove(source.id);
        rethrow;
      }
    });
  }

  Future<List<LiveTvMediaItem>> _loadMoviesFor(LiveTvSource source) async {
    if (_isJellyfinSource(source)) {
      final entries = await _jellyfinLibraryEntries(source);
      return [
        for (final entry in entries)
          if (!entry.isSeries) entry.media,
      ];
    }
    return service.loadMovies(source);
  }

  Future<List<LiveTvMediaItem>> _loadSeriesFor(LiveTvSource source) async {
    if (_isJellyfinSource(source)) {
      final entries = await _jellyfinLibraryEntries(source);
      return [
        for (final entry in entries)
          if (entry.isSeries) entry.media,
      ];
    }
    return service.loadSeries(source);
  }

  Future<LiveTvSeriesDetails?> _jellyfinSeriesDetails(
    LiveTvMediaItem item,
  ) async {
    final account = jellyfinAccount;
    final api = jellyfinApi;
    if (account == null || api == null) {
      return null;
    }
    final ownId = item.seriesId?.trim() ?? '';
    final seriesId = ownId.isNotEmpty ? ownId : item.id.replaceFirst('jf:', '');
    final entries = await api.episodes(account.userId, seriesId);
    _rememberJellyfin(entries);
    return LiveTvSeriesDetails(
      seriesId: seriesId,
      title: item.title,
      description: item.description,
      posterUrl: item.posterUrl,
      backdropUrl: item.backdropUrl,
      episodes: [
        for (final entry in entries)
          LiveTvSeriesEpisode(
            id: entry.media.id,
            title: entry.media.title,
            streamUrl: entry.media.streamUrl,
            season: entry.season ?? 1,
            episode: entry.episode ?? 0,
            posterUrl: entry.media.backdropUrl ?? entry.media.posterUrl,
            description: entry.media.description,
          ),
      ],
    );
  }

  /// Builds the playback hook for a Jellyfin stream placeholder. Returns
  /// null for every other kind of source.
  JellyfinPlaybackReporter? _jellyfinReporter(String streamUrl) {
    final itemId = jellyfinItemIdFromUrl(streamUrl);
    final account = jellyfinAccount;
    final api = jellyfinApi;
    if (itemId == null || account == null || api == null) {
      return null;
    }
    final userData = jellyfinUserData[itemId];
    return JellyfinPlaybackReporter(
      api: api,
      itemId: itemId,
      userId: account.userId,
      resumeMs: userData == null || userData.played
          ? null
          : userData.positionMs,
      resumeAt: userData?.lastPlayed,
      enabled: account.syncProgress,
    );
  }

  /// Home rows from Jellyfin: resume, next up, recently added, similar.
  Future<void> _loadJellyfinHome() async {
    final account = jellyfinAccount;
    final api = jellyfinApi;
    if (account == null || api == null) {
      if (mounted) {
        setState(() {
          jellyfinResume = const [];
          jellyfinNextUp = const [];
          jellyfinLatest = const [];
          jellyfinSimilar = const [];
          jellyfinAdultResume = const [];
          jellyfinAdultLatest = const [];
        });
      }
      return;
    }
    try {
      final watch = Stopwatch()..start();
      // Rows are requested per library so adult libraries can be skipped
      // entirely (hidden) or kept in their own row (shown).
      final libraries = account.selectedLibraries
          .where(
            (library) => showAdult || !AdultContent.isAdultLabel(library.name),
          )
          .toList();
      Future<List<JellyfinEntry>> safe(
        String row,
        Future<List<JellyfinEntry>> request,
      ) => request.catchError((Object e, StackTrace st) {
        AppLog.warn(
          LogCategory.jellyfin,
          'Jellyfin $row row failed',
          error: e,
          stackTrace: st,
        );
        return <JellyfinEntry>[];
      });
      final perLibrary = await Future.wait([
        for (final library in libraries)
          Future.wait([
            safe(
              'resume',
              api.resume(
                account.userId,
                parentId: library.id,
                group: library.name,
              ),
            ),
            safe(
              'next up',
              api.nextUp(
                account.userId,
                parentId: library.id,
                group: library.name,
              ),
            ),
            safe(
              'latest',
              api.latest(
                account.userId,
                parentId: library.id,
                limit: 12,
                group: library.name,
              ),
            ),
          ]),
      ]);
      final resume = <JellyfinEntry>[];
      final nextUp = <JellyfinEntry>[];
      final latest = <JellyfinEntry>[];
      final adultResume = <JellyfinEntry>[];
      final adultLatest = <JellyfinEntry>[];
      for (var i = 0; i < libraries.length; i++) {
        final adultLibrary = AdultContent.isAdultLabel(libraries[i].name);
        final lists = perLibrary[i];
        for (final entry in lists[0]) {
          (adultLibrary || _isAdultJellyfin(entry) ? adultResume : resume).add(
            entry,
          );
        }
        for (final entry in lists[1]) {
          if (!adultLibrary && !_isAdultJellyfin(entry)) {
            nextUp.add(entry);
          }
        }
        for (final entry in lists[2]) {
          (adultLibrary || _isAdultJellyfin(entry) ? adultLatest : latest).add(
            entry,
          );
        }
      }
      int byLastPlayed(JellyfinEntry a, JellyfinEntry b) =>
          (b.userData.lastPlayed ?? DateTime(1970)).compareTo(
            a.userData.lastPlayed ?? DateTime(1970),
          );
      int byAdded(JellyfinEntry a, JellyfinEntry b) =>
          (b.media.addedAt ?? DateTime(1970)).compareTo(
            a.media.addedAt ?? DateTime(1970),
          );
      resume.sort(byLastPlayed);
      nextUp.sort(byLastPlayed);
      adultResume.sort(byLastPlayed);
      latest.sort(byAdded);
      adultLatest.sort(byAdded);
      _rememberJellyfin([
        ...resume,
        ...nextUp,
        ...latest,
        ...adultResume,
        ...adultLatest,
      ]);
      var similar = const <JellyfinEntry>[];
      String? similarTo;
      final seed = resume.isNotEmpty ? resume.first : null;
      if (seed != null) {
        final seedId = seed.isEpisode
            ? (seed.seriesId ?? seed.itemId)
            : seed.itemId;
        similarTo = seed.isEpisode
            ? (seed.seriesName ?? seed.media.title)
            : seed.media.title;
        similar = (await safe(
          'similar',
          api.similar(account.userId, seedId),
        )).where((entry) => !_isAdultJellyfin(entry)).toList();
      }
      AppLog.info(
        LogCategory.jellyfin,
        'Jellyfin Home rows loaded',
        details: {
          'libraries': libraries.length,
          'resume': resume.length,
          'nextUp': nextUp.length,
          'latest': latest.length,
          'ms': watch.elapsedMilliseconds,
        },
      );
      if (!mounted) {
        return;
      }
      setState(() {
        jellyfinResume = account.showContinueWatching ? resume : const [];
        jellyfinNextUp = nextUp.take(20).toList();
        jellyfinLatest = latest.take(24).toList();
        jellyfinSimilar = similar;
        jellyfinSimilarTo = similarTo;
        jellyfinAdultResume = showAdult && account.showContinueWatching
            ? adultResume
            : const [];
        jellyfinAdultLatest = showAdult
            ? adultLatest.take(24).toList()
            : const [];
        jellyfinHomeError = '';
      });
    } catch (e, st) {
      AppLog.error(
        LogCategory.jellyfin,
        'Jellyfin Home failed to load',
        error: e,
        stackTrace: st,
      );
      if (mounted) {
        setState(() => jellyfinHomeError = e.toString());
      }
    }
  }

  String _managedPathToStreamUrl(String value) => managedPathToStreamUrl(value);

  List<String> _playbackUrlCandidates(String rawUrl) =>
      playbackUrlCandidates(rawUrl);

  String _seriesSlug(String value) {
    final normalized = value.toLowerCase().trim();
    if (normalized.isEmpty) {
      return 'series';
    }
    return normalized.replaceAll(RegExp(r'[^a-z0-9]+'), '-');
  }

  LiveTvSeriesDetails? _managedSeriesDetails({
    required String sourceId,
    required String seriesId,
  }) {
    return managedCatalogBySourceId[sourceId]?.seriesDetailsById[seriesId];
  }

  List<LiveTvSource> _managedSourceList() => managedCatalogBySourceId.values
      .map(
        (library) => LiveTvSource(
          id: library.id,
          name: '${library.name} (SMB)',
          type: 'managed',
        ),
      )
      .toList();

  /// Dashboard (SMB) libraries. Opens from the cached catalog when one exists;
  /// [_refreshManagedCatalog] checks the server for changes afterwards.
  Future<List<LiveTvSource>> _managedSources(
    int profileId, {
    bool preferCache = true,
  }) async {
    final connection = DeviceConnection.instance.connectionKey;
    if (connection.isEmpty ||
        !DeviceConnection.instance.isEnrolled ||
        DeviceConnection.instance.isSuspended) {
      managedCatalogBySourceId.clear();
      managedCatalogLoaded = false;
      return const [];
    }
    if (preferCache) {
      if (managedCatalogLoaded) {
        return _managedSourceList();
      }
      final entry = await catalogCache.managedCatalog(profileId, connection);
      if (entry != null) {
        _parseManagedCatalog(entry.response);
        managedCatalogVersion = entry.version;
        managedCatalogLoaded = true;
        managedCatalogFromCache = true;
        return _managedSourceList();
      }
    }
    final refreshed = await _refreshManagedCatalog(profileId);
    if (!refreshed && !managedCatalogLoaded) {
      final cached = await catalogCache.managedCatalog(profileId, connection);
      if (cached != null) {
        _parseManagedCatalog(cached.response);
        managedCatalogVersion = cached.version;
        managedCatalogLoaded = true;
        managedCatalogFromCache = true;
        AppLog.warn(
          LogCategory.catalog,
          'Using cached dashboard library catalog after refresh failed',
          details: {'profileId': profileId},
        );
      }
    }
    return _managedSourceList();
  }

  /// Asks the server for the dashboard catalog, sending the version we already
  /// have so an unchanged library costs almost nothing. Returns true when the
  /// catalog changed.
  Future<bool> _refreshManagedCatalog(int profileId) async {
    final connection = DeviceConnection.instance.connectionKey;
    if (connection.isEmpty) {
      return false;
    }
    try {
      final response = await liveTvControl.mediaLibraryCatalog(
        expectedConnection: connection,
        profileId: profileId,
        catalogVersion: managedCatalogLoaded ? managedCatalogVersion : null,
      );
      managedCatalogFromCache = false;
      if (response['unchanged'] == true && managedCatalogLoaded) {
        return false;
      }
      final version = response['catalogVersion']?.toString();
      _parseManagedCatalog(response);
      managedCatalogVersion = version;
      managedCatalogLoaded = true;
      unawaited(
        catalogCache.saveManagedCatalog(
          profileId,
          connection,
          response,
          version: version,
        ),
      );
      return true;
    } catch (error, stack) {
      AppLog.warn(
        LogCategory.catalog,
        'Dashboard library catalog refresh failed',
        error: error,
        stackTrace: stack,
        details: {
          'profileId': profileId,
          'hasVersion': managedCatalogVersion != null,
        },
      );
      return false;
    }
  }

  void _parseManagedCatalog(Map<String, dynamic> response) {
    final libraries = response['libraries'];
    if (libraries is! List) {
      managedCatalogBySourceId.clear();
      return;
    }
    final parsedCatalogs = <String, _ManagedCatalogLibrary>{};
    for (final entry in libraries) {
      if (entry is! Map) {
        continue;
      }
      final value = Map<String, dynamic>.from(entry);
      final libraryId = value['id']?.toString().trim() ?? '';
      final libraryName = value['name']?.toString().trim() ?? '';
      if (libraryId.isEmpty || libraryName.isEmpty) {
        continue;
      }
      final sourceId = _managedSourceId(libraryId);
      final movies = <LiveTvMediaItem>[];
      final series = <LiveTvMediaItem>[];
      final seriesDetailsById = <String, LiveTvSeriesDetails>{};
      final rawItems = value['items'];
      if (rawItems is List) {
        for (final rawItem in rawItems) {
          if (rawItem is! Map) {
            continue;
          }
          final item = Map<String, dynamic>.from(rawItem);
          final mediaKind = item['mediaKind']?.toString().trim().toLowerCase();
          if (mediaKind == 'series') {
            continue;
          }
          final itemId = item['id']?.toString().trim() ?? '';
          final title = item['title']?.toString().trim() ?? '';
          final path = item['path']?.toString().trim() ?? '';
          if (itemId.isEmpty || title.isEmpty || path.isEmpty) {
            continue;
          }
          movies.add(
            LiveTvMediaItem(
              id: '$sourceId:movie:$itemId',
              title: title,
              streamUrl: _managedPathToStreamUrl(path),
              posterUrl: item['posterUrl']?.toString(),
              description: item['overview']?.toString(),
              backdropUrl: item['backdropUrl']?.toString(),
              group: libraryName,
              series: false,
            ),
          );
        }
      }
      final rawSeries = value['series'];
      if (rawSeries is List) {
        for (final rawSeriesItem in rawSeries) {
          if (rawSeriesItem is! Map) {
            continue;
          }
          final seriesItem = Map<String, dynamic>.from(rawSeriesItem);
          final seriesTitle = seriesItem['title']?.toString().trim() ?? '';
          if (seriesTitle.isEmpty) {
            continue;
          }
          final seriesId = '$sourceId:series:${_seriesSlug(seriesTitle)}';
          final episodes = <LiveTvSeriesEpisode>[];
          final seasons = seriesItem['seasons'];
          if (seasons is List) {
            for (final rawSeason in seasons) {
              if (rawSeason is! Map) {
                continue;
              }
              final seasonMap = Map<String, dynamic>.from(rawSeason);
              final seasonNumber =
                  int.tryParse(seasonMap['season']?.toString() ?? '') ?? 0;
              final episodesRaw = seasonMap['episodes'];
              if (episodesRaw is! List) {
                continue;
              }
              for (final rawEpisode in episodesRaw) {
                if (rawEpisode is! Map) {
                  continue;
                }
                final episodeMap = Map<String, dynamic>.from(rawEpisode);
                final episodeId = episodeMap['id']?.toString().trim() ?? '';
                final episodeTitle =
                    episodeMap['title']?.toString().trim() ?? '';
                final path = episodeMap['path']?.toString().trim() ?? '';
                if (episodeId.isEmpty || episodeTitle.isEmpty || path.isEmpty) {
                  continue;
                }
                episodes.add(
                  LiveTvSeriesEpisode(
                    id: '$seriesId:$episodeId',
                    title: episodeTitle,
                    streamUrl: _managedPathToStreamUrl(path),
                    season: seasonNumber,
                    episode:
                        int.tryParse(episodeMap['episode']?.toString() ?? '') ??
                        0,
                    posterUrl: episodeMap['posterUrl']?.toString(),
                    description: episodeMap['overview']?.toString(),
                  ),
                );
              }
            }
          }
          if (episodes.isEmpty) {
            continue;
          }
          episodes.sort((a, b) {
            final bySeason = a.season.compareTo(b.season);
            if (bySeason != 0) {
              return bySeason;
            }
            final byEpisode = a.episode.compareTo(b.episode);
            if (byEpisode != 0) {
              return byEpisode;
            }
            return a.title.toLowerCase().compareTo(b.title.toLowerCase());
          });
          final details = LiveTvSeriesDetails(
            seriesId: seriesId,
            title: seriesTitle,
            description: null,
            posterUrl: episodes.first.posterUrl,
            backdropUrl: null,
            episodes: episodes,
          );
          seriesDetailsById[seriesId] = details;
          series.add(
            LiveTvMediaItem(
              id: seriesId,
              title: seriesTitle,
              streamUrl: episodes.first.streamUrl,
              posterUrl: details.posterUrl,
              description: details.description,
              backdropUrl: details.backdropUrl,
              group: libraryName,
              series: true,
              seriesId: seriesId,
            ),
          );
        }
      }
      parsedCatalogs[sourceId] = _ManagedCatalogLibrary(
        id: sourceId,
        name: libraryName,
        movies: movies,
        series: series,
        seriesDetailsById: seriesDetailsById,
      );
    }
    managedCatalogBySourceId
      ..clear()
      ..addAll(parsedCatalogs);
  }

  Future<void> _pullRemoteProfileSnapshot() async {
    final connection = DeviceConnection.instance.connectionKey;
    if (connection.isEmpty || !DeviceConnection.instance.isConnected) {
      return;
    }
    try {
      final remote = await liveTvControl.pullConfig(
        expectedConnection: connection,
        profileId: widget.profileId,
      );
      final tmdbApiKey = remote['tmdbApiKey']?.toString().trim() ?? '';
      if (tmdbApiKey.isNotEmpty) {
        await HomePreferences().setTmdbApiKey(widget.profileId, tmdbApiKey);
      }
      final profileState = remote['profileState'];
      if (profileState is Map) {
        await HomePreferences().applyLiveTvProfileSyncState(
          widget.profileId,
          Map<String, dynamic>.from(profileState),
        );
      }
    } catch (error, stack) {
      AppLog.warn(
        LogCategory.sync,
        'Profile sync pull failed; using local copy',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Future<void> _scheduleProfileSync() async {
    profileSyncDebounce?.cancel();
    profileSyncDebounce = Timer(const Duration(milliseconds: 900), () async {
      final connection = DeviceConnection.instance.connectionKey;
      if (connection.isEmpty || !DeviceConnection.instance.isConnected) {
        return;
      }
      try {
        await liveTvControl.pushConfig(
          expectedConnection: connection,
          profileId: widget.profileId,
          sources: await HomePreferences().liveTvSources(widget.profileId),
          tmdbApiKey: await HomePreferences().tmdbApiKey(widget.profileId),
          profileState: await HomePreferences().liveTvProfileSyncState(
            widget.profileId,
          ),
        );
      } catch (error, stack) {
        AppLog.warn(
          LogCategory.sync,
          'Profile sync push failed',
          error: error,
          stackTrace: stack,
        );
      }
    });
  }

  Future<List<List<LiveTvSource>>> _discoverCatalogSources({
    bool forceRefresh = false,
  }) async {
    final watch = Stopwatch()..start();
    final result = await Future.wait([
      _configuredSources(),
      _managedSources(widget.profileId, preferCache: !forceRefresh),
      _jellyfinSources(),
    ]);
    AppLog.event(
      AndroidTvPlatform.instance.isTv
          ? 'tv.catalog.discovery'
          : 'catalog.discovery',
      props: {'ms': watch.elapsedMilliseconds},
    );
    return result;
  }

  Future<void> _initialize() async {
    try {
      // Profile sync (history, favorites, playlists, TMDB key) runs alongside
      // the catalog instead of blocking it.
      final profileSync = _pullRemoteProfileSnapshot().then((_) async {
        final nextHistory = await HomePreferences().liveTvRecentMedia(
          widget.profileId,
        );
        final nextFavorites = await HomePreferences().liveTvFavorites(
          widget.profileId,
        );
        final nextPlaylists = await HomePreferences().liveTvPlaylists(
          widget.profileId,
        );
        final nextTmdbOverrides = await HomePreferences().liveTvTmdbOverrides(
          widget.profileId,
        );
        if (mounted) {
          setState(() {
            history = nextHistory;
            favorites = nextFavorites;
            playlists = nextPlaylists;
            _tmdbOverridesByKey
              ..clear()
              ..addEntries(
                nextTmdbOverrides.map((entry) => MapEntry(entry.key, entry)),
              );
          });
        }
      });
      _metadataProfileSync = profileSync;
      playbackPerformance = await HomePreferences().playbackPerformance(
        widget.profileId,
      );
      showAdult = await HomePreferences().showAdultContent(widget.profileId);
      seasonalPreference =
          (await SharedPreferences.getInstance()).getString(
            _seasonalPreferenceKey,
          ) ??
          'auto';
      AppLog.event(
        'screen.view',
        props: {'screen': 'movies_series', 'adultVisible': showAdult},
      );
      final sourceGroups = await _discoverCatalogSources();
      sources = sourceGroups.expand((group) => group).toList();
      unawaited(_loadJellyfinHome());
      history = await HomePreferences().liveTvRecentMedia(widget.profileId);
      favorites = await HomePreferences().liveTvFavorites(widget.profileId);
      playlists = await HomePreferences().liveTvPlaylists(widget.profileId);
      final tmdbOverrides = await HomePreferences().liveTvTmdbOverrides(
        widget.profileId,
      );
      _tmdbOverridesByKey
        ..clear()
        ..addEntries(tmdbOverrides.map((entry) => MapEntry(entry.key, entry)));
      if (!mounted) {
        return;
      }
      if (sources.isEmpty) {
        // With no cached dashboard catalog, wait for the profile sync before
        // concluding that nothing is configured.
        await profileSync;
        if (!mounted) {
          return;
        }
        setState(() {
          loading = false;
          error =
              'Add a source in Live TV > Manage Sources or enable SMB libraries in the dashboard.';
        });
        return;
      }
      source = sources.firstWhere(
        (item) => item.id == widget.initialSourceId,
        orElse: () => sources.first,
      );
      allSourcesSelected =
          widget.initialSourceId == null || widget.initialSourceId!.isEmpty;
      if (widget.initialMediaType == 'series') {
        tab = _MediaTab.series;
        homeView = false;
      } else if (widget.initialMediaType == 'movie') {
        tab = _MediaTab.movies;
        homeView = false;
      }
      await _loadCatalog();
    } catch (e, st) {
      AppLog.error(
        LogCategory.catalog,
        'Movies & Series failed to start',
        error: e,
        stackTrace: st,
      );
      if (mounted) {
        setState(() {
          loading = false;
          error = e.toString().replaceFirst('Bad state: ', '');
        });
      }
    }
  }

  void _applyCatalog(
    List<LiveTvSource> activeSources,
    List<List<LiveTvMediaItem>> moviesBySource,
    List<List<LiveTvMediaItem>> seriesBySource,
  ) {
    final mergedMovies = <LiveTvMediaItem>[];
    final mergedSeries = <LiveTvMediaItem>[];
    final nextAdultMovies = <LiveTvMediaItem>[];
    final nextAdultSeries = <LiveTvMediaItem>[];
    mediaItemOrigins.clear();
    _m3uSeriesDetails.clear();
    _m3uLegacyParents.clear();
    for (var i = 0; i < activeSources.length; i++) {
      final sourceItem = activeSources[i];
      final origin = _MediaItemSourceOrigin(
        sourceId: sourceItem.id,
        sourceName: sourceItem.name,
        source: _isManagedSource(sourceItem) ? null : sourceItem,
      );
      final adultSource = _isAdultSource(sourceItem);
      for (final item in moviesBySource[i]) {
        mediaItemOrigins[item] = origin;
        if (adultSource || AdultContent.isAdult(item)) {
          nextAdultMovies.add(item);
        } else {
          mergedMovies.add(item);
        }
      }
      for (final item in _groupSourceSeries(sourceItem, seriesBySource[i])) {
        mediaItemOrigins[item] = origin;
        if (adultSource || AdultContent.isAdult(item)) {
          nextAdultSeries.add(item);
        } else {
          mergedSeries.add(item);
        }
      }
    }
    movies = mergedMovies;
    series = mergedSeries;
    _applyTmdbOverridesToCatalog();
    adultIds = {
      ...adultIds,
      for (final item in nextAdultMovies) item.id,
      for (final item in nextAdultSeries) item.id,
    };
    // Hidden adult titles are dropped from memory entirely.
    adultMovies = showAdult ? nextAdultMovies : const [];
    adultSeries = showAdult ? nextAdultSeries : const [];
    if (!showAdult && tab == _MediaTab.adult) {
      tab = _MediaTab.movies;
    }
  }

  bool _isAdultSource(LiveTvSource item) =>
      AdultContent.isAdultLabel(item.name);

  /// Sources the user can see: adult-only sources/libraries are hidden
  /// unless adult content is turned on.
  List<LiveTvSource> get _visibleSources => showAdult
      ? sources
      : sources.where((item) => !_isAdultSource(item)).toList();

  /// True for any history/favorite/Jellyfin row that belongs in the Adult
  /// section rather than the regular rows.
  bool _isAdultRef({String? id, String title = '', String? sourceName}) =>
      (id != null && adultIds.contains(id)) ||
      AdultContent.isAdultEntry(title: title, sourceName: sourceName);

  bool _isAdultJellyfin(JellyfinEntry entry) =>
      adultIds.contains(entry.media.id) ||
      adultIds.contains(entry.itemId) ||
      AdultContent.isAdult(entry.media);

  List<LiveTvMediaItem>? _adultCombined;
  List<LiveTvMediaItem>? _adultCombinedMovies;
  List<LiveTvMediaItem>? _adultCombinedSeries;

  List<LiveTvMediaItem> get adultItems {
    if (_adultCombined == null ||
        !identical(_adultCombinedMovies, adultMovies) ||
        !identical(_adultCombinedSeries, adultSeries)) {
      _adultCombinedMovies = adultMovies;
      _adultCombinedSeries = adultSeries;
      _adultCombined = [...adultMovies, ...adultSeries];
    }
    return _adultCombined!;
  }

  /// Items for the current grid tab.
  List<LiveTvMediaItem> get _tabItems => switch (tab) {
    _MediaTab.movies => movies,
    _MediaTab.series => series,
    _MediaTab.collections => movies,
    _MediaTab.adult => showAdult ? adultItems : const [],
  };

  Future<void> _setShowAdult(bool value) async {
    if (value == showAdult) {
      return;
    }
    await HomePreferences().setShowAdultContent(widget.profileId, value);
    AppLog.audit(
      'Adult content ${value ? 'shown' : 'hidden'}',
      details: {'profileId': widget.profileId},
    );
    if (!mounted) {
      return;
    }
    setState(() {
      showAdult = value;
      if (!value) {
        adultMovies = const [];
        adultSeries = const [];
        if (tab == _MediaTab.adult) {
          tab = _MediaTab.movies;
        }
        if (source != null && _isAdultSource(source!)) {
          allSourcesSelected = true;
        }
      }
    });
    unawaited(_scheduleProfileSync());
    await _loadCatalog();
    unawaited(_loadJellyfinHome());
  }

  /// Opens the catalog from the local cache when possible, so the screen is
  /// usable immediately. Only sources that have never been loaded (or a
  /// manual reload via [forceRefresh]) block on the network; everything else
  /// is checked for changes in the background by [_checkCatalogForChanges].
  Future<void> _loadCatalog({
    bool forceRefresh = false,
    Set<String> refreshSourceIds = const {},
  }) async {
    if (!mounted) {
      return;
    }
    final generation = ++catalogLoadGeneration;
    final tvMode = AndroidTvPlatform.instance.isTv;
    final openWatch = Stopwatch()..start();
    Timer? tvPublishTimer;
    bool tvFirstPublished = false;
    void recordFirstAvailable() {
      if (!tvFirstPublished && (movies.isNotEmpty || series.isNotEmpty)) {
        tvFirstPublished = true;
        AppLog.event(
          tvMode ? 'tv.catalog.first_available' : 'catalog.first_available',
          props: {
            'ms': openWatch.elapsedMilliseconds,
            'movies': movies.length,
            'series': series.length,
          },
        );
      }
    }

    setState(() {
      error = '';
      checkingForCatalogUpdates = false;
      catalogPhase = 'Checking configured and dashboard sources...';
      catalogSourceName = null;
      catalogStepsCompleted = 0;
      catalogStepsTotal = 0;
      catalogMoviesLoaded = 0;
      catalogSeriesLoaded = 0;
      if (forceRefresh) {
        loading = true;
      }
    });
    try {
      final sourceGroups = await _discoverCatalogSources(
        forceRefresh: forceRefresh,
      );
      if (!mounted || generation != catalogLoadGeneration) {
        return;
      }
      if (forceRefresh) {
        jellyfinLibraryFetches.clear();
        unawaited(_loadJellyfinHome());
      }
      final previousSourceId = source?.id;
      sources = sourceGroups.expand((group) => group).toList();
      unawaited(
        catalogCache.retainSources(
          widget.profileId,
          sources.map((item) => item.id),
        ),
      );
      if (sources.isEmpty) {
        if (mounted) {
          setState(() {
            loading = false;
            movies = const [];
            series = const [];
            error =
                'No VOD sources are available. Add Live TV sources or enable SMB libraries in the dashboard.';
          });
        }
        return;
      }
      final selected = previousSourceId == null
          ? (source ?? sources.first)
          : sources.firstWhere(
              (item) => item.id == previousSourceId,
              orElse: () => sources.first,
            );
      source = selected;
      final visible = _visibleSources;
      final activeSources = allSourcesSelected || !visible.contains(selected)
          ? List<LiveTvSource>.from(visible)
          : <LiveTvSource>[selected];
      final cachedEntries = await Future.wait([
        for (final activeSource in activeSources)
          catalogCache.source(widget.profileId, activeSource),
      ]);
      final cached = <String, MediaCatalogCacheEntry?>{
        for (var i = 0; i < activeSources.length; i++)
          activeSources[i].id: cachedEntries[i],
      };
      final needsFetch = activeSources
          .where(
            (item) =>
                !_isManagedSource(item) &&
                (forceRefresh ||
                    refreshSourceIds.contains(item.id) ||
                    cached[item.id] == null),
          )
          .toList();
      setState(() {
        for (final item in needsFetch) {
          sourceStates[item.id] = CatalogSourceState.updating;
        }
        if (needsFetch.isNotEmpty && refreshSourceIds.isEmpty) {
          loading = true;
        }
        catalogStepsTotal = needsFetch.length * 2;
        catalogPhase = needsFetch.length > 1
            ? 'Loading ${needsFetch.length} sources in parallel...'
            : 'Loading movies and series...';
        status = allSourcesSelected
            ? 'Loading movies and series from ${activeSources.length} source(s)...'
            : 'Loading movies and series from ${selected.name}...';
      });
      final loadWatch = Stopwatch()..start();
      final moviesBySource = List<List<LiveTvMediaItem>>.filled(
        activeSources.length,
        const [],
      );
      final seriesBySource = List<List<LiveTvMediaItem>>.filled(
        activeSources.length,
        const [],
      );
      // Index -> ids that already went through metadata enrichment. A null
      // value means "enrich everything" (first load of that source).
      final enrichQueue = <int, Set<String>?>{};
      final unsaved = <int>{};
      final failures = <String>[];
      Object? firstFailure;
      StackTrace? firstFailureStack;
      // Show each source as soon as it is ready so one slow or uncached
      // source (for example a large Jellyfin library) never blocks the rest.
      void scheduleTvProgress() {
        if (tvPublishTimer != null) {
          return;
        }
        tvPublishTimer = Timer(const Duration(milliseconds: 80), () {
          tvPublishTimer = null;
          if (!mounted ||
              generation != catalogLoadGeneration ||
              (moviesBySource.every((items) => items.isEmpty) &&
                  seriesBySource.every((items) => items.isEmpty))) {
            return;
          }
          setState(() {
            _applyCatalog(activeSources, moviesBySource, seriesBySource);
            loading = false;
            checkingForCatalogUpdates = true;
            status =
                'Available titles are ready. Remaining libraries are loading...';
          });
          recordFirstAvailable();
        });
      }

      Future<void> loadOne(int i) async {
        final activeSource = activeSources[i];
        final entry = cached[activeSource.id];
        if (_isManagedSource(activeSource)) {
          final managed = managedCatalogBySourceId[activeSource.id];
          moviesBySource[i] = MediaCatalogCache.mergeKeepingMetadata(
            managed?.movies ?? const [],
            entry?.movies ?? const [],
          );
          seriesBySource[i] = MediaCatalogCache.mergeKeepingMetadata(
            managed?.series ?? const [],
            entry?.series ?? const [],
          );
          enrichQueue[i] = entry == null ? null : _idsOf(entry);
          sourceStates[activeSource.id] = CatalogSourceState.ready;
          sourceUpdatedAt[activeSource.id] = entry?.savedAt ?? _now();
          scheduleTvProgress();
          return;
        }
        if (entry != null &&
            !forceRefresh &&
            !refreshSourceIds.contains(activeSource.id)) {
          moviesBySource[i] = entry.movies;
          seriesBySource[i] = entry.series;
          enrichQueue[i] = _idsOf(entry);
          sourceStates[activeSource.id] = CatalogSourceState.ready;
          sourceUpdatedAt[activeSource.id] = entry.savedAt;
          scheduleTvProgress();
          return;
        }
        final watch = Stopwatch()..start();
        void progress(int movieCount, int seriesCount) {
          if (!mounted || generation != catalogLoadGeneration) {
            return;
          }
          setState(() {
            catalogSourceName = activeSource.name;
            catalogMoviesLoaded += movieCount;
            catalogSeriesLoaded += seriesCount;
            catalogStepsCompleted++;
          });
        }

        // Movies and series are requested together; the playlist service
        // shares one download when both come from the same M3U.
        final results =
            await Future.wait([
              _loadMoviesFor(activeSource).then((value) {
                progress(value.length, 0);
                return value;
              }),
              _loadSeriesFor(activeSource).then((value) {
                progress(0, value.length);
                return value;
              }),
            ]).catchError((Object e, StackTrace st) {
              AppLog.error(
                LogCategory.catalog,
                'Failed to load source "${activeSource.name}"',
                error: e,
                stackTrace: st,
                details: {
                  'sourceId': activeSource.id,
                  'type': activeSource.type,
                },
              );
              failures.add(activeSource.name);
              firstFailure ??= e;
              firstFailureStack ??= st;
              // Fall back to whatever was cached so one bad source does not
              // block the rest of the catalog.
              return <List<LiveTvMediaItem>>[
                entry?.movies ?? const [],
                entry?.series ?? const [],
              ];
            });
        AppLog.info(
          LogCategory.catalog,
          'Loaded source "${activeSource.name}"',
          details: {
            'sourceId': activeSource.id,
            'movies': results[0].length,
            'series': results[1].length,
            'ms': watch.elapsedMilliseconds,
          },
        );
        moviesBySource[i] = MediaCatalogCache.mergeKeepingMetadata(
          results[0],
          entry?.movies ?? const [],
        );
        seriesBySource[i] = MediaCatalogCache.mergeKeepingMetadata(
          results[1],
          entry?.series ?? const [],
        );
        enrichQueue[i] = entry == null ? null : _idsOf(entry);
        if (!failures.contains(activeSource.name)) {
          unsaved.add(i);
          sourceStates[activeSource.id] = CatalogSourceState.ready;
          sourceUpdatedAt[activeSource.id] = _now();
        } else {
          sourceStates[activeSource.id] = CatalogSourceState.unreachable;
          if (entry != null) {
            sourceUpdatedAt[activeSource.id] = entry.savedAt;
          }
        }
        scheduleTvProgress();
      }

      await Future.wait([
        for (var i = 0; i < activeSources.length; i++) loadOne(i),
      ]);
      tvPublishTimer?.cancel();
      if (needsFetch.isNotEmpty) {
        AppLog.info(
          LogCategory.catalog,
          'Catalog network load finished',
          details: {
            'sources': needsFetch.length,
            'failed': failures.length,
            'ms': loadWatch.elapsedMilliseconds,
          },
        );
      }
      if (!mounted || generation != catalogLoadGeneration) {
        return;
      }
      // Nothing loaded and nothing cached: show the error instead of an
      // empty library.
      if (firstFailure != null &&
          moviesBySource.every((list) => list.isEmpty) &&
          seriesBySource.every((list) => list.isEmpty)) {
        Error.throwWithStackTrace(firstFailure!, firstFailureStack!);
      }
      setState(() {
        _applyCatalog(activeSources, moviesBySource, seriesBySource);
        loading = false;
        status = failures.isEmpty
            ? 'Loaded ${movies.length} movies and ${series.length} series'
            : 'Loaded ${movies.length} movies and ${series.length} series. '
                  'Could not refresh: ${failures.join(', ')} (see Diagnostics).';
      });
      recordFirstAvailable();
      // Save freshly downloaded lists right away so the next visit is instant
      // even if metadata enrichment is interrupted.
      for (final i in unsaved) {
        unawaited(
          catalogCache.saveSource(
            widget.profileId,
            activeSources[i],
            movies: moviesBySource[i],
            series: seriesBySource[i],
          ),
        );
      }
      unawaited(
        _checkCatalogForChanges(
          generation: generation,
          activeSources: activeSources,
          moviesBySource: moviesBySource,
          seriesBySource: seriesBySource,
          cached: cached,
          enrichQueue: enrichQueue,
          refreshedSourceIds: {for (final i in unsaved) activeSources[i].id},
        ),
      );
      await _tryAutoResume();
      if (widget.kidsMode && mounted) {
        final route = ModalRoute.of(context);
        if (route != null && route.isCurrent) Navigator.of(context).pop();
      }
    } catch (e, st) {
      AppLog.error(
        LogCategory.catalog,
        'Movies & Series catalog failed to load',
        error: e,
        stackTrace: st,
      );
      if (mounted && generation == catalogLoadGeneration) {
        setState(() {
          loading = false;
          error = e.toString().replaceFirst('Bad state: ', '');
          checkingForCatalogUpdates = false;
        });
      }
    } finally {
      tvPublishTimer?.cancel();
    }
  }

  static Set<String> _idsOf(MediaCatalogCacheEntry entry) => {
    for (final item in entry.movies) item.id,
    for (final item in entry.series) item.id,
  };

  void _applyTmdbOverridesToCatalog() {
    if (_tmdbOverridesByKey.isEmpty) {
      return;
    }
    movies = _applyTmdbOverridesToList(movies, mediaType: 'movie');
    series = _applyTmdbOverridesToList(series, mediaType: 'series');
  }

  List<LiveTvMediaItem> _applyTmdbOverridesToList(
    List<LiveTvMediaItem> items, {
    required String mediaType,
  }) {
    if (items.isEmpty) {
      return items;
    }
    final updated = <LiveTvMediaItem>[];
    var changed = false;
    for (final item in items) {
      final origin = mediaItemOrigins[item];
      if (origin == null) {
        updated.add(item);
        continue;
      }
      final key = LiveTvTmdbOverride.tmdbOverrideKey(
        origin.sourceId,
        mediaType,
        item.id,
      );
      final override = _tmdbOverridesByKey[key];
      if (override == null) {
        updated.add(item);
        continue;
      }
      final patched = _itemWithTmdbOverride(item, override);
      updated.add(patched);
      if (!identical(patched, item)) {
        mediaItemOrigins.remove(item);
        mediaItemOrigins[patched] = origin;
        changed = true;
      }
    }
    return changed ? updated : items;
  }

  LiveTvTmdbOverride? _tmdbOverrideForItem(
    LiveTvMediaItem item, {
    String? mediaType,
  }) {
    final origin = mediaItemOrigins[item];
    if (origin == null) {
      return null;
    }
    final type = mediaType ?? (item.series ? 'series' : 'movie');
    final key = LiveTvTmdbOverride.tmdbOverrideKey(
      origin.sourceId,
      type,
      item.id,
    );
    return _tmdbOverridesByKey[key];
  }

  LiveTvMediaItem _itemWithTmdbOverride(
    LiveTvMediaItem item,
    LiveTvTmdbOverride override,
  ) {
    final title = override.title?.trim();
    final poster = override.posterUrl?.trim();
    final backdrop = override.backdropUrl?.trim();
    final overview = override.overview?.trim();
    final genres = override.genres;
    return LiveTvMediaItem(
      id: item.id,
      title: title == null || title.isEmpty ? item.title : title,
      streamUrl: item.streamUrl,
      posterUrl: poster == null || poster.isEmpty ? item.posterUrl : poster,
      description: overview == null || overview.isEmpty
          ? item.description
          : overview,
      backdropUrl: backdrop == null || backdrop.isEmpty
          ? item.backdropUrl
          : backdrop,
      group: item.group,
      series: item.series,
      seriesId: item.seriesId,
      year: override.year ?? item.year,
      genres: genres.isEmpty ? item.genres : genres,
      releaseDate: override.releaseDate ?? item.releaseDate,
      addedAt: item.addedAt,
    );
  }

  /// Background pass after the catalog is on screen:
  /// 1. asks the dashboard whether its SMB catalog changed (version check),
  /// 2. re-downloads provider lists whose cache is older than
  ///    [MediaCatalogCache.freshFor],
  /// 3. looks up TMDB metadata only for titles that are new,
  /// and updates the grid in place only if something actually changed.
  Future<void> _checkCatalogForChanges({
    required int generation,
    required List<LiveTvSource> activeSources,
    required List<List<LiveTvMediaItem>> moviesBySource,
    required List<List<LiveTvMediaItem>> seriesBySource,
    required Map<String, MediaCatalogCacheEntry?> cached,
    required Map<int, Set<String>?> enrichQueue,
    required Set<String> refreshedSourceIds,
  }) async {
    bool stale() => !mounted || generation != catalogLoadGeneration;
    final movieLists = [...moviesBySource];
    final seriesLists = [...seriesBySource];
    final changed = <int>{};
    final before = MediaCatalogCache.signature(movies, series);
    if (stale()) {
      return;
    }
    setState(() => checkingForCatalogUpdates = true);
    try {
      final hasManaged = activeSources.any(_isManagedSource);
      if (hasManaged && managedCatalogFromCache) {
        final managedChanged = await _refreshManagedCatalog(widget.profileId);
        if (stale()) {
          return;
        }
        if (managedChanged) {
          for (var i = 0; i < activeSources.length; i++) {
            if (!_isManagedSource(activeSources[i])) {
              continue;
            }
            final managed = managedCatalogBySourceId[activeSources[i].id];
            final known = {
              for (final item in movieLists[i]) item.id,
              for (final item in seriesLists[i]) item.id,
            };
            movieLists[i] = MediaCatalogCache.mergeKeepingMetadata(
              managed?.movies ?? const [],
              movieLists[i],
            );
            seriesLists[i] = MediaCatalogCache.mergeKeepingMetadata(
              managed?.series ?? const [],
              seriesLists[i],
            );
            enrichQueue[i] = known;
            changed.add(i);
          }
        }
      }
      final now = _now();
      for (var i = 0; i < activeSources.length; i++) {
        final activeSource = activeSources[i];
        final entry = cached[activeSource.id];
        if (_isManagedSource(activeSource) ||
            refreshedSourceIds.contains(activeSource.id) ||
            entry == null ||
            entry.age(now) < MediaCatalogCache.freshFor) {
          continue;
        }
        try {
          jellyfinLibraryFetches.remove(activeSource.id);
          final freshMovies = await _loadMoviesFor(activeSource);
          final freshSeries = await _loadSeriesFor(activeSource);
          if (stale()) {
            return;
          }
          movieLists[i] = MediaCatalogCache.mergeKeepingMetadata(
            freshMovies,
            entry.movies,
          );
          seriesLists[i] = MediaCatalogCache.mergeKeepingMetadata(
            freshSeries,
            entry.series,
          );
          enrichQueue[i] = _idsOf(entry);
          changed.add(i);
        } catch (_) {
          // Offline or provider hiccup: keep showing the cached list.
        }
      }
      await _metadataProfileSync;
      if (stale()) return;
      final tmdbApiKey = await HomePreferences().tmdbApiKey(widget.profileId);
      if (tmdbApiKey.trim().isNotEmpty) {
        for (final i in enrichQueue.keys) {
          final sourceItem = activeSources[i];
          if (!(sourceItem.isM3u || _isManagedSource(sourceItem))) {
            continue;
          }
          final known = enrichQueue[i];
          final maxItems = _isManagedSource(sourceItem) ? 1400 : 320;
          final enrichedMovies = await _enrichNewItems(
            movieLists[i],
            known,
            series: false,
            tmdbApiKey: tmdbApiKey,
            maxItems: maxItems,
          );
          final enrichedSeries = await _enrichNewItems(
            seriesLists[i],
            known,
            series: true,
            tmdbApiKey: tmdbApiKey,
            maxItems: maxItems,
          );
          if (stale()) {
            return;
          }
          if (!identical(enrichedMovies, movieLists[i]) ||
              !identical(enrichedSeries, seriesLists[i])) {
            movieLists[i] = enrichedMovies;
            seriesLists[i] = enrichedSeries;
            changed.add(i);
          }
          // Managed sources were never saved in the foreground pass.
          if (_isManagedSource(sourceItem) && known == null) {
            changed.add(i);
          }
        }
      } else {
        for (final i in enrichQueue.keys) {
          if (_isManagedSource(activeSources[i]) && enrichQueue[i] == null) {
            changed.add(i);
          }
        }
      }
      if (stale()) {
        return;
      }
      for (final i in changed) {
        await catalogCache.saveSource(
          widget.profileId,
          activeSources[i],
          movies: movieLists[i],
          series: seriesLists[i],
        );
      }
      if (changed.isEmpty || stale()) {
        return;
      }
      final previousCount = movies.length + series.length;
      setState(() {
        _applyCatalog(activeSources, movieLists, seriesLists);
        final added = movies.length + series.length - previousCount;
        if (MediaCatalogCache.signature(movies, series) != before) {
          status = added > 0
              ? 'Updated: $added new title${added == 1 ? '' : 's'}. ${movies.length} movies and ${series.length} series'
              : 'Loaded ${movies.length} movies and ${series.length} series';
        }
      });
    } finally {
      if (mounted && generation == catalogLoadGeneration) {
        setState(() => checkingForCatalogUpdates = false);
      }
    }
  }

  Future<List<LiveTvMediaItem>> _enrichNewItems(
    List<LiveTvMediaItem> items,
    Set<String>? known, {
    required bool series,
    required String tmdbApiKey,
    required int maxItems,
  }) async {
    // Missing metadata must be backfilled even for existing cached IDs.
    return service.enrichM3uMetadata(
      items: items,
      series: series,
      tmdbApiKey: tmdbApiKey,
      maxItems: maxItems,
    );
  }

  Future<void> _tryAutoResume() async {
    final saved = widget.initialLibraryItem;
    if (saved != null && !resumedInitial) {
      resumedInitial = true;
      if (!sources.any((s) => s.id == saved.sourceId)) {
        throw StateError(
          'The source for "${saved.title}" is unavailable. Reconnect it in TV settings.',
        );
      }
      if (saved.mediaType == 'episode') {
        if (saved.streamUrl?.trim().isNotEmpty != true) {
          throw StateError(
            'This saved episode has no playback address. Open its series and save it again.',
          );
        }
        await _playLibraryItem(saved);
        return;
      }
      final catalog = saved.mediaType == 'series' ? series : movies;
      final resolvedId =
          _m3uLegacyParents['${saved.sourceId}|${saved.mediaId}'] ??
          saved.mediaId;
      final matches = catalog.where(
        (v) =>
            v.id == resolvedId &&
            mediaItemOrigins[v]?.sourceId == saved.sourceId,
      );
      if (matches.isEmpty) {
        throw StateError(
          '"${saved.title}" is no longer available from ${saved.sourceName}.',
        );
      }
      if (saved.mediaType == 'series') {
        await _openSeries(matches.first);
      } else {
        await _openMovie(matches.first);
      }
      return;
    }
    if (!widget.autoResume || resumedInitial) {
      return;
    }
    final targetId = widget.initialMediaId;
    if (targetId == null || targetId.trim().isEmpty) {
      return;
    }
    resumedInitial = true;
    final targetType = widget.initialMediaType?.toLowerCase();
    if (targetType == 'series') {
      final match = [...series, ...adultSeries].where((item) {
        final originId = mediaItemOrigins[item]?.sourceId;
        return (widget.initialSourceId == null ||
                widget.initialSourceId == originId) &&
            (item.id == targetId ||
                _m3uLegacyParents['$originId|$targetId'] == item.id);
      }).toList();
      if (match.isNotEmpty) {
        await _openSeries(match.first);
      } else if (widget.kidsMode) {
        throw StateError('That show is not available right now.');
      }
      return;
    }
    final match = [
      ...movies,
      ...adultMovies,
    ].where((item) => item.id == targetId).toList();
    if (match.isNotEmpty) {
      await _openMovie(match.first);
    } else if (widget.kidsMode) {
      throw StateError('That movie is not available right now.');
    }
  }

  List<String>? _groupsCache;
  List<LiveTvMediaItem>? _groupsFor;

  List<String> get groups {
    final input = _tabItems;
    if (_groupsCache != null && identical(_groupsFor, input)) {
      return _groupsCache!;
    }
    final values =
        input
            .map((item) => item.group?.trim() ?? '')
            .where((item) => item.isNotEmpty)
            .toSet()
            .toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    _groupsFor = input;
    return _groupsCache = ['All', ...values];
  }

  /// Distinct genres available for the current media tab, derived from
  /// whatever TMDB metadata has been enriched so far.
  List<String>? _genresCache;
  List<LiveTvMediaItem>? _genresFor;

  List<String> get availableGenres {
    final input = _tabItems;
    if (_genresCache != null && identical(_genresFor, input)) {
      return _genresCache!;
    }
    final values =
        input
            .expand((item) => item.genres)
            .map((genre) => genre.trim())
            .where((genre) => genre.isNotEmpty)
            .toSet()
            .toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    _genresFor = input;
    return _genresCache = values;
  }

  /// The library's most common genres, most common first, for the visible
  /// category row.
  List<String>? _genreRailCache;
  List<LiveTvMediaItem>? _genreRailFor;

  List<String> get genreRail {
    final input = _tabItems;
    if (_genreRailCache != null && identical(_genreRailFor, input)) {
      return _genreRailCache!;
    }
    final counts = <String, int>{};
    for (final item in input) {
      for (final genre in item.genres) {
        final key = genre.trim();
        if (key.isEmpty) continue;
        counts[key] = (counts[key] ?? 0) + 1;
      }
    }
    final ranked = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    _genreRailFor = input;
    return _genreRailCache = [for (final entry in ranked.take(30)) entry.key];
  }

  /// Seasonal/themed collections that are currently in their active date
  /// window, soonest-ending first, so the most time-sensitive one is
  /// suggested first.
  List<_SeasonalCollection> get activeSeasonalCollections {
    final now = _now();
    final active =
        _seasonalCollections
            .where((collection) => collection.isActiveOn(now))
            .toList()
          ..sort((a, b) => a.daysUntilEnd(now).compareTo(b.daysUntilEnd(now)));
    return active;
  }

  final Map<List<LiveTvMediaItem>, Map<String, int>> _versionCountCache =
      Map.identity();

  /// Title -> number of copies, computed once per list (was O(n) per card).
  Map<String, int> _versionCountsOf(List<LiveTvMediaItem> input) {
    final cached = _versionCountCache[input];
    if (cached != null) {
      return cached;
    }
    if (_versionCountCache.length > 6) {
      _versionCountCache.clear();
    }
    final buckets = <String, int>{};
    for (final item in input) {
      final key = _versionTitleKey(item);
      buckets.update(key, (value) => value + 1, ifAbsent: () => 1);
    }
    return _versionCountCache[input] = buckets;
  }

  Map<String, int> get _versionCounts => _versionCountsOf(_tabItems);

  List<LiveTvMediaItem>? _visibleCache;
  List<Object?>? _visibleKey;

  List<LiveTvMediaItem> get visibleItems {
    final input = _tabItems;
    final key = <Object?>[
      input,
      search.text.trim().toLowerCase(),
      groupFilter,
      selectedGenres,
      activeCollectionId,
      versionAwareOnly,
      sortMode,
      mediaItemOrigins.length,
      myListOnly,
      favorites.length,
    ];
    final previous = _visibleKey;
    if (_visibleCache != null &&
        previous != null &&
        identical(previous[0], key[0]) &&
        identical(previous[3], key[3]) &&
        _listEquals(previous.skip(1), key.skip(1), skip: {2})) {
      return _visibleCache!;
    }
    final result = _computeVisibleItems(input);
    _visibleKey = key;
    return _visibleCache = result;
  }

  static bool _listEquals(
    Iterable<Object?> a,
    Iterable<Object?> b, {
    Set<int> skip = const {},
  }) {
    final left = a.toList();
    final right = b.toList();
    if (left.length != right.length) {
      return false;
    }
    for (var i = 0; i < left.length; i++) {
      if (skip.contains(i)) {
        continue;
      }
      if (left[i] != right[i]) {
        return false;
      }
    }
    return true;
  }

  List<LiveTvMediaItem> _computeVisibleItems(List<LiveTvMediaItem> input) {
    final query = search.text.trim().toLowerCase();
    final currentGroups = groups;
    final effectiveGroupFilter = currentGroups.contains(groupFilter)
        ? groupFilter
        : 'All';
    final versionCounts = versionAwareOnly ? _versionCounts : null;
    final collection = activeCollectionId == null
        ? null
        : _seasonalCollections
              .where((item) => item.id == activeCollectionId)
              .firstOrNull;
    final favoriteKeys = myListOnly
        ? {for (final favorite in favorites) favorite.key}
        : null;
    final filtered = input.where((item) {
      if (favoriteKeys != null) {
        final libraryItem = _libraryItemFromMedia(item);
        if (libraryItem == null || !favoriteKeys.contains(libraryItem.key)) {
          return false;
        }
      }
      if (effectiveGroupFilter != 'All' &&
          (item.group ?? '') != effectiveGroupFilter) {
        return false;
      }
      if (versionCounts != null &&
          (versionCounts[_versionTitleKey(item)] ?? 0) < 2) {
        return false;
      }
      if (selectedGenres.isNotEmpty &&
          !item.genres.any(
            (genre) => selectedGenres.any(
              (selected) => selected.toLowerCase() == genre.toLowerCase(),
            ),
          )) {
        return false;
      }
      if (collection != null && !collection.matches(item)) {
        return false;
      }
      if (query.isEmpty) {
        return true;
      }
      // The same matcher Home search uses, so a search finds the same titles
      // from either place.
      return mediaSearchScore(item.title, query) >= 55 ||
          (item.group ?? '').toLowerCase().contains(query);
    }).toList();
    if (sortMode == _MediaSortMode.title) {
      filtered.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
    } else if (sortMode == _MediaSortMode.source) {
      filtered.sort((a, b) {
        final sourceA = (mediaItemOrigins[a]?.sourceName ?? source?.name ?? '')
            .toLowerCase();
        final sourceB = (mediaItemOrigins[b]?.sourceName ?? source?.name ?? '')
            .toLowerCase();
        final bySource = sourceA.compareTo(sourceB);
        if (bySource != 0) {
          return bySource;
        }
        return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
    } else if (sortMode == _MediaSortMode.inTheaters) {
      final now = _now();
      filtered.sort((a, b) {
        final daysA = a.releaseDate == null
            ? 999999
            : now.difference(a.releaseDate!).inDays.abs();
        final daysB = b.releaseDate == null
            ? 999999
            : now.difference(b.releaseDate!).inDays.abs();
        final byRecency = daysA.compareTo(daysB);
        if (byRecency != 0) {
          return byRecency;
        }
        return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
    } else if (sortMode == _MediaSortMode.recentlyAdded) {
      filtered.sort((a, b) {
        if (a.addedAt != null && b.addedAt != null) {
          return b.addedAt!.compareTo(a.addedAt!);
        }
        if (a.addedAt != null) {
          return -1;
        }
        if (b.addedAt != null) {
          return 1;
        }
        return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
    }
    return filtered;
  }

  String _collectionBaseTitle(String title) {
    var value = title.trim().toLowerCase();
    value = value.replaceAll(RegExp(r'\([^)]*\)'), '');
    value = value.replaceAll(RegExp(r'[\[\{][^\]\}]*[\]\}]'), '');
    final split = value.split(RegExp(r'\s[:\-]\s'));
    if (split.isNotEmpty) {
      value = split.first;
    }
    value = value.replaceAll(RegExp(r'\b(part|chapter|episode)\s+\d+\b'), '');
    value = value.replaceAll(RegExp(r'\b[ivxlcdm]+\b$'), '');
    value = value.replaceAll(RegExp(r'\b\d+\b$'), '');
    value = value.replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ');
    value = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (value.length < 3) {
      return title.toLowerCase().trim();
    }
    return value;
  }

  String _collectionMemberKey(String title) => title
      .toLowerCase()
      .replaceAll(RegExp(r'\([^)]*\)'), '')
      .replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  String _titleCase(String value) => value
      .split(' ')
      .where((part) => part.trim().isNotEmpty)
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
      .join(' ');

  List<_MovieCollectionCluster> get _movieCollections {
    final filteredMovies = visibleItems.where((item) => !item.series).toList();
    final buckets = <String, List<LiveTvMediaItem>>{};
    for (final movie in filteredMovies) {
      final key = _collectionBaseTitle(movie.title);
      buckets.putIfAbsent(key, () => <LiveTvMediaItem>[]).add(movie);
    }
    final clusters = <_MovieCollectionCluster>[];
    for (final entry in buckets.entries) {
      final uniqueMembers = entry.value
          .map((item) => _collectionMemberKey(item.title))
          .toSet();
      if (entry.value.length < 2 || uniqueMembers.length < 2) {
        continue;
      }
      final ordered = [...entry.value]
        ..sort((a, b) {
          final yearCompare = (a.year ?? 0).compareTo(b.year ?? 0);
          if (yearCompare != 0) {
            return yearCompare;
          }
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });
      clusters.add(
        _MovieCollectionCluster(
          id: entry.key,
          title: _titleCase(entry.key),
          items: ordered,
        ),
      );
    }
    clusters.sort(
      (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    );
    return clusters;
  }

  Future<void> _shuffleCollectionItems(
    List<LiveTvMediaItem> collectionItems, {
    required String name,
  }) async {
    final playable = collectionItems
        .map(_libraryItemFromMedia)
        .whereType<LiveTvLibraryItem>()
        .toList();
    if (playable.isEmpty) {
      return;
    }
    await PlaylistPlayback(
      profileId: widget.profileId,
      open: widget.playlistSegmentOpener ?? openPlaylistSegment,
    ).play(
      context,
      playlistId: 'collection-${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      items: [for (final item in playable) vodHubItem(item)],
      shuffle: true,
    );
  }

  Future<void> _shuffleWithinFilters() async {
    final candidates = visibleItems;
    if (candidates.isEmpty) {
      return;
    }
    final playableCandidates = candidates
        .map(_libraryItemFromMedia)
        .whereType<LiveTvLibraryItem>()
        .toList();
    if (playableCandidates.isNotEmpty) {
      final collectionLabel = activeCollectionId == null
          ? null
          : _seasonalCollections
                .where((item) => item.id == activeCollectionId)
                .firstOrNull
                ?.label;
      final scopeLabel =
          collectionLabel ??
          (selectedGenres.length == 1
              ? selectedGenres.first
              : selectedGenres.isNotEmpty
              ? '${selectedGenres.length} genres'
              : groupFilter != 'All'
              ? groupFilter
              : tab == _MediaTab.series
              ? 'Series'
              : tab == _MediaTab.collections
              ? 'Collections'
              : 'Movies');
      final message =
          'Shuffling $scopeLabel · '
          '${playableCandidates.length} eligible titles.';
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message),
            duration: const Duration(seconds: 2),
          ),
        );
      }
      await PlaylistPlayback(
        profileId: widget.profileId,
        open: widget.playlistSegmentOpener ?? openPlaylistSegment,
      ).play(
        context,
        playlistId: 'filtered-${DateTime.now().microsecondsSinceEpoch}',
        name: scopeLabel,
        items: [for (final item in playableCandidates) vodHubItem(item)],
        shuffle: true,
      );
      return;
    }
    final pick = candidates[Random().nextInt(candidates.length)];
    setState(() => focusedMediaId = pick.id);
    if (pick.series) {
      await _openSeries(pick);
    } else {
      await _openMovie(pick);
    }
  }

  void _toggleCollection(String id) {
    setState(() {
      if (activeCollectionId == id) {
        activeCollectionId = null;
      } else {
        activeCollectionId = id;
      }
    });
  }

  void _toggleGenre(String genre) {
    setState(() {
      if (selectedGenres.contains(genre)) {
        selectedGenres = {...selectedGenres}..remove(genre);
      } else {
        selectedGenres = {...selectedGenres, genre};
      }
    });
  }

  Future<void> _showCategoryPicker(List<String> groups) async {
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final mediaQuery = MediaQuery.of(dialogContext);
        final maxHeight = (mediaQuery.size.height * 0.7).clamp(320.0, 560.0);
        return _CategoryPickerDialog(groups: groups, maxHeight: maxHeight);
      },
    );
    if (selected != null && mounted) {
      setState(() => groupFilter = selected);
    }
  }

  String _versionTitleKey(LiveTvMediaItem item) {
    final cleaned = item.title.toLowerCase().trim();
    return cleaned.replaceAll(RegExp(r'\s+'), ' ');
  }

  int _versionCountFor(LiveTvMediaItem item) {
    final input = adultIds.contains(item.id)
        ? adultItems
        : item.series
        ? series
        : movies;
    return _versionCountsOf(input)[_versionTitleKey(item)] ?? 0;
  }

  int get _multiVersionCount =>
      _versionCounts.values.where((value) => value > 1).length;

  int? _yearFromTitle(String title) {
    final match = RegExp(r'(19|20)\d{2}').firstMatch(title);
    if (match == null) {
      return null;
    }
    return int.tryParse(match.group(0)!);
  }

  String _normalizeEditionKey(String title) {
    var value = title.toLowerCase();
    value = value.replaceAll(RegExp(r'\((19|20)\d{2}\)'), ' ');
    value = value.replaceAll(
      RegExp(
        r'\b(4k|2160p|1080p|720p|remux|extended|director.?s cut|hdr|uhd|hevc|x26[45]|dubbed|multi)\b',
      ),
      ' ',
    );
    value = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    return value;
  }

  List<LiveTvMediaItem> _editionsFor(LiveTvMediaItem item) {
    final key = _normalizeEditionKey(item.title);
    final pool = item.series ? series : movies;
    return pool
        .where((entry) => _normalizeEditionKey(entry.title) == key)
        .toList();
  }

  List<LiveTvMediaItem> _relatedLocalTitlesFor(LiveTvMediaItem item) {
    final pool = item.series ? series : movies;
    final group = (item.group ?? '').trim();
    if (group.isEmpty) {
      return const [];
    }
    return pool
        .where(
          (entry) => entry.id != item.id && (entry.group ?? '').trim() == group,
        )
        .take(8)
        .toList();
  }

  String _qualityHint(LiveTvMediaItem item) {
    final source = '${item.title} ${item.group ?? ''}'.toLowerCase();
    if (source.contains('2160') ||
        source.contains('4k') ||
        source.contains('uhd')) {
      return '4K / UHD';
    }
    if (source.contains('1080')) {
      return '1080p';
    }
    if (source.contains('720')) {
      return '720p';
    }
    return 'Adaptive / source-defined';
  }

  String _audioHint(LiveTvMediaItem item) {
    final source = '${item.title} ${item.group ?? ''}'.toLowerCase();
    if (source.contains('dual') || source.contains('multi-audio')) {
      return 'Multiple audio tracks likely';
    }
    if (source.contains('commentary')) {
      return 'Commentary track likely';
    }
    return 'Audio track picker available in player';
  }

  String _subtitleHint(LiveTvMediaItem item) {
    final source = '${item.title} ${item.group ?? ''}'.toLowerCase();
    if (source.contains('sub') ||
        source.contains('cc') ||
        source.contains('sdh')) {
      return 'Subtitles likely included';
    }
    return 'Subtitle picker and search available in player';
  }

  String _favoriteKey(String sourceId, String mediaType, String mediaId) =>
      '$sourceId|$mediaType|$mediaId';

  bool _isFavorite(String sourceId, String mediaType, String mediaId) =>
      favorites.any(
        (item) => item.key == _favoriteKey(sourceId, mediaType, mediaId),
      );

  LiveTvLibraryItem? _libraryItemFromMedia(LiveTvMediaItem item) {
    final origin = mediaItemOrigins[item];
    if (origin == null) {
      return null;
    }
    return LiveTvLibraryItem(
      sourceId: origin.sourceId,
      sourceName: origin.sourceName,
      mediaType: item.series ? 'series' : 'movie',
      mediaId: item.id,
      title: item.title,
      subtitle: item.group,
      posterUrl: item.posterUrl,
      streamUrl: item.streamUrl.trim().isEmpty ? null : item.streamUrl,
      seriesId: item.seriesId,
    );
  }

  LiveTvLibraryItem _libraryItemFromEpisode(
    LiveTvSeriesEpisode episode, {
    required String seriesTitle,
    required String seriesPosterUrl,
    required String sourceId,
    required String sourceName,
  }) {
    return LiveTvLibraryItem(
      sourceId: sourceId,
      sourceName: sourceName,
      mediaType: 'episode',
      mediaId: 'episode:${episode.id}',
      title: seriesTitle,
      subtitle: 'S${episode.season}E${episode.episode} · ${episode.title}',
      posterUrl: episode.posterUrl ?? seriesPosterUrl,
      streamUrl: episode.streamUrl,
    );
  }

  LiveTvMediaItem? _mediaItemForLibraryItem(LiveTvLibraryItem item) {
    for (final candidate in [
      ...movies,
      ...series,
      ...adultMovies,
      ...adultSeries,
    ]) {
      if (candidate.id != item.mediaId) {
        continue;
      }
      final origin = mediaItemOrigins[candidate];
      if (origin?.sourceId == item.sourceId) {
        return candidate;
      }
    }
    return null;
  }

  Future<void> _identifyLibraryItemWithTmdb(
    LiveTvLibraryItem item, {
    LiveTvMediaItem? reference,
  }) async {
    final tmdbApiKey = await HomePreferences().tmdbApiKey(widget.profileId);
    if (tmdbApiKey.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Set a TMDB API key in settings first.'),
          ),
        );
      }
      return;
    }
    final target = reference ?? _mediaItemForLibraryItem(item);
    final mediaType = item.mediaType == 'movie' ? 'movie' : 'series';
    final query = (target?.title ?? item.title).trim();
    final candidate = await _showTmdbIdentifyPicker(
      initialQuery: query,
      series: mediaType != 'movie',
      tmdbApiKey: tmdbApiKey,
    );
    if (candidate == null) {
      return;
    }
    final metadata = await service.loadTmdbMetadataDetailsById(
      mediaId: candidate.mediaId,
      series: mediaType != 'movie',
      tmdbApiKey: tmdbApiKey,
    );
    if (metadata == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('TMDB details could not be loaded.')),
        );
      }
      return;
    }
    final override = LiveTvTmdbOverride(
      sourceId: item.sourceId,
      mediaType: mediaType,
      mediaId: item.mediaId,
      tmdbId: candidate.mediaId,
      series: mediaType != 'movie',
      title: candidate.title,
      posterUrl: metadata.posterUrl ?? candidate.posterUrl,
      backdropUrl: metadata.backdropUrl ?? candidate.backdropUrl,
      overview: metadata.overview ?? candidate.overview,
      year: metadata.year ?? candidate.year,
      genres: metadata.genres,
      releaseDate: candidate.releaseDate,
      updatedAtUtc: DateTime.now().toUtc(),
    );
    await HomePreferences().upsertLiveTvTmdbOverride(
      widget.profileId,
      override,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _tmdbOverridesByKey[override.key] = override;
      _applyTmdbOverridesToCatalog();
    });
    unawaited(_scheduleProfileSync());
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Updated metadata to "${candidate.title}".')),
      );
    }
  }

  Future<LiveTvTmdbSearchCandidate?> _showTmdbIdentifyPicker({
    required String initialQuery,
    required bool series,
    required String tmdbApiKey,
  }) async {
    final queryController = TextEditingController(text: initialQuery);
    try {
      var pending = false;
      var seeded = false;
      var errorText = '';
      var results = const <LiveTvTmdbSearchCandidate>[];
      return await showDialog<LiveTvTmdbSearchCandidate>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) {
            Future<void> searchNow() async {
              final query = queryController.text.trim();
              if (query.isEmpty || pending) {
                return;
              }
              setDialogState(() {
                pending = true;
                errorText = '';
              });
              try {
                final found = await service.searchTmdbTitles(
                  query: query,
                  series: series,
                  tmdbApiKey: tmdbApiKey,
                );
                if (!ctx.mounted) {
                  return;
                }
                setDialogState(() {
                  results = found;
                });
              } catch (error, stackTrace) {
                AppLog.warn(
                  LogCategory.catalog,
                  'TMDB identify search failed',
                  error: error,
                  stackTrace: stackTrace,
                  details: {'query': query, 'series': series},
                );
                if (!ctx.mounted) {
                  return;
                }
                setDialogState(() {
                  errorText = 'Could not search TMDB right now.';
                });
              } finally {
                if (ctx.mounted) {
                  setDialogState(() => pending = false);
                }
              }
            }

            if (!seeded && initialQuery.trim().isNotEmpty) {
              seeded = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (ctx.mounted) {
                  unawaited(searchNow());
                }
              });
            }
            return AlertDialog(
              title: Text(series ? 'Identify series' : 'Identify movie'),
              content: SizedBox(
                width: 680,
                height: 520,
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: queryController,
                            autofocus: true,
                            textInputAction: TextInputAction.search,
                            onSubmitted: (_) => unawaited(searchNow()),
                            decoration: const InputDecoration(
                              labelText: 'Search TMDB',
                              hintText: 'Type a title',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: pending
                              ? null
                              : () => unawaited(searchNow()),
                          icon: const Icon(Icons.search),
                          label: const Text('Search'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (pending) const LinearProgressIndicator(),
                    if (errorText.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        errorText,
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Expanded(
                      child: results.isEmpty
                          ? const Center(
                              child: Text(
                                'No matches yet. Search for the correct title.',
                                textAlign: TextAlign.center,
                              ),
                            )
                          : ListView.separated(
                              itemCount: results.length,
                              separatorBuilder: (_, __) =>
                                  const Divider(height: 1),
                              itemBuilder: (_, index) {
                                final result = results[index];
                                return ListTile(
                                  leading:
                                      result.posterUrl?.trim().isNotEmpty ==
                                          true
                                      ? NetImage(
                                          result.posterUrl!,
                                          width: 40,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) =>
                                              const Icon(Icons.movie),
                                        )
                                      : const Icon(Icons.movie),
                                  title: Text(
                                    result.year == null
                                        ? result.title
                                        : '${result.title} (${result.year})',
                                  ),
                                  subtitle: Text(
                                    result.overview?.trim().isNotEmpty == true
                                        ? result.overview!
                                        : 'No summary available.',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  onTap: () => Navigator.pop(ctx, result),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      queryController.dispose();
    }
  }

  Future<void> _toggleFavorite(LiveTvLibraryItem item) async {
    final active = favorites.any((entry) => entry.key == item.key);
    try {
      if (active) {
        await HomePreferences().removeLiveTvFavorite(
          widget.profileId,
          sourceId: item.sourceId,
          mediaType: item.mediaType,
          mediaId: item.mediaId,
        );
      } else {
        await HomePreferences().upsertLiveTvFavorite(widget.profileId, item);
      }
      favorites = await HomePreferences().liveTvFavorites(widget.profileId);
      if (mounted) {
        setState(() {});
      }
      unawaited(_scheduleProfileSync());
    } catch (_) {}
  }

  Future<void> _createPlaylist() async {
    final nameController = TextEditingController();
    try {
      final created = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Create playlist'),
          content: TextField(
            controller: nameController,
            autofocus: true,
            maxLength: 60,
            decoration: const InputDecoration(
              labelText: 'Playlist name',
              hintText: 'Weekend Favorites',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final value = nameController.text.trim();
                Navigator.pop(ctx, value);
              },
              child: const Text('Create'),
            ),
          ],
        ),
      );
      final name = created?.trim() ?? '';
      if (name.isEmpty) {
        return;
      }
      final playlist = LiveTvUserPlaylist(
        id: 'pl-${DateTime.now().microsecondsSinceEpoch}',
        name: name,
        items: const [],
        updatedAtUtc: DateTime.now().toUtc(),
      );
      await HomePreferences().upsertLiveTvPlaylist(widget.profileId, playlist);
      playlists = await HomePreferences().liveTvPlaylists(widget.profileId);
      if (mounted) {
        setState(() {});
      }
      unawaited(_scheduleProfileSync());
    } finally {
      nameController.dispose();
    }
  }

  Future<void> _addToPlaylist(LiveTvLibraryItem item) async {
    if (!mounted) {
      return;
    }
    final playlistItems = await _playlistItemsForLibraryItem(item);
    if (!mounted || playlistItems.isEmpty) {
      return;
    }
    final promptTitle = item.mediaType == 'series' && playlistItems.length > 1
        ? 'Add "${item.title}" (${playlistItems.length} episodes) to a playlist'
        : null;
    await addToMixedPlaylistItems(
      context,
      profileId: widget.profileId,
      items: playlistItems,
      promptTitle: promptTitle,
    );
  }

  Future<List<HubItem>> _playlistItemsForLibraryItem(
    LiveTvLibraryItem item,
  ) async {
    if (item.mediaType != 'series') {
      return [vodHubItem(item)];
    }
    final foundSource = sources.where((entry) => entry.id == item.sourceId);
    if (foundSource.isEmpty) {
      return [vodHubItem(item)];
    }
    final selectedSource = foundSource.first;
    var candidates = series
        .where(
          (entry) => mediaItemOrigins[entry]?.sourceId == selectedSource.id,
        )
        .toList();
    if (candidates.isEmpty || source?.id != selectedSource.id) {
      if (_isManagedSource(selectedSource)) {
        final managed = managedCatalogBySourceId[selectedSource.id];
        candidates = managed == null
            ? const <LiveTvMediaItem>[]
            : List<LiveTvMediaItem>.from(managed.series);
      } else {
        candidates = _groupSourceSeries(
          selectedSource,
          await _loadSeriesFor(selectedSource),
        );
      }
    }
    LiveTvMediaItem? seriesItem;
    for (final candidate in candidates) {
      if (candidate.id == item.mediaId ||
          candidate.id ==
              _m3uLegacyParents['${selectedSource.id}|${item.mediaId}'] ||
          candidate.seriesId == item.mediaId ||
          candidate.title.toLowerCase() == item.title.toLowerCase()) {
        seriesItem = candidate;
        break;
      }
    }
    if (seriesItem == null) {
      return [vodHubItem(item)];
    }
    final details = _isManagedSourceId(selectedSource.id)
        ? _managedSeriesDetails(
            sourceId: selectedSource.id,
            seriesId: seriesItem.seriesId ?? seriesItem.id,
          )
        : isJellyfinSourceId(selectedSource.id)
        ? await _jellyfinSeriesDetails(seriesItem)
        : selectedSource.isM3u
        ? _m3uSeriesDetails['${selectedSource.id}|${seriesItem.seriesId ?? seriesItem.id}']
        : await service.loadSeriesDetails(
            selectedSource,
            seriesItem.seriesId ?? seriesItem.id,
            seriesItem.title,
          );
    final episodes = details?.episodes ?? const <LiveTvSeriesEpisode>[];
    if (episodes.isEmpty) {
      return [vodHubItem(item)];
    }
    final orderedEpisodes = [...episodes]
      ..sort((a, b) {
        final bySeason = a.season.compareTo(b.season);
        if (bySeason != 0) {
          return bySeason;
        }
        return a.episode.compareTo(b.episode);
      });
    final groupId = 'series:${item.sourceId}:${item.mediaId}';
    final groupTitle = details?.title ?? item.title;
    return [
      for (final episode in orderedEpisodes)
        (() {
          final episodeLibrary = _libraryItemFromEpisode(
            episode,
            seriesTitle: groupTitle,
            seriesPosterUrl:
                details?.posterUrl ??
                item.posterUrl ??
                seriesItem?.posterUrl ??
                '',
            sourceId: item.sourceId,
            sourceName: item.sourceName,
          );
          final base = vodHubItem(episodeLibrary);
          return HubItem(
            type: base.type,
            sourceId: base.sourceId,
            id: base.id,
            title: base.title,
            sourceName: base.sourceName,
            subtitle: base.subtitle,
            artwork: base.artwork,
            payload: {
              ...base.payload,
              'playlistGroup': {
                'type': 'series',
                'id': groupId,
                'title': groupTitle,
              },
            },
          );
        })(),
    ];
  }

  /// Long-press (or hold OK on a remote) on a poster: the actions people
  /// expect without opening the title first.
  Future<void> _showQuickActions(LiveTvMediaItem item) async {
    if (!mounted) return;
    final libraryItem = _libraryItemFromMedia(item);
    final inList =
        libraryItem != null &&
        _isFavorite(
          libraryItem.sourceId,
          libraryItem.mediaType,
          libraryItem.mediaId,
        );
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          key: const ValueKey('media-quick-actions'),
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(item.series ? 'Series' : 'Movie'),
            ),
            ListTile(
              autofocus: true,
              leading: const Icon(Icons.play_arrow_rounded),
              title: Text(item.series ? 'Open series' : 'Play'),
              onTap: () => Navigator.pop(sheetContext, 'play'),
            ),
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const Text('Details'),
              onTap: () => Navigator.pop(sheetContext, 'details'),
            ),
            if (libraryItem != null) ...[
              ListTile(
                leading: Icon(
                  inList ? Icons.bookmark_remove_outlined : Icons.bookmark_add_outlined,
                ),
                title: Text(inList ? 'Remove from My list' : 'Add to My list'),
                onTap: () => Navigator.pop(sheetContext, 'list'),
              ),
              ListTile(
                leading: const Icon(Icons.playlist_add),
                title: const Text('Add to playlist'),
                onTap: () => Navigator.pop(sheetContext, 'playlist'),
              ),
            ],
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'play':
        if (item.series) {
          await _openSeries(item);
        } else {
          await _openMovie(item);
        }
      case 'details':
        await _showMediaDetails(item);
      case 'list':
        if (libraryItem != null) await _toggleFavorite(libraryItem);
      case 'playlist':
        if (libraryItem != null) await _addToPlaylist(libraryItem);
    }
  }

  Future<void> _showLibraryItemActions(LiveTvLibraryItem item) async {
    if (!mounted) {
      return;
    }
    await _showAnchoredItemMenu(
      item: item,
      onIdentify: () => unawaited(
        _identifyLibraryItemWithTmdb(
          item,
          reference: _mediaItemForLibraryItem(item),
        ),
      ),
    );
  }

  Future<void> _showAnchoredItemMenu({
    required LiveTvLibraryItem item,
    Offset? anchor,
    VoidCallback? onGoToMovieDetails,
    VoidCallback? onGoToShow,
    VoidCallback? onGoToSeason,
    VoidCallback? onGoToEpisode,
    VoidCallback? onIdentify,
  }) async {
    if (!mounted) {
      return;
    }
    final watchlisted = _isFavorite(
      item.sourceId,
      item.mediaType,
      item.mediaId,
    );
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) {
      return;
    }
    final probe =
        anchor ?? overlay.localToGlobal(overlay.size.center(Offset.zero));
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        probe.dx,
        probe.dy,
        overlay.size.width - probe.dx,
        overlay.size.height - probe.dy,
      ),
      items: [
        PopupMenuItem<String>(
          value: 'favorite',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(watchlisted ? Icons.favorite : Icons.favorite_border),
            title: Text(
              watchlisted ? 'Remove from My list' : 'Add to My list',
            ),
          ),
        ),
        const PopupMenuItem<String>(
          value: 'playlist',
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.playlist_add),
            title: Text('Add to playlist'),
          ),
        ),
        if (onGoToMovieDetails != null)
          const PopupMenuItem<String>(
            value: 'movie-details',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.info_outline),
              title: Text('Go to movie details'),
            ),
          ),
        if (onGoToShow != null)
          const PopupMenuItem<String>(
            value: 'show',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.tv),
              title: Text('Go to show'),
            ),
          ),
        if (onGoToSeason != null)
          const PopupMenuItem<String>(
            value: 'season',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.view_agenda_outlined),
              title: Text('Go to season'),
            ),
          ),
        if (onGoToEpisode != null)
          const PopupMenuItem<String>(
            value: 'episode',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.movie_outlined),
              title: Text('Go to episode'),
            ),
          ),
        if (onIdentify != null)
          const PopupMenuItem<String>(
            value: 'identify',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.manage_search_outlined),
              title: Text('Identify with TMDB'),
            ),
          ),
      ],
    );
    switch (selected) {
      case 'favorite':
        await _toggleFavorite(item);
        break;
      case 'playlist':
        await _addToPlaylist(item);
        break;
      case 'movie-details':
        onGoToMovieDetails?.call();
        break;
      case 'show':
        onGoToShow?.call();
        break;
      case 'season':
        onGoToSeason?.call();
        break;
      case 'episode':
        onGoToEpisode?.call();
        break;
      case 'identify':
        onIdentify?.call();
        break;
      default:
        break;
    }
  }

  Future<void> _playLibraryItem(LiveTvLibraryItem item) async {
    if (item.mediaType == 'series') {
      await _openSeriesFromLibrary(item);
      return;
    }
    final stream = item.streamUrl?.trim() ?? '';
    if (stream.isEmpty) {
      return;
    }
    unawaited(_reportMediaPlayback(item, active: true));
    try {
      await Navigator.of(context).push<Object?>(
        MaterialPageRoute<Object?>(
          builder: (_) => _MediaPlayerScreen(
            profileKey: 'profile-${widget.profileId}',
            title: item.title,
            subtitle: item.subtitle ?? item.sourceName,
            streamUrl: stream,
            jellyfin: _jellyfinReporter(stream),
            jellyfinFor: _jellyfinReporter,
            streamUrlCandidates: _playbackUrlCandidates(stream),
            posterUrl: item.posterUrl,
            playbackPerformance: playbackPerformance,
            mixedSession: widget.mixedSession,
            mixedSessionEntryId: widget.mixedSessionEntryId,
            onShowDetailsForStream: (_) async =>
                _showDetailsForLibraryItem(item),
            onAddToPlaylist: (_) async => _addToPlaylist(item),
            onToggleFavorite: (_) async => _toggleFavorite(item),
            isFavoriteForStream: (_) =>
                _isFavorite(item.sourceId, item.mediaType, item.mediaId),
          ),
        ),
      );
    } finally {
      unawaited(_reportMediaPlayback(item, active: false));
    }
  }

  Future<void> _showDetailsForLibraryItem(LiveTvLibraryItem item) async {
    if (item.mediaType == 'series') {
      await _openSeriesFromLibrary(item);
      return;
    }
    if (item.mediaType == 'movie') {
      final movieMatch = [
        ...movies,
        ...adultMovies,
      ].where((entry) => entry.id == item.mediaId).firstOrNull;
      if (movieMatch != null) {
        await _showMediaDetails(movieMatch);
        return;
      }
    }
    final description = item.subtitle?.trim().isNotEmpty == true
        ? '${item.title}\n\n${item.subtitle!.trim()}'
        : item.title;
    if (!mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(item.title),
        content: SizedBox(width: 560, child: Text(description)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _reportMediaPlayback(
    LiveTvLibraryItem item, {
    required bool active,
  }) async {
    final connection = DeviceConnection.instance.connectionKey;
    if (connection.isEmpty || !DeviceConnection.instance.isConnected) {
      return;
    }
    try {
      await liveTvControl.reportPlayback(
        expectedConnection: connection,
        profileId: widget.profileId,
        sourceId: item.sourceId,
        sourceName: item.sourceName,
        mediaType: item.mediaType,
        mediaId: item.mediaId,
        title: item.subtitle == null
            ? item.title
            : '${item.title} ${item.subtitle}',
        active: active,
      );
    } catch (_) {}
  }

  Future<void> _openSeriesFromLibrary(LiveTvLibraryItem item) async {
    final foundSource = sources.where((entry) => entry.id == item.sourceId);
    if (foundSource.isEmpty) {
      return;
    }
    final selectedSource = foundSource.first;
    final switchedSource = source?.id != selectedSource.id;
    if (switchedSource) {
      setState(() => source = selectedSource);
    }
    var candidates = series
        .where(
          (entry) => mediaItemOrigins[entry]?.sourceId == selectedSource.id,
        )
        .toList();
    if (switchedSource || series.isEmpty) {
      if (_isManagedSource(selectedSource)) {
        final managed = managedCatalogBySourceId[selectedSource.id];
        candidates = managed == null
            ? const <LiveTvMediaItem>[]
            : List<LiveTvMediaItem>.from(managed.series);
      } else {
        candidates = _groupSourceSeries(
          selectedSource,
          await _loadSeriesFor(selectedSource),
        );
      }
    }
    final match = candidates
        .where(
          (entry) =>
              entry.id == item.mediaId ||
              entry.id ==
                  _m3uLegacyParents['${selectedSource.id}|${item.mediaId}'],
        )
        .toList();
    if (match.isNotEmpty) {
      await _openSeries(match.first);
      return;
    }
    final byTitle = candidates
        .where((entry) => entry.title.toLowerCase() == item.title.toLowerCase())
        .toList();
    if (byTitle.isNotEmpty) {
      await _openSeries(byTitle.first);
    }
  }

  Future<void> _managePlaylists() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<Object?>(
        builder: (_) => PlaylistsScreen(profileId: widget.profileId),
      ),
    );
  }

  Future<void> _openSleepTimer() async {
    await showSleepModeSheet(context, profileId: widget.profileId);
  }

  bool _tvTitleDialogOpen = false;

  Future<void> _showTvTitleDetails(LiveTvMediaItem item) async {
    if (_tvTitleDialogOpen || !mounted) {
      return;
    }
    if (_libraryItemFromMedia(item) == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This title changed during refresh. Select it again.'),
        ),
      );
      return;
    }
    _tvTitleDialogOpen = true;
    String? action;
    try {
      action = await showDialog<String>(
        context: context,
        builder: (_) => TvMediaTitleDialog(
          title: item.title,
          description: item.description,
          isSeries: item.series,
        ),
      );
    } finally {
      _tvTitleDialogOpen = false;
    }
    if (!mounted) {
      return;
    }
    if (action == 'play') {
      if (item.series) {
        await _openSeries(item);
      } else {
        await _openMovie(item);
      }
    } else if (action == 'metadata') {
      await _showMediaDetails(item, fullMetadata: true);
    }
  }

  Future<void> _showMediaDetails(
    LiveTvMediaItem item, {
    bool fullMetadata = false,
  }) async {
    if (AndroidTvPlatform.instance.isTv && !fullMetadata) {
      await _showTvTitleDetails(item);
      return;
    }
    final libraryItem = _libraryItemFromMedia(item);
    if (libraryItem == null) {
      return;
    }
    final tmdbApiKey = await HomePreferences().tmdbApiKey(widget.profileId);
    final tmdbOverride = _tmdbOverrideForItem(item);
    final metadata = tmdbApiKey.trim().isEmpty
        ? null
        : tmdbOverride != null
        ? await service.loadTmdbMetadataDetailsById(
            mediaId: tmdbOverride.tmdbId,
            series: tmdbOverride.series,
            tmdbApiKey: tmdbApiKey,
          )
        : await service.loadTmdbMetadataDetails(
            title: item.title,
            series: item.series,
            tmdbApiKey: tmdbApiKey,
          );
    if (!mounted) {
      return;
    }
    final poster = metadata?.posterUrl ?? item.posterUrl;
    final backdrop = metadata?.backdropUrl ?? item.backdropUrl;
    final description = metadata?.overview?.trim().isNotEmpty == true
        ? metadata!.overview!
        : (item.description?.trim().isNotEmpty == true
              ? item.description!
              : 'No synopsis available for this item.');
    final trailerUrl = metadata?.trailerUrl;
    final cast = metadata?.cast ?? const <String>[];
    final castCredits = metadata?.castCredits ?? const <LiveTvPersonCredit>[];
    final crew = metadata?.crew ?? const <String>[];
    final crewCredits = metadata?.crewCredits ?? const <LiveTvPersonCredit>[];
    final genres = metadata?.genres ?? const <String>[];
    final advisories = metadata?.advisories ?? const <String>[];
    final relatedTmdb = metadata?.relatedTitles ?? const <String>[];
    final relatedItems = metadata?.relatedItems ?? const <LiveTvRelatedTitle>[];
    final extras = metadata?.extras ?? const <LiveTvMediaExtraLink>[];
    final year = metadata?.year ?? item.year ?? _yearFromTitle(item.title);
    final runtime = metadata?.runtimeMinutes;
    final watchedState = await playbackMemory.loadProgress(item.streamUrl);
    final jellyfinItemId = jellyfinItemIdFromUrl(item.streamUrl);
    final remoteState = jellyfinItemId == null
        ? null
        : jellyfinUserData[jellyfinItemId];
    // Jellyfin's state includes other devices, so it wins when present.
    final watched = remoteState?.played ?? watchedState['complete'] == true;
    final resumeMs = (remoteState?.positionMs ?? 0) > 0
        ? remoteState!.positionMs
        : int.tryParse(watchedState['positionMs']?.toString() ?? '') ?? 0;
    final editions = _editionsFor(item);
    final quality = _qualityHint(item);
    final audioHint = _audioHint(item);
    final subtitleHint = _subtitleHint(item);
    final watchlisted = _isFavorite(
      libraryItem.sourceId,
      libraryItem.mediaType,
      libraryItem.mediaId,
    );
    final tokens = context.millitopTheme;
    final origin = mediaItemOrigins[item];
    final inCollections = _seasonalCollections
        .where((collection) => collection.matches(item))
        .toList();
    List<String> creditsFor(bool Function(String role) wanted) => [
      for (final credit in crewCredits)
        if (wanted((credit.role ?? '').toLowerCase())) credit.name,
    ].toSet().toList();
    final directors = creditsFor((role) => role.contains('director'));
    final writers = creditsFor(
      (role) =>
          role.contains('writer') ||
          role.contains('screenplay') ||
          role.contains('novel') ||
          role.contains('story'),
    );
    final allGenres = <String>{
      for (final genre in genres.isNotEmpty ? genres : item.genres)
        if (genre.trim().isNotEmpty) genre.trim(),
    }.toList();
    final moreLikeThis = _moreLikeThis(item, allGenres);
    final contentRating = metadata?.contentRating?.trim();
    // Like Jellyfin: when the title would end if started (or resumed) now.
    String? endsAt;
    if (!item.series && runtime != null && runtime > 0) {
      final left = runtime - resumeMs ~/ 60000;
      if (left > 0) {
        endsAt =
            'Ends at ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(DateTime.now().add(Duration(minutes: left))))}';
      }
    }
    final metaLine = [
      ?year?.toString(),
      if (runtime != null) _runtimeLabel(runtime),
      if (item.series) 'Series',
      ?endsAt,
      if (watched) 'Watched',
    ].join('   ');
    final relatedElsewhere = [
      for (final entry in relatedItems)
        if (!moreLikeThis.any(
          (local) => local.title.toLowerCase() == entry.title.toLowerCase(),
        ))
          entry.year == null ? entry.title : '${entry.title} (${entry.year})',
      for (final title in relatedTmdb)
        if (!moreLikeThis.any(
          (local) => local.title.toLowerCase() == title.toLowerCase(),
        ))
          title,
    ].toSet().toList();
    final added = item.addedAt;
    final sourceLine = [
      ?origin?.sourceName,
      if (added != null)
        'Added ${added.year}-${_two(added.month)}-${_two(added.day)}',
    ].join(' · ');
    const muted = Color(0xB3FFFFFF);

    void close(BuildContext ctx, Future<void> Function() then) {
      Navigator.pop(ctx);
      unawaited(then());
    }

    Widget fallbackArt(double width, double height) => Container(
      width: width,
      height: height,
      color: tokens.panelColor,
      alignment: Alignment.center,
      child: const Icon(Icons.movie, size: 44),
    );

    Widget roundAction({
      Key? key,
      required String tooltip,
      required IconData icon,
      required VoidCallback onPressed,
      bool active = false,
    }) => Tooltip(
      message: tooltip,
      child: Material(
        key: key,
        color: Colors.white.withAlpha(active ? 64 : 30),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: 50,
            height: 50,
            child: Icon(
              icon,
              color: active ? tokens.accentColor : Colors.white,
              size: 26,
            ),
          ),
        ),
      ),
    );

    Widget plainRow(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: Text(
              label,
              style: const TextStyle(color: muted, fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    Widget heading(String title, {Key? key}) => Padding(
      key: key,
      padding: const EdgeInsets.only(top: 32, bottom: 12),
      child: Text(
        title,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
      ),
    );

    Widget actions(BuildContext ctx) {
      final primaryLabel = item.series
          ? 'Browse episodes'
          : resumeMs > 15000
          ? 'Resume'
          : 'Play';
      return Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FilledButton.icon(
            key: const ValueKey('media-detail-play'),
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 16),
              shape: const StadiumBorder(),
              textStyle: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            onPressed: () => close(
              ctx,
              () => item.series ? _openSeries(item) : _openMovie(item),
            ),
            icon: Icon(
              item.series ? Icons.list_alt_outlined : Icons.play_arrow,
            ),
            label: Text(primaryLabel),
          ),
          if (!item.series && resumeMs > 15000)
            roundAction(
              tooltip: 'Play from the beginning',
              icon: Icons.replay,
              onPressed: () => close(ctx, () async {
                if (jellyfinItemId != null) {
                  jellyfinUserData[jellyfinItemId] = const JellyfinUserData();
                }
                await playbackMemory.saveProgress(
                  item.streamUrl,
                  positionMs: 0,
                  durationMs: 0,
                  complete: false,
                );
                await _openMovie(item);
              }),
            ),
          if (trailerUrl != null && trailerUrl.isNotEmpty)
            roundAction(
              tooltip: 'Trailer',
              icon: Icons.theaters_outlined,
              onPressed: () => FirefoxBrowser.open(
                context,
                profileId: widget.profileId,
                url: trailerUrl,
              ),
            ),
          if (!item.series)
            roundAction(
              key: const ValueKey('media-mark-watched'),
              tooltip: watched ? 'Mark unwatched' : 'Mark watched',
              icon: Icons.check,
              active: watched,
              onPressed: () =>
                  close(ctx, () => _setWatched(item, played: !watched)),
            ),
          roundAction(
            tooltip: watchlisted ? 'Remove from my list' : 'Add to my list',
            icon: watchlisted ? Icons.favorite : Icons.favorite_border,
            active: watchlisted,
            onPressed: () => close(ctx, () => _toggleFavorite(libraryItem)),
          ),
          PopupMenuButton<String>(
            key: const ValueKey('media-detail-more'),
            tooltip: 'More actions',
            onSelected: (value) {
              if (value == 'playlist') {
                close(ctx, () => _addToPlaylist(libraryItem));
              } else if (value == 'identify') {
                close(
                  ctx,
                  () => _identifyLibraryItemWithTmdb(
                    libraryItem,
                    reference: item,
                  ),
                );
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'playlist', child: Text('Add to playlist')),
              PopupMenuItem(
                value: 'identify',
                child: Text('Identify (fix metadata)'),
              ),
            ],
            child: Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: Colors.white.withAlpha(30),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.more_horiz, color: Colors.white),
            ),
          ),
        ],
      );
    }

    var synopsisExpanded = false;
    Widget overview() => StatefulBuilder(
      builder: (ctx, setExpanded) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            description,
            maxLines: synopsisExpanded ? null : 5,
            overflow: synopsisExpanded
                ? TextOverflow.visible
                : TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xE6FFFFFF),
              height: 1.55,
              fontSize: 16,
            ),
          ),
          if (description.length > 320)
            TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () =>
                  setExpanded(() => synopsisExpanded = !synopsisExpanded),
              child: Text(synopsisExpanded ? 'Less' : 'More'),
            ),
        ],
      ),
    );

    // The same title from the other sources, right under Play.
    Widget playFrom(BuildContext ctx) => Padding(
      key: const ValueKey('media-detail-play-from'),
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Play from',
            style: TextStyle(color: muted, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: editions.map((entry) {
              final entryOrigin = mediaItemOrigins[entry];
              final badge = entryOrigin == null
                  ? null
                  : _sourceBadge(entryOrigin.sourceId);
              return ActionChip(
                key: ValueKey('media-play-from-${entry.id}'),
                avatar: CircleAvatar(
                  backgroundColor: badge?.color ?? _LiveTvMediaPaint.accent,
                  radius: 8,
                ),
                label: Text(
                  [
                    entry.title,
                    ?entryOrigin?.sourceName,
                    if (identical(entry, item)) 'this copy',
                  ].join(' \u00b7 '),
                ),
                onPressed: () => close(ctx, () => _openMovie(entry)),
              );
            }).toList(),
          ),
        ],
      ),
    );

    // Title, actions and the plain facts below them, like Jellyfin.
    Widget details(BuildContext ctx) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          item.title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 40,
            fontWeight: FontWeight.w800,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              metaLine,
              key: const ValueKey('media-detail-meta'),
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 15,
              ),
            ),
            if (contentRating != null && contentRating.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  border: Border.all(color: muted),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  contentRating,
                  style: const TextStyle(color: muted, fontSize: 13),
                ),
              ),
          ],
        ),
        const SizedBox(height: 22),
        actions(ctx),
        if (editions.length > 1) playFrom(ctx),
        const SizedBox(height: 24),
        Column(
          key: const ValueKey('media-detail-metadata'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            plainRow('Video', quality),
            plainRow('Audio', audioHint),
            plainRow('Subtitles', subtitleHint),
            const SizedBox(height: 18),
            overview(),
            if (inCollections.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                key: const ValueKey('media-detail-collections'),
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'In collections',
                    style: TextStyle(color: muted, fontWeight: FontWeight.w600),
                  ),
                  for (final collection in inCollections)
                    ActionChip(
                      avatar: Icon(collection.icon, size: 16),
                      label: Text(
                        SeasonalThemes.lookFor(
                          collection.id,
                          label: collection.label,
                        ).title,
                      ),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _openSeasonal(collection);
                      },
                    ),
                ],
              ),
            ],
            const SizedBox(height: 18),
            if (allGenres.isNotEmpty) plainRow('Genres', allGenres.join(', ')),
            if (directors.isNotEmpty)
              plainRow(
                directors.length > 1 ? 'Directors' : 'Director',
                directors.take(3).join(', '),
              )
            else if (crew.isNotEmpty)
              plainRow('Crew', crew.take(3).join(', ')),
            if (writers.isNotEmpty)
              plainRow('Writers', writers.take(4).join(', ')),
            if (castCredits.isEmpty && cast.isNotEmpty)
              plainRow('Cast', cast.take(5).join(', ')),
            if (contentRating != null &&
                contentRating.isNotEmpty &&
                advisories.isNotEmpty)
              plainRow('Advisory', advisories.take(3).join(', ')),
            if (sourceLine.isNotEmpty) plainRow('Source', sourceLine),
          ],
        ),
      ],
    );

    Widget posterCard(
      BuildContext ctx,
      LiveTvMediaItem entry, {
      double width = 140,
    }) {
      final art = entry.posterUrl ?? entry.backdropUrl;
      final height = width * 1.5;
      return SizedBox(
        width: width,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => close(ctx, () => _showMediaDetails(entry)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: art == null || art.trim().isEmpty
                    ? fallbackArt(width, height)
                    : NetImage(
                        art,
                        width: width,
                        height: height,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) =>
                            fallbackArt(width, height),
                      ),
              ),
              const SizedBox(height: 6),
              Text(
                entry.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (entry.year != null)
                Text(
                  '${entry.year}',
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
            ],
          ),
        ),
      );
    }

    Widget personCard(LiveTvPersonCredit entry) {
      final photo = entry.photoUrl?.trim();
      return SizedBox(
        width: 120,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: photo == null || photo.isEmpty
                  ? Container(
                      width: 120,
                      height: 160,
                      color: tokens.panelColor,
                      alignment: Alignment.center,
                      child: const Icon(Icons.person, size: 48, color: muted),
                    )
                  : NetImage(
                      photo,
                      width: 120,
                      height: 160,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        width: 120,
                        height: 160,
                        color: tokens.panelColor,
                        alignment: Alignment.center,
                        child: const Icon(Icons.person, size: 48),
                      ),
                    ),
            ),
            const SizedBox(height: 6),
            Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (entry.role?.trim().isNotEmpty == true)
              Text(
                entry.role!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: muted, fontSize: 12),
              ),
          ],
        ),
      );
    }

    Widget row(double height, List<Widget> children) => SizedBox(
      height: height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: children.length,
        separatorBuilder: (_, __) => const SizedBox(width: 16),
        itemBuilder: (_, index) => children[index],
      ),
    );

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (ctx) {
          final background = Theme.of(ctx).scaffoldBackgroundColor;
          return Scaffold(
            backgroundColor: background,
            body: LayoutBuilder(
              builder: (ctx, box) {
                final narrow = box.maxWidth < 820;
                final pad = narrow ? 18.0 : 48.0;
                return Stack(
                  children: [
                    if (backdrop != null && backdrop.trim().isNotEmpty)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: box.maxHeight * (narrow ? 0.5 : 0.85),
                        child: NetImage(
                          backdrop,
                          fit: BoxFit.cover,
                          alignment: Alignment.topCenter,
                          errorBuilder: (_, __, ___) => const SizedBox(),
                        ),
                      ),
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: const [0, 0.3, 0.62],
                            colors: [
                              background.withAlpha(90),
                              background.withAlpha(170),
                              background,
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (!narrow)
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                background.withAlpha(220),
                                background.withAlpha(0),
                              ],
                              stops: const [0, 0.7],
                            ),
                          ),
                        ),
                      ),
                    SafeArea(
                      child: ListView(
                        padding: EdgeInsets.fromLTRB(pad, 8, pad, 40),
                        children: [
                          Align(
                            alignment: Alignment.centerLeft,
                            child: IconButton(
                              tooltip: 'Back',
                              color: Colors.white,
                              icon: const Icon(Icons.arrow_back),
                              onPressed: () => Navigator.pop(ctx),
                            ),
                          ),
                          SizedBox(height: narrow ? 120 : box.maxHeight * 0.22),
                          Container(
                            key: const ValueKey('media-detail-hero'),
                            child: narrow
                                ? details(ctx)
                                : Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child:
                                            poster == null ||
                                                poster.trim().isEmpty
                                            ? fallbackArt(240, 360)
                                            : NetImage(
                                                poster,
                                                width: 240,
                                                height: 360,
                                                fit: BoxFit.cover,
                                                errorBuilder: (_, __, ___) =>
                                                    fallbackArt(240, 360),
                                              ),
                                      ),
                                      const SizedBox(width: 36),
                                      Expanded(
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 900,
                                          ),
                                          child: details(ctx),
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                          if (castCredits.isNotEmpty) ...[
                            heading('Cast & Crew'),
                            row(214, [
                              for (final entry in castCredits.take(30))
                                personCard(entry),
                            ]),
                          ],
                          if (moreLikeThis.isNotEmpty)
                            Column(
                              key: const ValueKey(
                                'media-detail-more-like-this',
                              ),
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                heading('More Like This'),
                                row(262, [
                                  for (final entry in moreLikeThis)
                                    posterCard(ctx, entry),
                                ]),
                              ],
                            ),
                          if (extras.isNotEmpty) ...[
                            heading('Extras'),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final entry in extras)
                                  ActionChip(
                                    label: Text(entry.label),
                                    onPressed: () => FirefoxBrowser.open(
                                      context,
                                      profileId: widget.profileId,
                                      url: entry.url,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                          if (relatedElsewhere.isNotEmpty) ...[
                            heading('Related titles not in your library'),
                            Text(
                              relatedElsewhere.take(12).join('   ·   '),
                              style: const TextStyle(color: muted, height: 1.6),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }

  static String _two(int value) => value.toString().padLeft(2, '0');

  static String _runtimeLabel(int minutes) {
    if (minutes < 60) {
      return '${minutes}m';
    }
    final rest = minutes % 60;
    return rest == 0 ? '${minutes ~/ 60}h' : '${minutes ~/ 60}h ${rest}m';
  }

  /// Titles from the user's own catalog that share this title's library
  /// group or genres, most shared genres first, unwatched first.
  List<LiveTvMediaItem> _moreLikeThis(
    LiveTvMediaItem item,
    List<String> genres,
  ) {
    final seen = <String>{item.id};
    final result = <LiveTvMediaItem>[
      for (final entry in _relatedLocalTitlesFor(item))
        if (seen.add(entry.id)) entry,
    ];
    final wanted = {for (final genre in genres) genre.toLowerCase()};
    if (wanted.isNotEmpty) {
      int shared(LiveTvMediaItem entry) =>
          entry.genres.where((g) => wanted.contains(g.toLowerCase())).length;
      final pool = item.series ? series : movies;
      final matches =
          pool
              .where((entry) => !seen.contains(entry.id) && shared(entry) > 0)
              .toList()
            ..sort((a, b) => shared(b).compareTo(shared(a)));
      for (final entry in _unwatchedFirst(matches)) {
        if (result.length >= 18) {
          break;
        }
        if (seen.add(entry.id)) {
          result.add(entry);
        }
      }
    }
    return result.take(18).toList();
  }

  Future<void> _showEpisodeDetails(
    LiveTvSeriesEpisode episode, {
    required String seriesTitle,
    required String seriesPoster,
    required String sourceId,
    required String sourceName,
    String? seriesDescription,
    Future<void> Function()? onGoToSeries,
  }) async {
    final item = _libraryItemFromEpisode(
      episode,
      seriesTitle: seriesTitle,
      seriesPosterUrl: seriesPoster,
      sourceId: sourceId,
      sourceName: sourceName,
    );
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final episodeSynopsis = episode.description?.trim().isNotEmpty == true
            ? episode.description!.trim()
            : 'No episode synopsis available from source.';
        final showSynopsis = seriesDescription?.trim().isNotEmpty == true
            ? seriesDescription!.trim()
            : 'No series synopsis available.';
        return Dialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980, maxHeight: 760),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: seriesPoster.trim().isEmpty
                            ? Container(
                                width: 140,
                                height: 200,
                                color: context.millitopTheme.panelColor,
                                alignment: Alignment.center,
                                child: const Icon(Icons.tv, size: 44),
                              )
                            : NetImage(
                                seriesPoster,
                                width: 140,
                                height: 200,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Container(
                                  width: 140,
                                  height: 200,
                                  color: context.millitopTheme.panelColor,
                                  alignment: Alignment.center,
                                  child: const Icon(Icons.tv, size: 44),
                                ),
                              ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              seriesTitle,
                              style: const TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'S${episode.season}E${episode.episode} · ${episode.title}',
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                Chip(label: Text('Source: $sourceName')),
                                Chip(label: Text('Season ${episode.season}')),
                                Chip(label: Text('Episode ${episode.episode}')),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: ListView(
                      children: [
                        Text(
                          episodeSynopsis,
                          style: TextStyle(
                            color: _LiveTvMediaPaint.onSurface70,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: context.millitopTheme.panelColor.withAlpha(
                              120,
                            ),
                            borderRadius: BorderRadius.circular(
                              context.millitopTheme.cardRadius,
                            ),
                            border: Border.all(
                              color: context.millitopTheme.panelBorder,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'About this series',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 16,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                showSynopsis,
                                style: TextStyle(
                                  color: _LiveTvMediaPaint.onSurface70,
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          unawaited(_playLibraryItem(item));
                        },
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Play Episode'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          unawaited(_toggleFavorite(item));
                        },
                        icon: Icon(
                          _isFavorite(
                                item.sourceId,
                                item.mediaType,
                                item.mediaId,
                              )
                              ? Icons.favorite
                              : Icons.favorite_border,
                        ),
                        label: const Text('Favorite'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          unawaited(_addToPlaylist(item));
                        },
                        icon: const Icon(Icons.playlist_add),
                        label: const Text('Add to Playlist'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          if (onGoToSeries != null) {
                            unawaited(onGoToSeries());
                          }
                        },
                        icon: const Icon(Icons.tv),
                        label: const Text('Go to series'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Marks a movie watched/unwatched locally and, for Jellyfin titles, on
  /// the server so other Jellyfin apps agree.
  Future<void> _setWatched(LiveTvMediaItem item, {required bool played}) async {
    await playbackMemory.saveProgress(
      item.streamUrl,
      positionMs: 0,
      durationMs: 0,
      complete: played,
    );
    final itemId = jellyfinItemIdFromUrl(item.streamUrl);
    final account = jellyfinAccount;
    final api = jellyfinApi;
    if (itemId == null || account == null || api == null) {
      return;
    }
    jellyfinUserData[itemId] = JellyfinUserData(played: played);
    try {
      await api.setPlayed(account.userId, itemId, played);
      unawaited(_loadJellyfinHome());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Jellyfin did not save that: $e')),
        );
      }
    }
  }

  Future<void> _openMovie(
    LiveTvMediaItem item, {
    List<LiveTvMediaItem>? queue,
    int queueIndex = 0,
  }) async {
    await _saveHistory(item, subtitle: item.group);
    final libraryItem = _libraryItemFromMedia(item);
    if (libraryItem != null) {
      unawaited(_reportMediaPlayback(libraryItem, active: true));
    }
    if (!mounted) {
      return;
    }
    try {
      final movieQueue = queue == null
          ? const <_MovieQueueEntry>[]
          : queue
                .where((entry) => !entry.series)
                .map(
                  (entry) => _MovieQueueEntry(
                    id: '${mediaItemOrigins[entry]?.sourceId ?? 'source'}:${entry.id}',
                    title: entry.title,
                    subtitle: entry.group,
                    streamUrl: entry.streamUrl,
                    streamUrlCandidates: _playbackUrlCandidates(
                      entry.streamUrl,
                    ),
                    posterUrl: entry.posterUrl,
                    description: entry.description,
                    year: entry.year,
                    genres: entry.genres,
                    releaseDate: entry.releaseDate,
                    addedAt: entry.addedAt,
                  ),
                )
                .toList();
      final normalizedQueueIndex = movieQueue.isEmpty
          ? 0
          : queueIndex.clamp(0, movieQueue.length - 1).toInt();
      final streamLibraryItems = <String, LiveTvLibraryItem>{};
      if (libraryItem?.streamUrl?.trim().isNotEmpty == true) {
        streamLibraryItems[libraryItem!.streamUrl!.trim()] = libraryItem;
      }
      if (queue != null) {
        for (final entry in queue) {
          final candidate = _libraryItemFromMedia(entry);
          final stream = candidate?.streamUrl?.trim() ?? '';
          if (candidate != null && stream.isNotEmpty) {
            streamLibraryItems[stream] = candidate;
          }
        }
      }
      final result = await Navigator.of(context).push<Object?>(
        MaterialPageRoute<Object?>(
          builder: (_) => _MediaPlayerScreen(
            profileKey: 'profile-${widget.profileId}',
            title: item.title,
            subtitle: item.group,
            streamUrl: item.streamUrl,
            jellyfin: _jellyfinReporter(item.streamUrl),
            jellyfinFor: _jellyfinReporter,
            streamUrlCandidates: _playbackUrlCandidates(item.streamUrl),
            posterUrl: item.posterUrl,
            description: item.description,
            playbackPerformance: playbackPerformance,
            movieQueue: movieQueue,
            movieQueueIndex: normalizedQueueIndex,
            mixedSession: widget.mixedSession,
            mixedSessionEntryId: widget.mixedSessionEntryId,
            onShowDetailsForStream: (streamUrl) async {
              final item = streamLibraryItems[streamUrl.trim()];
              if (item != null) {
                await _showDetailsForLibraryItem(item);
              }
            },
            onAddToPlaylist: (streamUrl) async {
              final item = streamLibraryItems[streamUrl.trim()];
              if (item != null) {
                await _addToPlaylist(item);
              }
            },
            onToggleFavorite: (streamUrl) async {
              final item = streamLibraryItems[streamUrl.trim()];
              if (item != null) {
                await _toggleFavorite(item);
              }
            },
            isFavoriteForStream: (streamUrl) {
              final item = streamLibraryItems[streamUrl.trim()];
              if (item == null) {
                return false;
              }
              return _isFavorite(item.sourceId, item.mediaType, item.mediaId);
            },
          ),
        ),
      );
      if (widget.mixedSession != null &&
          result is PlaylistPlaybackExit &&
          mounted) {
        Navigator.of(context).pop<Object?>(result);
      }
    } finally {
      if (libraryItem != null) {
        unawaited(_reportMediaPlayback(libraryItem, active: false));
      }
      if (jellyfinItemIdFromUrl(item.streamUrl) != null) {
        unawaited(_loadJellyfinHome());
      }
    }
  }

  /// Where [item] came from. Items are matched by identity, and the catalog
  /// is rebuilt (metadata, refresh) while a title page is open, so a card can
  /// hold an earlier copy of the same title; match those by id.
  _MediaItemSourceOrigin? _originFor(LiveTvMediaItem item) {
    final exact = mediaItemOrigins[item];
    if (exact != null) {
      return exact;
    }
    for (final entry in mediaItemOrigins.entries) {
      if (entry.key.id == item.id) {
        return entry.value;
      }
    }
    return null;
  }

  Future<void> _openSeries(LiveTvMediaItem item) async {
    final origin = _originFor(item);
    if (origin == null) {
      return;
    }
    final selected = origin.source;
    if (selected != null && source?.id != selected.id && mounted) {
      setState(() => source = selected);
    }
    if (widget.mixedSession != null) {
      await _saveHistory(item, subtitle: item.group ?? 'Series');
      if (!mounted) {
        return;
      }
      final result = await Navigator.of(context).push<Object?>(
        MaterialPageRoute<Object?>(
          builder: (_) => _MediaPlayerScreen(
            profileKey: 'profile-${widget.profileId}',
            title: item.title,
            subtitle: item.group ?? 'Series',
            streamUrl: item.streamUrl,
            jellyfin: _jellyfinReporter(item.streamUrl),
            jellyfinFor: _jellyfinReporter,
            streamUrlCandidates: _playbackUrlCandidates(item.streamUrl),
            posterUrl: item.posterUrl,
            description: item.description,
            playbackPerformance: playbackPerformance,
            mixedSession: widget.mixedSession,
            mixedSessionEntryId: widget.mixedSessionEntryId,
            onShowDetailsForStream: (_) async {
              await _showMediaDetails(item);
            },
            onAddToPlaylist: (_) async {
              final libraryItem = _libraryItemFromMedia(item);
              if (libraryItem != null) {
                await _addToPlaylist(libraryItem);
              }
            },
            onToggleFavorite: (_) async {
              final libraryItem = _libraryItemFromMedia(item);
              if (libraryItem != null) {
                await _toggleFavorite(libraryItem);
              }
            },
            isFavoriteForStream: (_) {
              final libraryItem = _libraryItemFromMedia(item);
              if (libraryItem == null) {
                return false;
              }
              return _isFavorite(
                libraryItem.sourceId,
                libraryItem.mediaType,
                libraryItem.mediaId,
              );
            },
          ),
        ),
      );
      if (result is PlaylistPlaybackExit && mounted) {
        Navigator.of(context).pop<Object?>(result);
      }
      return;
    }
    if (item.seriesId == null || item.seriesId!.trim().isEmpty) {
      await _saveHistory(item, subtitle: item.group);
      final libraryItem = _libraryItemFromMedia(item);
      if (libraryItem != null) {
        unawaited(_reportMediaPlayback(libraryItem, active: true));
      }
      if (!mounted) {
        return;
      }
      try {
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => _MediaPlayerScreen(
              profileKey: 'profile-${widget.profileId}',
              title: item.title,
              subtitle: item.group ?? 'Series',
              streamUrl: item.streamUrl,
              jellyfin: _jellyfinReporter(item.streamUrl),
              jellyfinFor: _jellyfinReporter,
              streamUrlCandidates: _playbackUrlCandidates(item.streamUrl),
              posterUrl: item.posterUrl,
              description: item.description,
              playbackPerformance: playbackPerformance,
              seriesEpisodePlayback: true,
              seriesEpisodes: [
                _SeriesEpisodeEntry(
                  id: item.id,
                  title: item.title,
                  streamUrl: item.streamUrl,
                  season: 1,
                  episode: 1,
                  posterUrl: item.posterUrl,
                  description: item.description,
                ),
              ],
              seriesEpisodeIndex: 0,
              onShowDetailsForStream: (_) async {
                await _showMediaDetails(item);
              },
              onAddToPlaylist: (_) async {
                final libraryItem = _libraryItemFromMedia(item);
                if (libraryItem != null) {
                  await _addToPlaylist(libraryItem);
                }
              },
              onToggleFavorite: (_) async {
                final libraryItem = _libraryItemFromMedia(item);
                if (libraryItem != null) {
                  await _toggleFavorite(libraryItem);
                }
              },
              isFavoriteForStream: (_) {
                final libraryItem = _libraryItemFromMedia(item);
                if (libraryItem == null) {
                  return false;
                }
                return _isFavorite(
                  libraryItem.sourceId,
                  libraryItem.mediaType,
                  libraryItem.mediaId,
                );
              },
            ),
          ),
        );
      } finally {
        if (libraryItem != null) {
          unawaited(_reportMediaPlayback(libraryItem, active: false));
        }
      }
      return;
    }
    final details = _isManagedSourceId(origin.sourceId)
        ? _managedSeriesDetails(
            sourceId: origin.sourceId,
            seriesId: item.seriesId!,
          )
        : isJellyfinSourceId(origin.sourceId)
        ? await _jellyfinSeriesDetails(item)
        : selected?.isM3u == true
        ? _m3uSeriesDetails['${origin.sourceId}|${item.seriesId}']
        : await service.loadSeriesDetails(
            selected!,
            item.seriesId!,
            item.title,
          );
    final tmdbApiKey = await HomePreferences().tmdbApiKey(widget.profileId);
    final tmdbOverride = _tmdbOverrideForItem(item, mediaType: 'series');
    final metadata = tmdbApiKey.trim().isEmpty
        ? null
        : tmdbOverride != null
        ? await service.loadTmdbMetadataDetailsById(
            mediaId: tmdbOverride.tmdbId,
            series: true,
            tmdbApiKey: tmdbApiKey,
          )
        : await service.loadTmdbMetadataDetails(
            title: item.title,
            series: true,
            tmdbApiKey: tmdbApiKey,
          );
    if (!mounted) {
      return;
    }
    final episodes = details?.episodes ?? const <LiveTvSeriesEpisode>[];
    if (episodes.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isJellyfinSourceId(origin.sourceId)
                  ? 'No episodes were returned for this series (Jellyfin id ${item.seriesId ?? item.id}).'
                  : 'No episodes were returned for this series.',
            ),
          ),
        );
      }
      return;
    }
    final seriesDetails =
        details ??
        LiveTvSeriesDetails(
          seriesId: item.seriesId!,
          title: item.title,
          description: item.description,
          posterUrl: item.posterUrl,
          backdropUrl: item.backdropUrl,
          episodes: episodes,
        );
    // Remember the episode list so Continue Watching can start the right
    // episode later without loading any of this again.
    unawaited(
      SeriesEpisodeCache.save(
        widget.profileId,
        origin.sourceId,
        item.id,
        [
          for (final entry in seriesDetails.episodes)
            CachedEpisode(
              id: entry.id,
              title: entry.title,
              streamUrl: entry.streamUrl,
              season: entry.season,
              episode: entry.episode,
              posterUrl: entry.posterUrl,
            ),
        ],
      ),
    );
    final followed = _isFavorite(origin.sourceId, 'series', item.id);
    final recent = history
        .where(
          (entry) => entry.mediaType == 'series' && entry.mediaId == item.id,
        )
        .toList();
    final nextUpLabel = () {
      if (recent.isEmpty) {
        return null;
      }
      final text = recent.first.subtitle ?? '';
      final match = RegExp(r'S(\d+)E(\d+)').firstMatch(text.toUpperCase());
      if (match == null) {
        return null;
      }
      final season = int.tryParse(match.group(1) ?? '');
      final episode = int.tryParse(match.group(2) ?? '');
      if (season == null || episode == null) {
        return null;
      }
      final ordered = [...seriesDetails.episodes]
        ..sort((a, b) {
          final bySeason = a.season.compareTo(b.season);
          if (bySeason != 0) {
            return bySeason;
          }
          return a.episode.compareTo(b.episode);
        });
      final index = ordered.indexWhere(
        (entry) => entry.season == season && entry.episode == episode,
      );
      if (index < 0 || index + 1 >= ordered.length) {
        return null;
      }
      final next = ordered[index + 1];
      return 'S${next.season}E${next.episode} · ${next.title}';
    }();
    final progress = () {
      if (seriesDetails.episodes.isEmpty || recent.isEmpty) {
        return 0.0;
      }
      final text = recent.first.subtitle ?? '';
      final match = RegExp(r'S(\d+)E(\d+)').firstMatch(text.toUpperCase());
      if (match == null) {
        return 0.0;
      }
      final season = int.tryParse(match.group(1) ?? '');
      final episode = int.tryParse(match.group(2) ?? '');
      if (season == null || episode == null) {
        return 0.0;
      }
      final ordered = [...seriesDetails.episodes]
        ..sort((a, b) {
          final bySeason = a.season.compareTo(b.season);
          if (bySeason != 0) {
            return bySeason;
          }
          return a.episode.compareTo(b.episode);
        });
      final index = ordered.indexWhere(
        (entry) => entry.season == season && entry.episode == episode,
      );
      if (index < 0) {
        return 0.0;
      }
      return ((index + 1) / ordered.length).clamp(0.0, 1.0);
    }();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _SeriesDetailsScreen(
          details: seriesDetails,
          status: metadata?.status,
          contentRating: metadata?.contentRating,
          genres: metadata?.genres ?? const [],
          castCredits: metadata?.castCredits ?? const [],
          relatedItems: widget.kidsMode
              ? const []
              : (metadata?.relatedItems ?? const []),
          followed: followed,
          nextUpLabel: nextUpLabel,
          seriesProgress: progress,
          hasNewEpisode: nextUpLabel != null,
          onEpisodeDetails: (episode) => _showEpisodeDetails(
            episode,
            seriesTitle: seriesDetails.title,
            seriesPoster: seriesDetails.posterUrl ?? item.posterUrl ?? '',
            sourceId: origin.sourceId,
            sourceName: origin.sourceName,
            seriesDescription: seriesDetails.description ?? item.description,
            onGoToSeries: () async {},
          ),
          onToggleFollow: () async {
            final seriesLibrary = _libraryItemFromMedia(item);
            if (seriesLibrary == null) {
              return;
            }
            await _toggleFavorite(seriesLibrary);
          },
          onAddToPlaylist: () async {
            final seriesLibrary = _libraryItemFromMedia(item);
            if (seriesLibrary == null) {
              return;
            }
            await _addToPlaylist(seriesLibrary);
          },
          onPlay: (episode) async {
            // The episode being started and the ones after it travel with the
            // history, so other devices know what is up next.
            final ordered = SeriesEpisodeCache.order([
              for (final entry in seriesDetails.episodes)
                CachedEpisode(
                  id: entry.id,
                  title: entry.title,
                  streamUrl: entry.streamUrl,
                  season: entry.season,
                  episode: entry.episode,
                  posterUrl: entry.posterUrl,
                ),
            ]);
            await _saveHistory(
              item,
              subtitle:
                  'S${episode.season}E${episode.episode} ${episode.title}',
              streamUrl: episode.streamUrl,
              upNext: UpNext.queueFrom(
                ordered,
                ordered.indexWhere(
                  (entry) => entry.streamUrl == episode.streamUrl,
                ),
              ),
            );
            final libraryEpisode = _libraryItemFromEpisode(
              episode,
              seriesTitle: seriesDetails.title,
              seriesPosterUrl: seriesDetails.posterUrl ?? item.posterUrl ?? '',
              sourceId: origin.sourceId,
              sourceName: origin.sourceName,
            );
            unawaited(_reportMediaPlayback(libraryEpisode, active: true));
            if (!mounted) {
              return;
            }
            try {
              final episodeLibraryItems = <String, LiveTvLibraryItem>{};
              for (final seriesEpisode in seriesDetails.episodes) {
                final streamLibraryItem = _libraryItemFromEpisode(
                  seriesEpisode,
                  seriesTitle: seriesDetails.title,
                  seriesPosterUrl:
                      seriesDetails.posterUrl ?? item.posterUrl ?? '',
                  sourceId: origin.sourceId,
                  sourceName: origin.sourceName,
                );
                final stream = streamLibraryItem.streamUrl?.trim() ?? '';
                if (stream.isNotEmpty) {
                  episodeLibraryItems[stream] = streamLibraryItem;
                }
              }
              await Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => _MediaPlayerScreen(
                    profileKey: 'profile-${widget.profileId}',
                    title: seriesDetails.title,
                    subtitle:
                        'S${episode.season}E${episode.episode} · ${episode.title}',
                    streamUrl: episode.streamUrl,
                    jellyfin: _jellyfinReporter(episode.streamUrl),
                    jellyfinFor: _jellyfinReporter,
                    streamUrlCandidates: _playbackUrlCandidates(
                      episode.streamUrl,
                    ),
                    posterUrl: episode.posterUrl ?? seriesDetails.posterUrl,
                    description: episode.description,
                    playbackPerformance: playbackPerformance,
                    seriesEpisodePlayback: true,
                    seriesEpisodes: () {
                      final episodes = [...seriesDetails.episodes]
                        ..sort((a, b) {
                          final bySeason = a.season.compareTo(b.season);
                          if (bySeason != 0) {
                            return bySeason;
                          }
                          return a.episode.compareTo(b.episode);
                        });
                      return [
                        for (final item in episodes)
                          _SeriesEpisodeEntry(
                            id: item.id,
                            title: item.title,
                            streamUrl: item.streamUrl,
                            season: item.season,
                            episode: item.episode,
                            posterUrl: item.posterUrl,
                            description: item.description,
                          ),
                      ];
                    }(),
                    seriesEpisodeIndex: () {
                      final episodes = [...seriesDetails.episodes]
                        ..sort((a, b) {
                          final bySeason = a.season.compareTo(b.season);
                          if (bySeason != 0) {
                            return bySeason;
                          }
                          return a.episode.compareTo(b.episode);
                        });
                      final index = episodes.indexWhere(
                        (item) =>
                            item.streamUrl == episode.streamUrl &&
                            item.season == episode.season &&
                            item.episode == episode.episode,
                      );
                      return index < 0 ? 0 : index;
                    }(),
                    nextEpisodeStreamUrl: () {
                      final episodes = [...seriesDetails.episodes]
                        ..sort((a, b) {
                          final bySeason = a.season.compareTo(b.season);
                          if (bySeason != 0) {
                            return bySeason;
                          }
                          return a.episode.compareTo(b.episode);
                        });
                      final index = episodes.indexWhere(
                        (item) =>
                            item.streamUrl == episode.streamUrl &&
                            item.season == episode.season &&
                            item.episode == episode.episode,
                      );
                      if (index < 0 || index + 1 >= episodes.length) {
                        return null;
                      }
                      return episodes[index + 1].streamUrl;
                    }(),
                    nextEpisodeTitle: () {
                      final episodes = [...seriesDetails.episodes]
                        ..sort((a, b) {
                          final bySeason = a.season.compareTo(b.season);
                          if (bySeason != 0) {
                            return bySeason;
                          }
                          return a.episode.compareTo(b.episode);
                        });
                      final index = episodes.indexWhere(
                        (item) =>
                            item.streamUrl == episode.streamUrl &&
                            item.season == episode.season &&
                            item.episode == episode.episode,
                      );
                      if (index < 0 || index + 1 >= episodes.length) {
                        return null;
                      }
                      final next = episodes[index + 1];
                      return 'S${next.season}E${next.episode} · ${next.title}';
                    }(),
                    onAddToPlaylist: (streamUrl) async {
                      final libraryItem = episodeLibraryItems[streamUrl.trim()];
                      if (libraryItem != null) {
                        await _addToPlaylist(libraryItem);
                      }
                    },
                    onShowDetailsForStream: (streamUrl) async {
                      final libraryItem = episodeLibraryItems[streamUrl.trim()];
                      if (libraryItem == null) {
                        return;
                      }
                      final match = seriesDetails.episodes.firstWhere(
                        (entry) =>
                            libraryItem.streamUrl?.trim() ==
                            entry.streamUrl.trim(),
                        orElse: () => episode,
                      );
                      await _showEpisodeDetails(
                        match,
                        seriesTitle: seriesDetails.title,
                        seriesPoster:
                            seriesDetails.posterUrl ?? item.posterUrl ?? '',
                        sourceId: origin.sourceId,
                        sourceName: origin.sourceName,
                        seriesDescription:
                            seriesDetails.description ?? item.description,
                        onGoToSeries: () async {},
                      );
                    },
                    onToggleFavorite: (streamUrl) async {
                      final libraryItem = episodeLibraryItems[streamUrl.trim()];
                      if (libraryItem != null) {
                        await _toggleFavorite(libraryItem);
                      }
                    },
                    isFavoriteForStream: (streamUrl) {
                      final libraryItem = episodeLibraryItems[streamUrl.trim()];
                      if (libraryItem == null) {
                        return false;
                      }
                      return _isFavorite(
                        libraryItem.sourceId,
                        libraryItem.mediaType,
                        libraryItem.mediaId,
                      );
                    },
                  ),
                ),
              );
            } finally {
              unawaited(_reportMediaPlayback(libraryEpisode, active: false));
            }
          },
        ),
      ),
    );
  }

  Future<void> _saveHistory(
    LiveTvMediaItem item, {
    String? subtitle,
    String? streamUrl,
    List<QueuedEpisode> upNext = const <QueuedEpisode>[],
  }) async {
    final origin = _originFor(item);
    if (origin == null) {
      return;
    }
    try {
      await HomePreferences().upsertLiveTvRecentMedia(
        widget.profileId,
        LiveTvRecentMedia(
          sourceId: origin.sourceId,
          sourceName: origin.sourceName,
          mediaType: item.series ? 'series' : 'movie',
          mediaId: item.id,
          title: item.title,
          subtitle: subtitle,
          posterUrl: item.posterUrl,
          streamUrl: streamUrl ?? item.streamUrl,
          watchedAtUtc: DateTime.now().toUtc(),
          upNext: upNext,
        ),
      );
      _continueLoadedAt = null;
      history = await HomePreferences().liveTvRecentMedia(widget.profileId);
      if (mounted) {
        setState(() {});
      }
      unawaited(_scheduleProfileSync());
    } catch (_) {}
  }

  /// Re-reads saved playback positions for the history list (at most every
  /// 15 s, or when the history changed) so Continue Watching bars stay true
  /// after coming back from the player.
  Future<void> _recentMenu(LiveTvRecentMedia entry, Offset anchor) async {
    final pick = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(anchor.dx, anchor.dy, anchor.dx, anchor.dy),
      items: const [
        PopupMenuItem(value: 'remove', child: Text('Remove from Continue Watching')),
      ],
    );
    if (pick == 'remove') {
      await _removeRecentMedia(entry);
    }
  }

  void _refreshContinueProgress() {
    final loaded = _continueLoadedAt;
    if (loaded != null &&
        DateTime.now().difference(loaded) < const Duration(seconds: 15)) {
      return;
    }
    _continueLoadedAt = DateTime.now();
    unawaited(() async {
      // Other devices may have watched since this screen loaded.
      if (await ProfileSync.pullWatchState(
        widget.profileId,
        timeout: const Duration(seconds: 5),
      )) {
        history = await HomePreferences().liveTvRecentMedia(widget.profileId);
      }
      final next = <String, Map<String, dynamic>>{};
      final memory = VideoPlaybackMemory();
      for (final entry in history) {
        final url = entry.streamUrl;
        if (url == null || url.isEmpty || next.containsKey(url)) {
          continue;
        }
        try {
          final record = await memory.loadProgress(url);
          if (record.isNotEmpty) {
            next[url] = record;
          }
        } catch (_) {}
      }
      if (mounted) {
        setState(() => _continueProgress = next);
      }
    }());
  }

  bool _streamCoveredByIds(String? streamUrl, Set<String> ids) {
    final id = streamUrl == null ? null : jellyfinItemIdFromUrl(streamUrl);
    return id != null && ids.contains(id);
  }

  /// Applies the shared 3% / 97% rule to a Jellyfin resume entry, and drops
  /// it when this app's own newer synced position says it was finished.
  bool _jellyfinStillResumable(JellyfinEntry entry) {
    final data = entry.userData;
    if (data.played) {
      return false;
    }
    final runtime = entry.runtimeMs ?? 0;
    final position = data.positionMs;
    if (runtime > 0 && position > 0) {
      if (!PlaybackProgressRules.isResumable(position, runtime)) {
        return false;
      }
    }
    final local = _continueProgress[jellyfinPlaceholderUrl(entry.itemId)];
    if (local != null) {
      final localAt = SyncMerge.parseUtc(local['updatedAtUtc']);
      final remoteAt = data.lastPlayed?.toUtc();
      final localNewer =
          localAt != null && (remoteAt == null || localAt.isAfter(remoteAt));
      final localPosition = int.tryParse('${local['positionMs']}') ?? 0;
      final localDuration = int.tryParse('${local['durationMs']}') ?? 0;
      if (localNewer &&
          (local['complete'] == true ||
              PlaybackProgressRules.isComplete(
                localPosition,
                localDuration,
              ))) {
        return false;
      }
    }
    return true;
  }

  Future<void> _resumeRecentMedia(LiveTvRecentMedia recent) async {
    if (sources.where((item) => item.id == recent.sourceId).isEmpty) {
      return;
    }
    if (recent.mediaType == 'movie') {
      final match = [
        ...movies,
        ...adultMovies,
      ].where((item) => item.id == recent.mediaId).toList();
      if (match.isNotEmpty) {
        await _openMovie(match.first);
      }
      return;
    }
    final match = [
      ...series,
      ...adultSeries,
    ].where((item) => item.id == recent.mediaId).toList();
    if (match.isNotEmpty) {
      await _openSeries(match.first);
    }
  }

  Future<void> _removeRecentMedia(LiveTvRecentMedia recent) async {
    try {
      await HomePreferences().removeLiveTvRecentMedia(
        widget.profileId,
        sourceId: recent.sourceId,
        mediaType: recent.mediaType,
        mediaId: recent.mediaId,
      );
      history = await HomePreferences().liveTvRecentMedia(widget.profileId);
      if (mounted) {
        setState(() {});
      }
      unawaited(_scheduleProfileSync());
    } catch (_) {}
  }

  bool _isSeriesRecent(LiveTvRecentMedia item) =>
      item.mediaType == 'series' || item.mediaType == 'episode';

  bool _isCurrentRecentContext(LiveTvRecentMedia item) {
    if (homeView) {
      return !_isAdultRef(
        id: item.mediaId,
        title: item.title,
        sourceName: item.sourceName,
      );
    }
    final matchesAdultScope =
        _isAdultRef(
          id: item.mediaId,
          title: item.title,
          sourceName: item.sourceName,
        ) ==
        (tab == _MediaTab.adult);
    if (!matchesAdultScope) {
      return false;
    }
    return switch (tab) {
      _MediaTab.adult => showAdult,
      _MediaTab.movies => item.mediaType == 'movie',
      _MediaTab.collections => item.mediaType == 'movie',
      _MediaTab.series => _isSeriesRecent(item),
    };
  }

  String get _searchHintText {
    if (homeView) {
      return 'Search movies or series';
    }
    return switch (tab) {
      _MediaTab.movies => 'Search movies',
      _MediaTab.collections => 'Search movie collections',
      _MediaTab.series => 'Search series',
      _MediaTab.adult => 'Search adult titles',
    };
  }

  String get _browseContextTitle => switch (tab) {
    _MediaTab.movies => 'Movies library',
    _MediaTab.collections => 'Collections library',
    _MediaTab.series => 'Series library',
    _MediaTab.adult => 'Adult library',
  };

  String get _browseContextSubtitle {
    final sourceLabel = allSourcesSelected
        ? 'All libraries'
        : (source?.name ?? 'Selected library');
    final total = visibleItems.length;
    final titleLabel = total == 1 ? 'title' : 'titles';
    return '$sourceLabel · $total $titleLabel';
  }

  Widget _sectionLabel(String label, {required IconData icon}) {
    return Row(
      children: [
        Icon(icon, size: 16, color: _LiveTvMediaPaint.onSurface60),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: _LiveTvMediaPaint.onSurface70,
              letterSpacing: 0.2,
            ),
          ),
        ),
      ],
    );
  }

  Widget _historyPanel() {
    final values = history.where(_isCurrentRecentContext).take(6).toList();
    if (values.isEmpty) {
      return const SizedBox.shrink();
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final item in values)
          InputChip(
            avatar: Icon(
              item.mediaType == 'movie'
                  ? Icons.movie_creation_outlined
                  : Icons.tv,
            ),
            label: Text(
              item.subtitle == null
                  ? item.title
                  : '${item.title} · ${item.subtitle}',
              overflow: TextOverflow.ellipsis,
            ),
            onPressed: () => unawaited(_resumeRecentMedia(item)),
            onDeleted: () => unawaited(_removeRecentMedia(item)),
            deleteIcon: const Icon(Icons.close, size: 16),
          ),
      ],
    );
  }

  Widget _favoritesPanel() {
    final filtered = favorites
        .where(
          (item) =>
              _isAdultRef(
                id: item.mediaId,
                title: item.title,
                sourceName: item.sourceName,
              ) ==
              (tab == _MediaTab.adult),
        )
        .where(
          (item) => switch (tab) {
            _MediaTab.adult => showAdult,
            _MediaTab.movies => item.mediaType == 'movie',
            _MediaTab.collections => item.mediaType == 'movie',
            _MediaTab.series =>
              item.mediaType == 'series' || item.mediaType == 'episode',
          },
        )
        .take(10)
        .toList();
    if (filtered.isEmpty) {
      return const SizedBox.shrink();
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final item in filtered)
          InputChip(
            avatar: Icon(
              Icons.favorite,
              size: 16,
              color: _LiveTvMediaPaint.error,
            ),
            label: Text(
              item.subtitle == null
                  ? item.title
                  : '${item.title} · ${item.subtitle}',
              overflow: TextOverflow.ellipsis,
            ),
            onPressed: () => unawaited(_playLibraryItem(item)),
            onDeleted: () => unawaited(
              HomePreferences()
                  .removeLiveTvFavorite(
                    widget.profileId,
                    sourceId: item.sourceId,
                    mediaType: item.mediaType,
                    mediaId: item.mediaId,
                  )
                  .then(
                    (_) => HomePreferences().liveTvFavorites(widget.profileId),
                  )
                  .then((value) {
                    favorites = value;
                    if (mounted) {
                      setState(() {});
                    }
                  }),
            ),
          ),
      ],
    );
  }

  Future<void> _openSearchKeyboard() async {
    // ANDROID_TV_INLINE_SEARCH: use the real field and the native TV IME.
    if (AndroidTvPlatform.instance.isTv) {
      searchFocus.requestFocus();
      await SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      return;
    }
    final controller = TextEditingController(text: search.text);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Media search'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(labelText: _searchHintText),
          onSubmitted: (text) => Navigator.pop(ctx, text),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null) {
      return;
    }
    search.text = value;
  }

  Future<void> _openVoiceSearch() async {
    // ANDROID_TV_INLINE_SEARCH: use the real field and the native TV IME.
    if (AndroidTvPlatform.instance.isTv) {
      searchFocus.requestFocus();
      await SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      return;
    }
    final controller = TextEditingController(text: search.text);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Voice search'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Use your platform keyboard microphone button to dictate where supported.',
            ),
            const SizedBox(height: 10),
            TextField(
              controller: controller,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(labelText: 'Voice query'),
              onSubmitted: (text) => Navigator.pop(ctx, text),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Search'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null) {
      return;
    }
    search.text = value;
  }

  // ---- Home hub -------------------------------------------------------------

  List<Widget> _tabChips() => [
    ChoiceChip(
      key: const ValueKey('media-tab-home'),
      label: const Text('For you'),
      selected: homeView,
      onSelected: (selected) {
        if (!selected) {
          return;
        }
        _showHome();
      },
    ),
    ChoiceChip(
      key: const ValueKey('media-tab-movies'),
      label: const Text('Movies'),
      selected: !homeView && tab == _MediaTab.movies,
      onSelected: (selected) {
        if (!selected) {
          return;
        }
        setState(() {
          homeView = false;
          tab = _MediaTab.movies;
          groupFilter = 'All';
        });
      },
    ),
    ChoiceChip(
      key: const ValueKey('media-tab-series'),
      label: const Text('Series'),
      selected: !homeView && tab == _MediaTab.series,
      onSelected: (selected) {
        if (!selected) {
          return;
        }
        setState(() {
          homeView = false;
          tab = _MediaTab.series;
          groupFilter = 'All';
        });
      },
    ),
    ChoiceChip(
      key: const ValueKey('media-tab-collections'),
      label: const Text('Collections'),
      selected: !homeView && tab == _MediaTab.collections,
      onSelected: (selected) {
        if (!selected) {
          return;
        }
        setState(() {
          homeView = false;
          tab = _MediaTab.collections;
          groupFilter = 'All';
        });
      },
    ),
    if (showAdult)
      ChoiceChip(
        key: const ValueKey('media-tab-adult'),
        label: const Text('Adult'),
        selected: !homeView && tab == _MediaTab.adult,
        onSelected: (selected) {
          if (!selected) {
            return;
          }
          setState(() {
            homeView = false;
            tab = _MediaTab.adult;
            groupFilter = 'All';
          });
          AppLog.event('media.tab', props: {'tab': 'adult'});
        },
      ),
  ];

  /// Home always shows every source, so switch back to "All Sources".
  void _showHome() {
    final reload = !allSourcesSelected;
    setState(() {
      homeView = true;
      allSourcesSelected = true;
    });
    if (reload) {
      unawaited(_loadCatalog());
    }
  }

  void _openLibrary(LiveTvSource library) {
    final hasMovies = movies.any(
      (item) => mediaItemOrigins[item]?.sourceId == library.id,
    );
    setState(() {
      source = library;
      allSourcesSelected = false;
      homeView = false;
      tab = hasMovies ? _MediaTab.movies : _MediaTab.series;
      groupFilter = 'All';
    });
    unawaited(_loadCatalog());
  }

  Future<void> _openJellyfinConnect() async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => JellyfinConnectScreen(
          profileId: widget.profileId,
          store: jellyfinStore,
          transport: widget.jellyfinTransport,
        ),
      ),
    );
    if (changed != true || !mounted) {
      return;
    }
    jellyfinLibraryFetches.clear();
    jellyfinUserData.clear();
    await _jellyfinSources(reload: true);
    unawaited(_loadJellyfinHome());
    setState(() => allSourcesSelected = true);
    await _loadCatalog();
  }

  ({String label, Color color}) _sourceBadge(String sourceId) {
    if (isJellyfinSourceId(sourceId)) {
      return (label: 'JELLYFIN', color: MediaSourceColors.jellyfin);
    }
    if (_isManagedSourceId(sourceId)) {
      return (label: 'NAS', color: MediaSourceColors.nas);
    }
    return (label: 'IPTV', color: MediaSourceColors.iptv);
  }

  MediaHomeCard _cardForItem(LiveTvMediaItem item, {bool landscape = false}) {
    final origin = mediaItemOrigins[item];
    final badge = origin == null ? null : _sourceBadge(origin.sourceId);
    final copies = _versionCountFor(item);
    final yearText = item.year?.toString();
    return MediaHomeCard(
      id: 'item-${item.id}',
      title: item.title,
      subtitle: [
        ?yearText,
        if (item.series) 'Series',
        if (item.genres.isNotEmpty) item.genres.first,
        if (copies > 1) '$copies sources',
      ].join(' · '),
      imageUrl: landscape
          ? (item.backdropUrl ?? item.posterUrl)
          : (item.posterUrl ?? item.backdropUrl),
      badge: badge?.label,
      badgeColor: badge?.color,
      icon: item.series ? Icons.tv : Icons.movie_outlined,
      onTap: () => unawaited(
        AndroidTvPlatform.instance.isTv
            ? _showMediaDetails(item)
            : item.series
            ? _openSeries(item)
            : _showMediaDetails(item),
      ),
      onMoreAt: (anchor) {
        final libraryItem = _libraryItemFromMedia(item);
        if (libraryItem == null) {
          return;
        }
        unawaited(
          _showAnchoredItemMenu(
            item: libraryItem,
            anchor: anchor,
            onGoToMovieDetails: item.series
                ? null
                : () => unawaited(_showMediaDetails(item)),
            onGoToShow: item.series ? () => unawaited(_openSeries(item)) : null,
            onGoToSeason: item.series
                ? () => unawaited(_openSeries(item))
                : null,
            onGoToEpisode: item.series
                ? () => unawaited(_openSeries(item))
                : null,
            onIdentify: () => unawaited(
              _identifyLibraryItemWithTmdb(libraryItem, reference: item),
            ),
          ),
        );
      },
    );
  }

  MediaHomeCard _cardForJellyfin(
    JellyfinEntry entry, {
    bool landscape = false,
    bool play = false,
  }) {
    final episodeLabel = entry.isEpisode
        ? 'S${entry.season ?? 0}E${entry.episode ?? 0} · ${entry.media.title}'
        : null;
    return MediaHomeCard(
      id: 'jf-${entry.itemId}',
      title: entry.isEpisode
          ? (entry.seriesName ?? entry.media.title)
          : entry.media.title,
      subtitle:
          episodeLabel ??
          [
            if (entry.media.year != null) '${entry.media.year}',
            if (entry.isSeries) 'Series',
          ].join(' · '),
      imageUrl: landscape
          ? (entry.media.backdropUrl ?? entry.media.posterUrl)
          : (entry.media.posterUrl ?? entry.media.backdropUrl),
      progress: entry.progress > 0 ? entry.progress : null,
      badge: 'JELLYFIN',
      badgeColor: MediaSourceColors.jellyfin,
      icon: entry.isSeries || entry.isEpisode ? Icons.tv : Icons.movie_outlined,
      onTap: () => unawaited(_openJellyfinEntry(entry, play: play)),
      onMoreAt: (anchor) =>
          unawaited(_showJellyfinEntryActions(entry, anchor: anchor)),
    );
  }

  bool _ensureMediaOrigin(LiveTvMediaItem item) {
    if (mediaItemOrigins.containsKey(item)) {
      return true;
    }
    final jellyfinSources = jellyfinAccount?.sources ?? const [];
    if (jellyfinSources.isEmpty) {
      return false;
    }
    final first = jellyfinSources.first;
    mediaItemOrigins[item] = _MediaItemSourceOrigin(
      sourceId: first.id,
      sourceName: first.name,
      source: first,
    );
    return true;
  }

  Future<void> _showJellyfinEntryActions(
    JellyfinEntry entry, {
    Offset? anchor,
  }) async {
    final list = entry.isSeries ? series : movies;
    final item = list.firstWhere(
      (candidate) => candidate.id == entry.media.id,
      orElse: () => entry.media,
    );
    if (!_ensureMediaOrigin(item)) {
      return;
    }
    final libraryItem = _libraryItemFromMedia(item);
    if (libraryItem == null) {
      return;
    }
    VoidCallback? goToShow;
    VoidCallback? goToSeason;
    VoidCallback? goToEpisode;
    VoidCallback? goToMovieDetails;
    if (entry.isEpisode) {
      final seriesItem = _jellyfinSeriesItemForEpisode(entry, item);
      goToShow = () => unawaited(_openSeries(seriesItem));
      goToSeason = () => unawaited(_openSeries(seriesItem));
      goToEpisode = () => unawaited(_openJellyfinEntry(entry));
    } else if (entry.isSeries || item.series) {
      goToShow = () => unawaited(_openSeries(item));
      goToSeason = () => unawaited(_openSeries(item));
    } else {
      goToMovieDetails = () => unawaited(_showMediaDetails(item));
    }
    await _showAnchoredItemMenu(
      item: libraryItem,
      anchor: anchor,
      onGoToMovieDetails: goToMovieDetails,
      onGoToShow: goToShow,
      onGoToSeason: goToSeason,
      onGoToEpisode: goToEpisode,
      onIdentify: () =>
          unawaited(_identifyLibraryItemWithTmdb(libraryItem, reference: item)),
    );
  }

  LiveTvMediaItem _jellyfinSeriesItemForEpisode(
    JellyfinEntry entry,
    LiveTvMediaItem fallback,
  ) {
    final rawSeriesId = entry.seriesId?.trim() ?? '';
    if (rawSeriesId.isNotEmpty) {
      final match = series.firstWhere(
        (candidate) =>
            candidate.id == 'jf:$rawSeriesId' ||
            candidate.id == rawSeriesId ||
            candidate.seriesId == rawSeriesId,
        orElse: () => LiveTvMediaItem(
          id: 'jf:$rawSeriesId',
          title: entry.seriesName ?? fallback.title,
          streamUrl: fallback.streamUrl,
          posterUrl: fallback.posterUrl ?? entry.media.posterUrl,
          description: fallback.description ?? entry.media.description,
          backdropUrl: fallback.backdropUrl ?? entry.media.backdropUrl,
          series: true,
          seriesId: rawSeriesId,
        ),
      );
      return match;
    }
    return LiveTvMediaItem(
      id: fallback.id,
      title: entry.seriesName ?? fallback.title,
      streamUrl: fallback.streamUrl,
      posterUrl: fallback.posterUrl ?? entry.media.posterUrl,
      description: fallback.description ?? entry.media.description,
      backdropUrl: fallback.backdropUrl ?? entry.media.backdropUrl,
      series: true,
      seriesId: fallback.seriesId ?? fallback.id,
    );
  }

  /// Opens a Jellyfin title from a Home row. Episodes play straight away
  /// (like Jellyfin's Next Up); movies open details unless [play].
  Future<void> _openJellyfinEntry(
    JellyfinEntry entry, {
    bool play = false,
  }) async {
    final list = entry.isSeries ? series : movies;
    final item = list.firstWhere(
      (candidate) => candidate.id == entry.media.id,
      orElse: () => entry.media,
    );
    if (!_ensureMediaOrigin(item)) {
      return;
    }
    if (entry.isEpisode) {
      final origin = mediaItemOrigins[item]!;
      final details = await _jellyfinSeriesDetails(
        LiveTvMediaItem(
          id: 'jf:${entry.seriesId ?? item.seriesId ?? item.id}',
          title: entry.seriesName ?? item.title,
          streamUrl: item.streamUrl,
          posterUrl: item.posterUrl,
          description: item.description,
          backdropUrl: item.backdropUrl,
          series: true,
          seriesId: entry.seriesId ?? item.seriesId ?? item.id,
        ),
      );
      final match =
          details?.episodes.firstWhere(
            (episode) =>
                episode.id == entry.media.id ||
                (entry.season != null &&
                    entry.episode != null &&
                    episode.season == entry.season &&
                    episode.episode == entry.episode),
            orElse: () => LiveTvSeriesEpisode(
              id: entry.media.id,
              title: entry.media.title,
              streamUrl: entry.media.streamUrl,
              season: entry.season ?? 1,
              episode: entry.episode ?? 1,
              posterUrl: entry.media.posterUrl,
              description: entry.media.description,
            ),
          ) ??
          LiveTvSeriesEpisode(
            id: entry.media.id,
            title: entry.media.title,
            streamUrl: entry.media.streamUrl,
            season: entry.season ?? 1,
            episode: entry.episode ?? 1,
            posterUrl: entry.media.posterUrl,
            description: entry.media.description,
          );
      await _showEpisodeDetails(
        match,
        seriesTitle: details?.title ?? (entry.seriesName ?? item.title),
        seriesPoster: details?.posterUrl ?? item.posterUrl ?? '',
        sourceId: origin.sourceId,
        sourceName: origin.sourceName,
        seriesDescription: details?.description ?? item.description,
        onGoToSeries: () async {
          await _openSeries(_jellyfinSeriesItemForEpisode(entry, item));
        },
      );
      return;
    }
    if (entry.isSeries) {
      await _openSeries(item);
    } else if (play) {
      await _openMovie(item);
    } else {
      await _showMediaDetails(item);
    }
  }

  Future<void> _playJellyfinEpisode(JellyfinEntry entry) async {
    if (!mounted) {
      return;
    }
    final details = (entry.isEpisode && entry.seriesId != null)
        ? await _jellyfinSeriesDetails(
            LiveTvMediaItem(
              id: 'jf:${entry.seriesId}',
              title: entry.seriesName ?? entry.media.title,
              streamUrl: entry.media.streamUrl,
              posterUrl: entry.media.posterUrl,
              description: entry.media.description,
              backdropUrl: entry.media.backdropUrl,
              series: true,
              seriesId: entry.seriesId,
            ),
          )
        : null;
    final episodeEntries = details == null
        ? const <_SeriesEpisodeEntry>[]
        : [
            for (final item
                in [...details.episodes]..sort((a, b) {
                  final bySeason = a.season.compareTo(b.season);
                  if (bySeason != 0) {
                    return bySeason;
                  }
                  return a.episode.compareTo(b.episode);
                }))
              _SeriesEpisodeEntry(
                id: item.id,
                title: item.title,
                streamUrl: item.streamUrl,
                season: item.season,
                episode: item.episode,
                posterUrl: item.posterUrl,
                description: item.description,
              ),
          ];
    final currentEpisodeIndex = episodeEntries.indexWhere(
      (item) =>
          item.streamUrl == entry.media.streamUrl ||
          (entry.episode != null &&
              entry.season != null &&
              item.season == entry.season &&
              item.episode == entry.episode),
    );
    final jellyfinSources = jellyfinAccount?.sources ?? const <LiveTvSource>[];
    final source = jellyfinSources.isEmpty ? null : jellyfinSources.first;
    final episodeLibraryItems = <String, LiveTvLibraryItem>{};
    if (source != null) {
      for (final episode in episodeEntries) {
        final libraryItem = _libraryItemFromEpisode(
          LiveTvSeriesEpisode(
            id: episode.id,
            title: episode.title,
            streamUrl: episode.streamUrl,
            season: episode.season,
            episode: episode.episode,
            posterUrl: episode.posterUrl,
            description: episode.description,
          ),
          seriesTitle:
              details?.title ?? (entry.seriesName ?? entry.media.title),
          seriesPosterUrl: details?.posterUrl ?? entry.media.posterUrl ?? '',
          sourceId: source.id,
          sourceName: source.name,
        );
        final stream = libraryItem.streamUrl?.trim() ?? '';
        if (stream.isNotEmpty) {
          episodeLibraryItems[stream] = libraryItem;
        }
      }
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _MediaPlayerScreen(
          profileKey: 'profile-${widget.profileId}',
          title: details?.title ?? (entry.seriesName ?? entry.media.title),
          subtitle:
              'S${entry.season ?? 0}E${entry.episode ?? 0} · ${entry.media.title}',
          streamUrl: entry.media.streamUrl,
          posterUrl: entry.media.posterUrl,
          description: entry.media.description,
          playbackPerformance: playbackPerformance,
          jellyfin: _jellyfinReporter(entry.media.streamUrl),
          jellyfinFor: _jellyfinReporter,
          seriesEpisodePlayback: episodeEntries.isNotEmpty,
          seriesEpisodes: episodeEntries,
          seriesEpisodeIndex: currentEpisodeIndex < 0 ? 0 : currentEpisodeIndex,
          onShowDetailsForStream: (streamUrl) async {
            final item = episodeLibraryItems[streamUrl.trim()];
            if (item == null) {
              return;
            }
            final match = details?.episodes.firstWhere(
              (entry) => item.streamUrl?.trim() == entry.streamUrl.trim(),
              orElse: () => LiveTvSeriesEpisode(
                id: item.mediaId,
                title: item.subtitle ?? item.title,
                streamUrl: item.streamUrl ?? '',
                season: entry.season ?? 1,
                episode: entry.episode ?? 1,
                posterUrl: item.posterUrl,
                description: item.subtitle,
              ),
            );
            if (match != null) {
              await _showEpisodeDetails(
                match,
                seriesTitle:
                    details?.title ?? (entry.seriesName ?? entry.media.title),
                seriesPoster: details?.posterUrl ?? entry.media.posterUrl ?? '',
                sourceId: source?.id ?? item.sourceId,
                sourceName: source?.name ?? item.sourceName,
                seriesDescription:
                    details?.description ?? entry.media.description,
                onGoToSeries: () async {},
              );
            }
          },
          onAddToPlaylist: (streamUrl) async {
            final item = episodeLibraryItems[streamUrl.trim()];
            if (item != null) {
              await _addToPlaylist(item);
            }
          },
          onToggleFavorite: (streamUrl) async {
            final item = episodeLibraryItems[streamUrl.trim()];
            if (item != null) {
              await _toggleFavorite(item);
            }
          },
          isFavoriteForStream: (streamUrl) {
            final item = episodeLibraryItems[streamUrl.trim()];
            if (item == null) {
              return false;
            }
            return _isFavorite(item.sourceId, item.mediaType, item.mediaId);
          },
        ),
      ),
    );
    unawaited(_loadJellyfinHome());
  }

  Widget _homeHeader({required bool compact, required Size viewport}) {
    final statuses = [
      for (final item in _visibleSources)
        if (sourceStates[item.id] case final state?)
          CatalogSourceStatus(
            id: item.id,
            name: item.name,
            state: state,
            updatedAt: sourceUpdatedAt[item.id],
          ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ..._tabChips(),
              SizedBox(
                width: compact ? viewport.width - 32 : 360,
                child: TextField(
                  controller: search,
                  focusNode: searchFocus,
                  decoration: InputDecoration(
                    hintText: _searchHintText,
                    isDense: true,
                    border: OutlineInputBorder(),
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
              ),
              _updatedChip(),
            ],
          ),
          if (statuses.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 7, right: 10),
                  child: Text(
                    'Sources',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
                Expanded(
                  child: SourceStatusStrip(
                    key: const ValueKey('media-source-status'),
                    statuses: statuses,
                    onRetry: (id) =>
                        unawaited(_loadCatalog(refreshSourceIds: {id})),
                  ),
                ),
              ],
            ),
          ],
          if (error.isNotEmpty)
            Text(error, style: TextStyle(color: _LiveTvMediaPaint.warning)),
        ],
      ),
    );
  }

  /// "Updated N min ago" for the oldest visible source; tap to refresh.
  Widget _updatedChip() {
    DateTime? oldest;
    for (final item in _visibleSources) {
      final at = sourceUpdatedAt[item.id];
      if (at != null && (oldest == null || at.isBefore(oldest))) {
        oldest = at;
      }
    }
    final busy = loading || checkingForCatalogUpdates;
    return ActionChip(
      key: const ValueKey('media-updated-chip'),
      avatar: busy
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh, size: 18),
      label: Text(
        busy && oldest == null
            ? 'Updating...'
            : formatUpdatedAgo(oldest?.toLocal(), _now()),
      ),
      tooltip: 'Check every source for new titles',
      onPressed: busy
          ? null
          : () => unawaited(_loadCatalog(forceRefresh: true)),
    );
  }

  /// The seasonal collection Home features, honouring the user's choice.
  _SeasonalCollection? get _featuredCollection {
    if (seasonalPreference == 'off') {
      return null;
    }
    if (seasonalPreference != 'auto') {
      final pinned = _seasonalCollections
          .where((item) => item.id == seasonalPreference)
          .firstOrNull;
      if (pinned != null) {
        return pinned;
      }
    }
    return activeSeasonalCollections.firstOrNull;
  }

  List<LiveTvMediaItem>? _collectionItemsCache;
  List<Object?>? _collectionItemsKey;

  /// Every non-adult title in [collection], computed once per catalog.
  List<LiveTvMediaItem> _collectionItems(_SeasonalCollection collection) {
    final key = [movies, series, collection.id];
    final previous = _collectionItemsKey;
    if (_collectionItemsCache != null &&
        previous != null &&
        identical(previous[0], key[0]) &&
        identical(previous[1], key[1]) &&
        previous[2] == key[2]) {
      return _collectionItemsCache!;
    }
    _collectionItemsKey = key;
    return _collectionItemsCache = [
      ...movies,
      ...series,
    ].where(collection.matches).toList();
  }

  List<String>? _topGenresCache;
  List<LiveTvMediaItem>? _topGenresMovies;

  /// The most common genres in the catalog, for "Shuffle by genre".
  List<String> get _topGenres {
    if (_topGenresCache != null && identical(_topGenresMovies, movies)) {
      return _topGenresCache!;
    }
    final counts = <String, int>{};
    final labels = <String, String>{};
    for (final item in [...movies, ...series]) {
      for (final genre in item.genres) {
        final key = genre.trim().toLowerCase();
        if (key.isEmpty) {
          continue;
        }
        labels.putIfAbsent(key, () => genre.trim());
        counts[key] = (counts[key] ?? 0) + 1;
      }
    }
    final ranked = counts.keys.toList()
      ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    _topGenresMovies = movies;
    return _topGenresCache = [for (final key in ranked.take(8)) labels[key]!];
  }

  /// Titles this profile has not started yet; everything when none are left.
  List<LiveTvMediaItem> _unwatchedFirst(List<LiveTvMediaItem> items) {
    final watched = {for (final entry in history) entry.mediaId};
    final unwatched = items.where((item) => !watched.contains(item.id));
    return unwatched.isEmpty ? items : unwatched.toList();
  }

  Future<void> _shuffleGenre(String genre) {
    final lower = genre.toLowerCase();
    final items = [...movies, ...series]
        .where((item) => item.genres.any((g) => g.toLowerCase() == lower))
        .toList();
    AppLog.event('media.shuffle', props: {'scope': 'genre'});
    return _shuffleCollectionItems(_unwatchedFirst(items), name: genre);
  }

  Future<void> _shuffleSeasonal(_SeasonalCollection collection) {
    final items = _collectionItems(collection);
    final moviesOnly = items.where((item) => !item.series).toList();
    AppLog.event('media.shuffle', props: {'scope': 'seasonal'});
    return _shuffleCollectionItems(
      _unwatchedFirst(moviesOnly.isEmpty ? items : moviesOnly),
      name: collection.label,
    );
  }

  void _openSeasonal(_SeasonalCollection collection) {
    setState(() {
      homeView = false;
      tab = _MediaTab.movies;
      groupFilter = 'All';
      activeCollectionId = collection.id;
    });
  }

  String get _seasonalPreferenceKey =>
      'media.seasonal_theme.${widget.profileId}';

  Future<void> _chooseSeasonalTheme() async {
    final picked = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Featured collection'),
        children: [
          for (final (value, label) in [
            ('auto', 'Automatic (by time of year)'),
            for (final item in _seasonalCollections) (item.id, item.label),
            ('off', 'Don’t feature a collection'),
          ])
            ListTile(
              key: ValueKey('seasonal-choice-$value'),
              leading: Icon(
                value == seasonalPreference
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
              ),
              title: Text(label),
              onTap: () => Navigator.of(dialogContext).pop(value),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) {
      return;
    }
    setState(() => seasonalPreference = picked);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_seasonalPreferenceKey, picked);
  }

  /// Seasonal banner and genre shuffle shown at the top of Home.
  List<Widget> _homeLeadingSections() {
    final featured = _featuredCollection;
    final genres = _topGenres;
    return [
      if (featured != null && _collectionItems(featured).isNotEmpty)
        SeasonalBanner(
          key: const ValueKey('media-seasonal-banner'),
          theme: SeasonalThemes.lookFor(featured.id, label: featured.label),
          shuffleLabel: 'Shuffle a ${featured.label.toLowerCase()} movie',
          onShuffle: () => unawaited(_shuffleSeasonal(featured)),
          onOpen: () => _openSeasonal(featured),
          onChangeTheme: () => unawaited(_chooseSeasonalTheme()),
        ),
      if (genres.isNotEmpty)
        Column(
          key: const ValueKey('media-genre-shuffle'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Shuffle by genre',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            GenreShuffleChips(
              genres: genres,
              onShuffle: (genre) => unawaited(_shuffleGenre(genre)),
            ),
          ],
        ),
      if (featured == null && seasonalPreference == 'off')
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('media-seasonal-restore'),
            onPressed: () => unawaited(_chooseSeasonalTheme()),
            icon: const Icon(Icons.auto_awesome_outlined),
            label: const Text('Feature a seasonal collection'),
          ),
        ),
    ];
  }

  List<LiveTvMediaItem>? _datedCache;
  List<LiveTvMediaItem>? _datedMovies;
  List<LiveTvMediaItem>? _datedSeries;

  /// Newest-first non-adult titles with an added date, sorted once per
  /// catalog instead of on every Home rebuild.
  List<LiveTvMediaItem> _recentlyAddedSorted() {
    if (_datedCache != null &&
        identical(_datedMovies, movies) &&
        identical(_datedSeries, series)) {
      return _datedCache!;
    }
    _datedMovies = movies;
    _datedSeries = series;
    return _datedCache =
        [...movies, ...series].where((item) => item.addedAt != null).toList()
          ..sort((a, b) => b.addedAt!.compareTo(a.addedAt!));
  }

  Widget _buildHome() {
    final rows = <MediaHomeRow>[];
    final resume = jellyfinResume.where(_jellyfinStillResumable).toList();
    // Jellyfin ids already covered by its own resume row, so the local
    // history below does not list the same title twice.
    final resumeIds = <String>{
      for (final entry in resume) ...[
        entry.itemId,
        entry.media.id,
        if (entry.seriesId != null) entry.seriesId!,
      ],
    };

    // Continue watching: Jellyfin resume points first, then local history
    // from IPTV / NAS sources (Jellyfin titles are already covered above).
    final visibleSourceIds = {for (final item in _visibleSources) item.id};
    bool adultRecent(LiveTvRecentMedia entry) => _isAdultRef(
      id: entry.mediaId,
      title: entry.title,
      sourceName: entry.sourceName,
    );
    _refreshContinueProgress();
    final localHistory = history
        .where(
          (entry) =>
              !isJellyfinSourceId(entry.sourceId) &&
              visibleSourceIds.contains(entry.sourceId),
        )
        .toList();
    final localRecent = localHistory.where((entry) => !adultRecent(entry));
    // Jellyfin titles are listed here too when this app's own synced
    // position says they are in progress but Jellyfin's resume row (which
    // applies its own thresholds) does not show them.
    final continueLocal = ContinueWatching.build(
      history,
      _continueProgress,
      include: (entry) =>
          visibleSourceIds.contains(entry.sourceId) &&
          !adultRecent(entry) &&
          !(isJellyfinSourceId(entry.sourceId) &&
              (resumeIds.contains(entry.mediaId) ||
                  _streamCoveredByIds(entry.streamUrl, resumeIds))),
    );
    MediaHomeCard recentCard(ContinueItem item) {
      final entry = item.recent;
      return MediaHomeCard(
        id: 'recent-${entry.sourceId}-${entry.mediaId}',
        title: entry.title,
        subtitle: item.detail,
        imageUrl: entry.posterUrl,
        progress: item.progress,
        badge: _sourceBadge(entry.sourceId).label,
        badgeColor: _sourceBadge(entry.sourceId).color,
        icon: item.isSeries ? Icons.tv : Icons.movie_outlined,
        onTap: () => unawaited(_resumeRecentMedia(entry)),
        onMoreAt: (anchor) => unawaited(_recentMenu(entry, anchor)),
      );
    }

    // One Continue Watching row for every source: Jellyfin resume points
    // (server-side) plus Xtream / M3U / NAS history with real progress,
    // newest first across all of them. (Jellyfin used to go first, so a long
    // Jellyfin list pushed the IPTV titles off the end of the row.)
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final continueTimeline = <(DateTime, MediaHomeCard)>[
      for (final entry in resume)
        (
          entry.userData.lastPlayed ?? epoch,
          _cardForJellyfin(entry, landscape: true),
        ),
      for (final item in continueLocal)
        (item.recent.watchedAtUtc, recentCard(item)),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    final continueCards = <MediaHomeCard>[
      for (final entry in continueTimeline) entry.$2,
    ];
    if (continueCards.isNotEmpty) {
      rows.add(
        MediaHomeRow(
          title: 'Continue Watching',
          shape: MediaHomeCardShape.landscape,
          compact: true,
          cards: continueCards,
        ),
      );
    }
    rows.add(
      MediaHomeRow(
        title: 'Next Up',
        shape: MediaHomeCardShape.landscape,
        compact: true,
        cards: [
          for (final entry in jellyfinNextUp)
            _cardForJellyfin(entry, landscape: true),
        ],
      ),
    );

    final featuredCollection = _featuredCollection;
    if (featuredCollection != null) {
      final seasonal = _collectionItems(featuredCollection);
      rows.add(
        MediaHomeRow(
          title: SeasonalThemes.lookFor(
            featuredCollection.id,
            label: featuredCollection.label,
          ).title,
          actionLabel: 'See all',
          onAction: () => _openSeasonal(featuredCollection),
          cards: [
            for (final item in _unwatchedFirst(seasonal).take(24))
              _cardForItem(item),
          ],
        ),
      );
    }

    final counts = <String, int>{};
    for (final entry in mediaItemOrigins.entries) {
      counts[entry.value.sourceId] = (counts[entry.value.sourceId] ?? 0) + 1;
    }
    rows.add(
      MediaHomeRow(
        title: 'Your Libraries',
        shape: MediaHomeCardShape.tile,
        cards: [
          for (final library in _visibleSources)
            MediaHomeCard(
              id: 'library-${library.id}',
              title: library.name,
              subtitle: [
                _sourceBadge(library.id).label,
                if (counts[library.id] != null) '${counts[library.id]} titles',
              ].join(' · '),
              badgeColor: _sourceBadge(library.id).color,
              icon: isJellyfinSourceId(library.id)
                  ? Icons.dns
                  : (_isManagedSourceId(library.id)
                        ? Icons.storage
                        : Icons.live_tv),
              onTap: () => _openLibrary(library),
            ),
          if (jellyfinAccount == null)
            MediaHomeCard(
              id: 'library-connect-jellyfin',
              title: 'Connect Jellyfin',
              subtitle: 'Add your Jellyfin libraries',
              badgeColor: MediaSourceColors.jellyfin,
              icon: Icons.add_link,
              onTap: () => unawaited(_openJellyfinConnect()),
            ),
        ],
      ),
    );

    // Recently added: Jellyfin's own list, then newest catalog titles.
    final seen = <String>{};
    final recentCards = <MediaHomeCard>[];
    for (final entry in jellyfinLatest) {
      if (seen.add(entry.media.id)) {
        recentCards.add(_cardForJellyfin(entry));
      }
    }
    final dated = _recentlyAddedSorted();
    for (final item in dated) {
      if (recentCards.length >= 24) {
        break;
      }
      if (seen.add(item.id)) {
        recentCards.add(_cardForItem(item));
      }
    }
    rows.add(MediaHomeRow(title: 'Recently Added', cards: recentCards));

    // Because you watched: Jellyfin's similar items, else a genre match
    // against the most recent local title.
    if (jellyfinSimilar.isNotEmpty && jellyfinSimilarTo != null) {
      rows.add(
        MediaHomeRow(
          title: 'Because you watched $jellyfinSimilarTo',
          cards: [for (final entry in jellyfinSimilar) _cardForJellyfin(entry)],
        ),
      );
    } else if (localRecent.isNotEmpty) {
      final last = localRecent.first;
      final pool = last.mediaType == 'series' ? series : movies;
      final seed = pool.where((item) => item.id == last.mediaId).toList();
      if (seed.isNotEmpty && seed.first.genres.isNotEmpty) {
        final genres = seed.first.genres.map((g) => g.toLowerCase()).toSet();
        final matches = pool
            .where(
              (item) =>
                  item.id != seed.first.id &&
                  item.genres.any((g) => genres.contains(g.toLowerCase())),
            )
            .take(16)
            .toList();
        rows.add(
          MediaHomeRow(
            title: 'Because you watched ${seed.first.title}',
            cards: [for (final item in matches) _cardForItem(item)],
          ),
        );
      }
    }

    void seeAll(_MediaTab next) => setState(() {
      homeView = false;
      tab = next;
      groupFilter = 'All';
    });
    rows.add(
      MediaHomeRow(
        title: 'Movies',
        actionLabel: 'See all',
        onAction: () => seeAll(_MediaTab.movies),
        cards: [for (final item in movies.take(24)) _cardForItem(item)],
      ),
    );
    rows.add(
      MediaHomeRow(
        title: 'Series',
        actionLabel: 'See all',
        onAction: () => seeAll(_MediaTab.series),
        cards: [for (final item in series.take(24)) _cardForItem(item)],
      ),
    );
    // Adult titles only ever appear here (and in the Adult tab), never in
    // the rows above, and only when the profile turned them on.
    if (showAdult) {
      final adultRecentLocal = ContinueWatching.build(
        localHistory,
        _continueProgress,
        limit: 12,
        include: adultRecent,
      );
      rows.add(
        MediaHomeRow(
          title: 'Adult',
          actionLabel: 'See all',
          onAction: () => seeAll(_MediaTab.adult),
          cards: [
            for (final entry in jellyfinAdultResume) _cardForJellyfin(entry),
            for (final item in adultRecentLocal) recentCard(item),
            for (final entry in jellyfinAdultLatest) _cardForJellyfin(entry),
            for (final item in adultItems.take(24)) _cardForItem(item),
          ],
        ),
      );
    }
    rows.add(
      MediaHomeRow(
        title: 'My List',
        cards: [
          for (final item
              in favorites
                  .where(
                    (item) => !_isAdultRef(
                      id: item.mediaId,
                      title: item.title,
                      sourceName: item.sourceName,
                    ),
                  )
                  .take(24))
            MediaHomeCard(
              id: 'fav-${item.sourceId}-${item.mediaId}',
              title: item.title,
              subtitle: item.subtitle ?? item.sourceName,
              imageUrl: item.posterUrl,
              badge: _sourceBadge(item.sourceId).label,
              badgeColor: _sourceBadge(item.sourceId).color,
              icon: item.mediaType == 'series'
                  ? Icons.tv
                  : Icons.movie_outlined,
              onTap: () => unawaited(_playLibraryItem(item)),
            ),
        ],
      ),
    );
    rows.add(
      MediaHomeRow(
        title: 'Playlists',
        shape: MediaHomeCardShape.tile,
        actionLabel: 'Manage',
        onAction: () => unawaited(_managePlaylists()),
        cards: [
          for (final playlist in playlists)
            MediaHomeCard(
              id: 'playlist-${playlist.id}',
              title: playlist.name,
              subtitle: '${playlist.items.length} items',
              icon: Icons.playlist_play,
              onTap: () => unawaited(_managePlaylists()),
            ),
        ],
      ),
    );

    // Hero: the title you were last watching on Jellyfin, else the newest
    // title that has artwork.
    MediaHomeHero? hero;
    if (resume.isNotEmpty) {
      final entry = resume.first;
      hero = MediaHomeHero(
        title: entry.isEpisode
            ? (entry.seriesName ?? entry.media.title)
            : entry.media.title,
        meta: entry.isEpisode
            ? 'S${entry.season ?? 0}E${entry.episode ?? 0} · ${entry.media.title}'
            : entry.media.year?.toString(),
        overview: entry.media.description,
        backdropUrl: entry.media.backdropUrl ?? entry.media.posterUrl,
        badge: 'CONTINUE · JELLYFIN',
        badgeColor: MediaSourceColors.jellyfin,
        playLabel: 'Resume',
        progress: entry.progress,
        onPlay: () => unawaited(_openJellyfinEntry(entry, play: true)),
        onDetails: () => unawaited(_openJellyfinEntry(entry)),
      );
    } else {
      final featured = dated.where((item) => item.backdropUrl != null).toList();
      final pick = featured.isNotEmpty
          ? featured.first
          : [
              ...movies,
              ...series,
            ].where((item) => item.backdropUrl != null).firstOrNull;
      if (pick != null) {
        final badge = mediaItemOrigins[pick] == null
            ? null
            : _sourceBadge(mediaItemOrigins[pick]!.sourceId);
        hero = MediaHomeHero(
          title: pick.title,
          meta: [
            if (pick.year != null) '${pick.year}',
            if (pick.genres.isNotEmpty) pick.genres.take(3).join(', '),
          ].join(' · '),
          overview: pick.description,
          backdropUrl: pick.backdropUrl,
          badge: badge == null ? 'FEATURED' : 'FEATURED · ${badge.label}',
          badgeColor: badge?.color,
          onPlay: () =>
              unawaited(pick.series ? _openSeries(pick) : _openMovie(pick)),
          onDetails: () => unawaited(
            pick.series ? _openSeries(pick) : _showMediaDetails(pick),
          ),
        );
      }
    }
    final leading = _homeLeadingSections();
    // The seasonal banner takes the generic "Featured" hero's place, as in
    // the redesign; a Jellyfin resume hero stays.
    if (resume.isEmpty &&
        leading.any(
          (section) => section.key == const ValueKey('media-seasonal-banner'),
        )) {
      hero = null;
    }
    return RefreshIndicator(
      onRefresh: () async {
        await _loadJellyfinHome();
      },
      child: MediaHomeView(
        hero: hero,
        rows: rows,
        leading: leading,
        emptyState: loading
            ? const SizedBox.shrink()
            : Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Nothing here yet.'),
                    const SizedBox(height: 12),
                    if (jellyfinAccount == null)
                      FilledButton.icon(
                        onPressed: () => unawaited(_openJellyfinConnect()),
                        icon: const Icon(Icons.add_link),
                        label: const Text('Connect Jellyfin'),
                      ),
                  ],
                ),
              ),
      ),
    );
  }

  /// At the Movies & Series Home with nothing to back out of.
  bool get _atMediaHome =>
      homeView && allSourcesSelected && search.text.trim().isEmpty;

  /// One Back step inside Movies & Series: clear search, else return from a
  /// library/grid to the Movies & Series Home.
  void _stepBackWithinMedia() {
    if (search.text.trim().isNotEmpty) {
      search.clear();
      return;
    }
    AppLog.debug(LogCategory.nav, 'Back to Movies & Series Home');
    _showHome();
  }

  String get _posterScalePreferenceKey =>
      'media.posterScale.v1.${widget.profileId}';

  Future<void> _loadPosterCardScalePreference() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getDouble(_posterScalePreferenceKey);
    if (value == null || !mounted) {
      return;
    }
    final clamped = value.clamp(0.75, 1.4).toDouble();
    setState(() => posterCardScale = clamped);
  }

  Future<void> _savePosterCardScalePreference(double value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_posterScalePreferenceKey, value);
  }

  Future<void> _requestExitToHome() async {
    if (!mounted) {
      return;
    }
    if (!_atMediaHome) {
      _stepBackWithinMedia();
      return;
    }
    await Navigator.of(context).maybePop();
  }

  LibrarySection get _librarySection => homeView
      ? LibrarySection.home
      : switch (tab) {
          _MediaTab.series => LibrarySection.series,
          _MediaTab.collections => LibrarySection.collections,
          _ => LibrarySection.movies,
        };

  String get _sortLabel => switch (sortMode) {
    _MediaSortMode.relevance => 'Relevance',
    _MediaSortMode.title => 'Title A-Z',
    _MediaSortMode.source => 'Source',
    _MediaSortMode.inTheaters => 'In theaters proximity',
    _MediaSortMode.recentlyAdded => 'Recently Added',
  };

  String get _genreLabel => selectedGenres.isEmpty
      ? 'All genres'
      : '${selectedGenres.length} selected';

  String get _libraryScopeLabel => allSourcesSelected
      ? 'All libraries'
      : (source?.name ?? 'Selected library');

  String get _librarySummary {
    if (loading) {
      return 'Loading your movies and series libraries...';
    }
    if (tab == _MediaTab.collections) {
      return '$_libraryScopeLabel · ${_movieCollections.length} collections in view';
    }
    return '$_libraryScopeLabel · ${visibleItems.length} titles in view';
  }

  bool get _showAlphabetRail =>
      !homeView &&
      tab != _MediaTab.collections &&
      tab != _MediaTab.adult &&
      visibleItems.isNotEmpty;

  void _refreshAlphabetMap(List<LiveTvMediaItem> items) {
    _alphabetFirstIndex.clear();
    for (var i = 0; i < items.length; i++) {
      final letter = mediaLetter(mediaSortKey(items[i].title));
      _alphabetFirstIndex.putIfAbsent(letter, () => i);
    }
    if (_alphabetFirstIndex.isEmpty) {
      _selectedAlphabetLetter = null;
      return;
    }
    if (_selectedAlphabetLetter == null ||
        !_alphabetFirstIndex.containsKey(_selectedAlphabetLetter)) {
      _selectedAlphabetLetter = _alphabetFirstIndex.keys.first;
    }
  }

  void _updateAlphabetSelectionFromScroll(List<LiveTvMediaItem> items) {
    if (!_showAlphabetRail ||
        sortMode != _MediaSortMode.title ||
        !_catalogScrollController.hasClients ||
        items.isEmpty) {
      return;
    }
    final offset = _catalogScrollController.offset.clamp(
      0.0,
      _catalogScrollController.position.maxScrollExtent,
    );
    final row = (offset / max(1.0, _alphabetTileStride)).floor();
    final index = (row * _alphabetCrossAxisCount).clamp(0, items.length - 1);
    final letter = mediaLetter(mediaSortKey(items[index].title));
    if (letter != _selectedAlphabetLetter && mounted) {
      setState(() => _selectedAlphabetLetter = letter);
    }
  }

  Future<void> _jumpToAlphabetLetter(
    String letter,
    List<LiveTvMediaItem> items,
  ) async {
    if (!_showAlphabetRail) {
      return;
    }
    if (sortMode != _MediaSortMode.title) {
      // The letters only mean something in A-Z order, so a tap on the rail
      // switches the list to A-Z first and then jumps.
      setState(() => sortMode = _MediaSortMode.title);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    if (!_catalogScrollController.hasClients) {
      return;
    }
    final first = _alphabetFirstIndex[letter];
    if (first == null) {
      return;
    }
    final row = first ~/ _alphabetCrossAxisCount;
    final target = row * _alphabetTileStride;
    setState(() => _selectedAlphabetLetter = letter);
    await _catalogScrollController.animateTo(
      target.clamp(0.0, _catalogScrollController.position.maxScrollExtent),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _chooseSort() async {
    final selected = await showModalBottomSheet<_MediaSortMode>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text(
                'Sort titles',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            for (final option in <(_MediaSortMode, String)>[
              (_MediaSortMode.relevance, 'Relevance'),
              (_MediaSortMode.title, 'Title A-Z'),
              (_MediaSortMode.source, 'Source'),
              (_MediaSortMode.inTheaters, 'In theaters proximity'),
              (_MediaSortMode.recentlyAdded, 'Recently Added'),
            ])
              ListTile(
                leading: Icon(
                  option.$1 == sortMode
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                ),
                title: Text(option.$2),
                onTap: () => Navigator.pop(ctx, option.$1),
              ),
          ],
        ),
      ),
    );
    if (selected == null || selected == sortMode) {
      return;
    }
    setState(() {
      sortMode = selected;
      _selectedAlphabetLetter = null;
    });
  }

  Future<void> _chooseGenre() async {
    final picks = Set<String>.from(selectedGenres);
    final applied = await showDialog<Set<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: const Text('Genres'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final genre in availableGenres)
                    FilterChip(
                      label: Text(genre),
                      selected: picks.contains(genre),
                      onSelected: (on) {
                        setDialog(() {
                          if (on) {
                            picks.add(genre);
                          } else {
                            picks.remove(genre);
                          }
                        });
                      },
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, <String>{}),
              child: const Text('Clear'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, picks),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (applied == null) {
      return;
    }
    setState(() {
      selectedGenres = applied;
      _selectedAlphabetLetter = null;
    });
  }

  Future<void> _chooseLibraryScope() async {
    final selected = await showModalBottomSheet<Object?>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: const Text('All libraries'),
              selected: allSourcesSelected,
              onTap: () => Navigator.pop(ctx, 'all-libraries'),
            ),
            for (final item in _visibleSources)
              ListTile(
                title: Text(item.name),
                selected: !allSourcesSelected && source?.id == item.id,
                onTap: () => Navigator.pop(ctx, item),
              ),
          ],
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    if (selected == null) {
      return;
    }
    if (selected == 'all-libraries') {
      if (!allSourcesSelected) {
        setState(() {
          allSourcesSelected = true;
          _selectedAlphabetLetter = null;
        });
        await _loadCatalog();
      }
      return;
    }
    if (selected is! LiveTvSource) {
      return;
    }
    if (!allSourcesSelected && source?.id == selected.id) {
      return;
    }
    setState(() {
      source = selected;
      allSourcesSelected = false;
      _selectedAlphabetLetter = null;
    });
    await _loadCatalog();
  }

  /// What the Kids profile sees while its title opens: never the library.
  Widget _kidsShell() {
    final failed = error.trim().isNotEmpty;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!failed) ...[
                const CircularProgressIndicator(color: Colors.white),
                const SizedBox(height: 18),
                const Text(
                  'Getting your show ready…',
                  style: TextStyle(color: Colors.white, fontSize: 22),
                ),
              ] else ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Text(
                    error,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 22),
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton(
                  autofocus: true,
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: const Text('Back', style: TextStyle(fontSize: 22)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.kidsMode) return _kidsShell();
    final items = visibleItems;
    final viewport = MediaQuery.sizeOf(context);
    final compact = viewport.width < 720;
    final showingHome = homeView && search.text.trim().isEmpty;
    final groups = <String>{'All', ...items.map((item) => item.group).nonNulls}
      ..removeWhere((value) => value.trim().isEmpty);
    final groupOptions = groups.toList()..sort();
    _refreshAlphabetMap(items);
    final collectionChips = <Widget>[
      if (showAdult)
        ChoiceChip(
          key: const ValueKey('media-tab-adult'),
          label: const Text('Adult'),
          selected: !homeView && tab == _MediaTab.adult,
          onSelected: (selected) {
            if (!selected) {
              return;
            }
            setState(() {
              homeView = false;
              tab = _MediaTab.adult;
              groupFilter = 'All';
            });
            AppLog.event('media.tab', props: {'tab': 'adult'});
          },
        ),
      ...activeSeasonalCollections.map((collection) {
        return FilterChip(
          avatar: Icon(collection.icon, size: 16),
          label: Text(collection.label),
          selected: activeCollectionId == collection.id,
          onSelected: (_) => _toggleCollection(collection.id),
        );
      }),
    ];

    final genreChips = <Widget>[
      ChoiceChip(
        key: const ValueKey('media-genre-all'),
        label: const Text('All'),
        selected:
            selectedGenres.isEmpty &&
            !myListOnly &&
            sortMode != _MediaSortMode.recentlyAdded &&
            sortMode != _MediaSortMode.inTheaters,
        onSelected: (_) => setState(() {
          selectedGenres = {};
          myListOnly = false;
          sortMode = _MediaSortMode.relevance;
        }),
      ),
      ChoiceChip(
        key: const ValueKey('media-genre-mylist'),
        avatar: const Icon(Icons.bookmark_outline, size: 16),
        label: Text(
          favorites.isEmpty ? 'My list' : 'My list (${favorites.length})',
        ),
        selected: myListOnly,
        onSelected: (_) => setState(() => myListOnly = !myListOnly),
      ),
      ChoiceChip(
        key: const ValueKey('media-genre-new'),
        label: const Text('Recently added'),
        selected: sortMode == _MediaSortMode.recentlyAdded,
        onSelected: (_) => setState(() {
          sortMode = sortMode == _MediaSortMode.recentlyAdded
              ? _MediaSortMode.relevance
              : _MediaSortMode.recentlyAdded;
        }),
      ),
      if (tab != _MediaTab.series)
        ChoiceChip(
          key: const ValueKey('media-genre-theatres'),
          label: const Text('In theatres'),
          selected: sortMode == _MediaSortMode.inTheaters,
          onSelected: (_) => setState(() {
            sortMode = sortMode == _MediaSortMode.inTheaters
                ? _MediaSortMode.relevance
                : _MediaSortMode.inTheaters;
          }),
        ),
      for (final genre in genreRail)
        FilterChip(
          key: ValueKey('media-genre-$genre'),
          label: Text(genre),
          selected: selectedGenres.contains(genre),
          onSelected: (_) => _toggleGenre(genre),
        ),
    ];

    Widget buildFilters() {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: const ValueKey('media-category-picker-trigger'),
            borderRadius: BorderRadius.circular(8),
            onTap: () => _showCategoryPicker(groupOptions),
            child: InputDecorator(
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.filter_alt_outlined),
                suffixIcon: Icon(Icons.arrow_drop_down),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Category',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    groupOptions.contains(groupFilter)
                        ? groupFilter
                        : groupOptions.first,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            key: const ValueKey('media-shuffle-filters'),
            onPressed: () => unawaited(_shuffleWithinFilters()),
            icon: const Icon(Icons.shuffle),
            label: Text(
              selectedGenres.isEmpty
                  ? 'Shuffle titles in view'
                  : 'Shuffle selected genres',
            ),
          ),
          const SizedBox(height: 12),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('Show multi-version titles only'),
            value: versionAwareOnly,
            onChanged: (value) => setState(() => versionAwareOnly = value),
          ),
          const SizedBox(height: 12),
          Text('Poster size', style: Theme.of(context).textTheme.labelLarge),
          Slider(
            value: posterCardScale,
            min: 0.75,
            max: 1.4,
            divisions: 13,
            label: '${(posterCardScale * 100).round()}%',
            onChanged: (value) {
              setState(() => posterCardScale = value);
              unawaited(_savePosterCardScalePreference(value));
            },
          ),
          const Text(
            'Smaller posters show more titles on screen.',
            style: TextStyle(fontSize: 12),
          ),
        ],
      );
    }

    Widget buildCollectionsCatalog() {
      final collections = _movieCollections;
      if (collections.isEmpty) {
        return Center(
          child: Text(
            selectedGenres.isEmpty
                ? 'No sequel collections found in this view yet.'
                : 'No sequel collections match your filters.',
          ),
        );
      }
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        itemCount: collections.length,
        itemBuilder: (context, index) {
          final collection = collections[index];
          return Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          collection.title,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      Text(
                        '${collection.items.length} films',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final item in collection.items.take(4))
                        Chip(
                          label: Text(
                            item.year == null
                                ? item.title
                                : '${item.title} (${item.year})',
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: () => unawaited(
                          _shuffleCollectionItems(
                            collection.items,
                            name: collection.title,
                          ),
                        ),
                        icon: const Icon(Icons.shuffle),
                        label: const Text('Shuffle collection'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (dialogContext) => AlertDialog(
                            title: Text(collection.title),
                            content: SizedBox(
                              width: 520,
                              child: ListView(
                                shrinkWrap: true,
                                children: [
                                  for (final item in collection.items)
                                    ListTile(
                                      leading: const Icon(Icons.movie_outlined),
                                      title: Text(item.title),
                                      subtitle: Text(
                                        item.year?.toString() ??
                                            mediaItemOrigins[item]
                                                ?.sourceName ??
                                            'Unknown year',
                                      ),
                                      onTap: () {
                                        Navigator.pop(dialogContext);
                                        unawaited(_openMovie(item));
                                      },
                                    ),
                                ],
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(dialogContext),
                                child: const Text('Close'),
                              ),
                            ],
                          ),
                        ),
                        icon: const Icon(Icons.list_alt_outlined),
                        label: const Text('Open collection'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
    }

    Widget buildCatalogGrid() {
      return LayoutBuilder(
        builder: (context, box) {
          final width = box.maxWidth;
          final scale = posterCardScale.clamp(0.75, 1.4);
          const horizontalPadding = 16.0 * 2;
          const crossSpacing = 12.0;
          const mainSpacing = 12.0;
          const minimumColumns = 2;
          const baseTileWidth = 240.0;
          final availableWidth = max(1.0, width - horizontalPadding);
          final desiredTileWidth = baseTileWidth * scale;
          final computedColumns =
              ((availableWidth + crossSpacing) /
                      (desiredTileWidth + crossSpacing))
                  .floor();
          final crossAxisCount = max(minimumColumns, computedColumns);
          _alphabetCrossAxisCount = crossAxisCount;
          const cardAspectRatio = 10 / 16;
          final gridWidth =
              availableWidth - ((crossAxisCount - 1) * crossSpacing);
          final tileWidth = max(1.0, gridWidth / crossAxisCount);
          final tileHeight = tileWidth / cardAspectRatio;
          _alphabetTileStride = tileHeight + mainSpacing;
          if (items.isEmpty) {
            return const Center(
              child: Text('No titles match the current filters.'),
            );
          }
          return GridView.builder(
            key: const ValueKey('media-grid'),
            controller: _catalogScrollController,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            itemCount: items.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 10 / 16,
            ),
            itemBuilder: (context, index) {
              final item = items[index];
              final libraryItem = _libraryItemFromMedia(item);
              final selected = focusedMediaId == item.id;
              final posterUrl = item.posterUrl?.trim();
              return Card(
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: selected
                      ? BorderSide(
                          color: Theme.of(context).colorScheme.primary,
                          width: 2,
                        )
                      : BorderSide.none,
                ),
                child: InkWell(
                  onTap: () => unawaited(_showMediaDetails(item)),
                  onLongPress: () => unawaited(_showQuickActions(item)),
                  onFocusChange: (value) {
                    if (value) {
                      setState(() => focusedMediaId = item.id);
                    }
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: posterUrl == null || posterUrl.isEmpty
                            ? const ColoredBox(
                                color: Colors.black26,
                                child: Icon(Icons.ondemand_video, size: 42),
                              )
                            : NetImage(
                                posterUrl,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const ColoredBox(
                                  color: Colors.black26,
                                  child: Icon(Icons.ondemand_video, size: 42),
                                ),
                              ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.group?.trim().isNotEmpty == true
                                  ? item.group!
                                  : (mediaItemOrigins[item]?.sourceName ??
                                        'Library title'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            if (libraryItem != null)
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  Builder(
                                    builder: (buttonContext) => IconButton(
                                      tooltip: 'More actions',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: () {
                                        final render =
                                            buttonContext.findRenderObject()
                                                as RenderBox?;
                                        final anchor = switch (render) {
                                          RenderBox box => box.localToGlobal(
                                            box.size.center(Offset.zero),
                                          ),
                                          _ => null,
                                        };
                                        unawaited(
                                          _showAnchoredItemMenu(
                                            item: libraryItem,
                                            anchor: anchor,
                                            onGoToMovieDetails: item.series
                                                ? null
                                                : () => unawaited(
                                                    _showMediaDetails(item),
                                                  ),
                                            onGoToShow: item.series
                                                ? () => unawaited(
                                                    _openSeries(item),
                                                  )
                                                : null,
                                            onGoToSeason: item.series
                                                ? () => unawaited(
                                                    _openSeries(item),
                                                  )
                                                : null,
                                            onGoToEpisode: item.series
                                                ? () => unawaited(
                                                    _openSeries(item),
                                                  )
                                                : null,
                                            onIdentify: () => unawaited(
                                              _identifyLibraryItemWithTmdb(
                                                libraryItem,
                                                reference: item,
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                      icon: const Icon(Icons.more_horiz),
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    }

    Future<void> onSectionChanged(LibrarySection section) async {
      if (section == LibrarySection.home) {
        _showHome();
        return;
      }
      setState(() {
        homeView = false;
        tab = switch (section) {
          LibrarySection.series => _MediaTab.series,
          LibrarySection.collections => _MediaTab.collections,
          _ => _MediaTab.movies,
        };
        groupFilter = 'All';
        _selectedAlphabetLetter = null;
      });
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          unawaited(_requestExitToHome());
        },
        const SingleActivator(LogicalKeyboardKey.goBack): () {
          unawaited(_requestExitToHome());
        },
        const SingleActivator(LogicalKeyboardKey.home): () {
          unawaited(_requestExitToHome());
        },
        const SingleActivator(LogicalKeyboardKey.browserHome): () {
          unawaited(_requestExitToHome());
        },
        const SingleActivator(LogicalKeyboardKey.goHome): () {
          unawaited(_requestExitToHome());
        },
        const SingleActivator(LogicalKeyboardKey.f5): () {
          if (_isTextInputFocused) {
            return;
          }
          unawaited(_loadCatalog(forceRefresh: true));
        },
        if (!AndroidTvPlatform.instance.isTv)
          const SingleActivator(LogicalKeyboardKey.enter): () {
            if (_isTextInputFocused) {
              return;
            }
            final focused = focusedMediaId;
            if (focused == null) {
              return;
            }
            final match = items.where((item) => item.id == focused).toList();
            if (match.isNotEmpty) {
              unawaited(_showMediaDetails(match.first));
            }
          },
        if (!AndroidTvPlatform.instance.isTv)
          const SingleActivator(LogicalKeyboardKey.select): () {
            if (_isTextInputFocused) {
              return;
            }
            final focused = focusedMediaId;
            if (focused == null) {
              return;
            }
            final match = items.where((item) => item.id == focused).toList();
            if (match.isNotEmpty) {
              unawaited(_showMediaDetails(match.first));
            }
          },
        const SingleActivator(LogicalKeyboardKey.slash): () {
          if (_isTextInputFocused) {
            return;
          }
          unawaited(_openSearchKeyboard());
        },
        const SingleActivator(LogicalKeyboardKey.keyV): () {
          if (_isTextInputFocused) {
            return;
          }
          unawaited(_openVoiceSearch());
        },
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
          if (_isTextInputFocused) {
            return;
          }
          searchFocus.requestFocus();
        },
      },
      child: Focus(
        autofocus: true,
        child: PopScope(
          canPop: _atMediaHome,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              _stepBackWithinMedia();
            }
          },
          child: Scaffold(
            appBar: AppBar(
              title: const Text('Movies & Series'),
              actions: [
                IconButton(
                  key: const ValueKey('media-jellyfin-settings'),
                  tooltip: jellyfinAccount == null
                      ? 'Connect Jellyfin'
                      : 'Jellyfin settings',
                  onPressed: () => unawaited(_openJellyfinConnect()),
                  icon: Icon(
                    jellyfinAccount == null ? Icons.add_link : Icons.dns,
                    color: jellyfinAccount == null
                        ? null
                        : MediaSourceColors.jellyfin,
                  ),
                ),
                IconButton(
                  tooltip: 'Sleep timer',
                  onPressed: () => unawaited(_openSleepTimer()),
                  icon: ListenableBuilder(
                    listenable: SleepMode.instance,
                    builder: (context, _) {
                      final running = SleepMode.instance.deadline != null;
                      return Icon(
                        running
                            ? Icons.timer_outlined
                            : Icons.nightlight_round_outlined,
                      );
                    },
                  ),
                ),
                IconButton(
                  tooltip: 'Playlists',
                  onPressed: _managePlaylists,
                  icon: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      const Icon(Icons.playlist_play),
                      if (playlists.isNotEmpty)
                        Positioned(
                          right: -6,
                          top: -6,
                          child: CircleAvatar(
                            radius: 8,
                            backgroundColor: _LiveTvMediaPaint.accent,
                            child: Text(
                              '${playlists.length}',
                              style: const TextStyle(fontSize: 10),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: checkingForCatalogUpdates
                      ? 'Checking for new titles...'
                      : 'Reload library',
                  onPressed: loading || checkingForCatalogUpdates
                      ? null
                      : () => unawaited(_loadCatalog(forceRefresh: true)),
                  icon: checkingForCatalogUpdates
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                ),
                PopupMenuButton<String>(
                  key: const ValueKey('media-more-menu'),
                  tooltip: 'More',
                  onSelected: (value) {
                    if (value == 'adult') {
                      unawaited(_setShowAdult(!showAdult));
                    } else if (value == 'diagnostics') {
                      unawaited(
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            settings: const RouteSettings(name: 'diagnostics'),
                            builder: (_) => const DiagnosticsScreen(),
                          ),
                        ),
                      );
                    }
                  },
                  itemBuilder: (_) => [
                    CheckedPopupMenuItem<String>(
                      key: const ValueKey('media-adult-toggle'),
                      value: 'adult',
                      checked: showAdult,
                      child: const Text('Show adult content'),
                    ),
                    const PopupMenuItem<String>(
                      value: 'diagnostics',
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.bug_report_outlined),
                        title: Text('Diagnostics & logs'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            body: SafeArea(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ExcludeFocus(
                    excluding: loading,
                    child: showingHome
                        ? Column(
                            children: [
                              _homeHeader(compact: compact, viewport: viewport),
                              Expanded(child: _buildHome()),
                            ],
                          )
                        : MediaLibraryShell(
                            section: _librarySection,
                            onSectionChanged: (section) {
                              unawaited(onSectionChanged(section));
                            },
                            searchController: search,
                            searchFocusNode: searchFocus,
                            onSearchChanged: (_) => setState(() {}),
                            libraryName: _libraryScopeLabel,
                            onChooseLibrary: () =>
                                unawaited(_chooseLibraryScope()),
                            summary: _librarySummary,
                            genreLabel: _genreLabel,
                            onChooseGenre: () => unawaited(_chooseGenre()),
                            sortLabel: _sortLabel,
                            onChooseSort: () => unawaited(_chooseSort()),
                            onShuffle: () => unawaited(
                              tab == _MediaTab.collections
                                  ? _shuffleCollectionItems(
                                      _movieCollections
                                          .expand(
                                            (collection) => collection.items,
                                          )
                                          .toList(),
                                      name: 'Collections',
                                    )
                                  : _shuffleWithinFilters(),
                            ),
                            shuffleLabel: tab == _MediaTab.collections
                                ? 'Shuffle collections'
                                : 'Shuffle all',
                            filtersOpen: filtersOpen,
                            onToggleFilters: () {
                              setState(() => filtersOpen = !filtersOpen);
                            },
                            onCloseFilters: () {
                              setState(() => filtersOpen = false);
                            },
                            filters: buildFilters(),
                            collections: collectionChips,
                            genreChips: tab == _MediaTab.collections
                                ? const []
                                : genreChips,
                            onVoiceSearch: () => unawaited(_openVoiceSearch()),
                            embedInScaffold: false,
                            alphabetRail: _showAlphabetRail
                                ? AlphabetRail(
                                    selected: _selectedAlphabetLetter,
                                    available: _alphabetFirstIndex.keys.toSet(),
                                    onJump: (letter) => unawaited(
                                      _jumpToAlphabetLetter(letter, items),
                                    ),
                                  )
                                : null,
                            // Continue Watching lives on the Home tab (a compact
                            // row), not as a bar above every grid.
                            content: tab == _MediaTab.collections
                                ? buildCollectionsCatalog()
                                : buildCatalogGrid(),
                          ),
                  ),
                  if (loading)
                    Positioned.fill(
                      child: _CatalogLoadingModal(
                        phase: catalogPhase,
                        sourceName: catalogSourceName,
                        stepsCompleted: catalogStepsCompleted,
                        stepsTotal: catalogStepsTotal,
                        moviesLoaded: catalogMoviesLoaded,
                        seriesLoaded: catalogSeriesLoaded,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CategoryPickerDialog extends StatefulWidget {
  const _CategoryPickerDialog({required this.groups, required this.maxHeight});

  final List<String> groups;
  final double maxHeight;

  @override
  State<_CategoryPickerDialog> createState() => _CategoryPickerDialogState();
}

class _CategoryPickerDialogState extends State<_CategoryPickerDialog> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _query.isEmpty
        ? widget.groups
        : widget.groups
              .where((group) => group.toLowerCase().contains(_query))
              .toList();
    return Dialog(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 420, maxHeight: widget.maxHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Category', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('category-picker-search'),
                controller: _search,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: 'Filter categories',
                  prefixIcon: const Icon(Icons.search),
                  isDense: true,
                  border: const OutlineInputBorder(),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _search.clear();
                            setState(() => _query = '');
                          },
                        ),
                ),
                onChanged: (value) =>
                    setState(() => _query = value.trim().toLowerCase()),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: filtered.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Center(child: Text('No matching categories')),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        itemCount: filtered.length,
                        itemBuilder: (context, index) {
                          final group = filtered[index];
                          return ListTile(
                            dense: true,
                            title: Text(group, overflow: TextOverflow.ellipsis),
                            onTap: () => Navigator.of(context).pop(group),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Plays a cloud DVR recording from the paired Millitop server using the
/// same player as on-demand media (seek, subtitles, resume, full screen).
/// Plays a movie or episode straight from Continue Watching: no catalog
/// load, no detail page, no Resume question. It starts at the saved position.
/// For a series, [episodes] and [episodeIndex] let the player offer
/// previous/next and roll on to the following episode.
class ContinuePlayerScreen extends StatelessWidget {
  final int profileId;
  final String title;
  final String? subtitle;
  final String streamUrl;
  final String? posterUrl;
  final List<CachedEpisode> episodes;
  final int episodeIndex;
  const ContinuePlayerScreen({
    super.key,
    required this.profileId,
    required this.title,
    required this.streamUrl,
    this.subtitle,
    this.posterUrl,
    this.episodes = const <CachedEpisode>[],
    this.episodeIndex = 0,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PlaybackPerformanceSettings>(
      future: HomePreferences()
          .playbackPerformance(profileId)
          .catchError((_) => const PlaybackPerformanceSettings()),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Scaffold(
            backgroundColor: Colors.black,
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final isSeries = episodes.isNotEmpty;
        final index = isSeries
            ? episodeIndex.clamp(0, episodes.length - 1).toInt()
            : 0;
        final next = isSeries && index + 1 < episodes.length
            ? episodes[index + 1]
            : null;
        return _MediaPlayerScreen(
          profileKey: 'profile-$profileId',
          title: title,
          subtitle: subtitle,
          streamUrl: streamUrl,
          streamUrlCandidates: playbackUrlCandidates(streamUrl),
          posterUrl: posterUrl,
          playbackPerformance: snapshot.data!,
          resumeWithoutPrompt: true,
          seriesEpisodePlayback: isSeries,
          seriesEpisodes: [
            for (final entry in episodes)
              _SeriesEpisodeEntry(
                id: entry.id,
                title: entry.title,
                streamUrl: entry.streamUrl,
                season: entry.season,
                episode: entry.episode,
                posterUrl: entry.posterUrl,
              ),
          ],
          seriesEpisodeIndex: index,
          nextEpisodeStreamUrl: next?.streamUrl,
          nextEpisodeTitle: next?.label,
        );
      },
    );
  }
}

class DvrRecordingPlayerScreen extends StatelessWidget {
  final int profileId;
  final String title;
  final String? subtitle;
  final String streamUrl;
  const DvrRecordingPlayerScreen({
    super.key,
    required this.profileId,
    required this.title,
    required this.streamUrl,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PlaybackPerformanceSettings>(
      future: HomePreferences()
          .playbackPerformance(profileId)
          .catchError((_) => const PlaybackPerformanceSettings()),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Scaffold(
            backgroundColor: Colors.black,
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return _MediaPlayerScreen(
          profileKey: 'profile-$profileId',
          title: title,
          subtitle: subtitle,
          // Browsers cannot play the raw MPEG-TS recording, so the server
          // offers an HLS remux of the same file.
          streamUrl: kIsWeb
              ? streamUrl.replaceFirst('/stream?', '/hls/index.m3u8?')
              : streamUrl,
          playbackPerformance: snapshot.data!,
        );
      },
    );
  }
}

/// Plays a file from the person's own Drive, using the short-lived link Mavae
/// fetched for them. (Unlike recordings, the address is used as it is.)
class DriveStreamPlayerScreen extends StatelessWidget {
  final int profileId;
  final String title;
  final String streamUrl;
  const DriveStreamPlayerScreen({
    super.key,
    required this.profileId,
    required this.title,
    required this.streamUrl,
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PlaybackPerformanceSettings>(
      future: HomePreferences()
          .playbackPerformance(profileId)
          .catchError((_) => const PlaybackPerformanceSettings()),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Scaffold(
            backgroundColor: Colors.black,
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return _MediaPlayerScreen(
          profileKey: 'profile-$profileId',
          title: title,
          streamUrl: streamUrl,
          playbackPerformance: snapshot.data!,
        );
      },
    );
  }
}

class _MovieQueueEntry {
  final String id;
  final String title;
  final String? subtitle;
  final String streamUrl;
  final List<String> streamUrlCandidates;
  final String? posterUrl;
  final String? description;
  final int? year;
  final List<String> genres;
  final DateTime? releaseDate;
  final DateTime? addedAt;

  const _MovieQueueEntry({
    required this.id,
    required this.title,
    this.subtitle,
    required this.streamUrl,
    this.streamUrlCandidates = const <String>[],
    this.posterUrl,
    this.description,
    this.year,
    this.genres = const [],
    this.releaseDate,
    this.addedAt,
  });
}

class _SeriesEpisodeEntry {
  final String id;
  final String title;
  final String streamUrl;
  final int season;
  final int episode;
  final String? posterUrl;
  final String? description;

  const _SeriesEpisodeEntry({
    required this.id,
    required this.title,
    required this.streamUrl,
    required this.season,
    required this.episode,
    this.posterUrl,
    this.description,
  });
}

class _ActivePlaybackMedia {
  final String id;
  final String title;
  final String? subtitle;
  final String streamUrl;
  final List<String> streamUrlCandidates;
  final String? posterUrl;
  final String? description;
  const _ActivePlaybackMedia({
    required this.id,
    required this.title,
    this.subtitle,
    required this.streamUrl,
    this.streamUrlCandidates = const <String>[],
    this.posterUrl,
    this.description,
  });
}

class _MediaPlayerScreen extends StatefulWidget {
  final String profileKey;
  final String title;
  final String? subtitle;
  final String streamUrl;
  final List<String> streamUrlCandidates;
  final String? posterUrl;
  final String? description;
  final PlaybackPerformanceSettings playbackPerformance;
  final String? nextEpisodeStreamUrl;
  final String? nextEpisodeTitle;
  final bool seriesEpisodePlayback;
  final List<_MovieQueueEntry> movieQueue;
  final int movieQueueIndex;
  final List<_SeriesEpisodeEntry> seriesEpisodes;
  final int seriesEpisodeIndex;
  final PlaylistPlaybackSession? mixedSession;
  final String? mixedSessionEntryId;
  final Future<void> Function(String streamUrl)? onAddToPlaylist;
  final Future<void> Function(String streamUrl)? onToggleFavorite;
  final bool Function(String streamUrl)? isFavoriteForStream;
  final Future<void> Function(String streamUrl)? onShowDetailsForStream;

  /// Continue Watching starts here without the "Resume or restart?" question:
  /// the person already chose by tapping the entry.
  final bool resumeWithoutPrompt;

  /// Set for Jellyfin titles: supplies the real stream URL and reports
  /// progress back to the server. [jellyfinFor] builds one for the next
  /// episode when autoplay advances.
  final JellyfinPlaybackReporter? jellyfin;
  final JellyfinPlaybackReporter? Function(String streamUrl)? jellyfinFor;

  /// Set when the picture-in-picture window is expanded: the screen takes
  /// over the player that kept running in PiP instead of opening a new one.
  final _AdoptedPlayback? adopted;
  const _MediaPlayerScreen({
    required this.profileKey,
    required this.title,
    this.subtitle,
    required this.streamUrl,
    this.streamUrlCandidates = const <String>[],
    this.posterUrl,
    this.description,
    required this.playbackPerformance,
    this.nextEpisodeStreamUrl,
    this.nextEpisodeTitle,
    this.seriesEpisodePlayback = false,
    this.movieQueue = const <_MovieQueueEntry>[],
    this.movieQueueIndex = 0,
    this.seriesEpisodes = const <_SeriesEpisodeEntry>[],
    this.seriesEpisodeIndex = 0,
    this.jellyfin,
    this.jellyfinFor,
    this.mixedSession,
    this.mixedSessionEntryId,
    this.onAddToPlaylist,
    this.onToggleFavorite,
    this.isFavoriteForStream,
    this.onShowDetailsForStream,
    this.resumeWithoutPrompt = false,
    this.adopted,
  });

  @override
  State<_MediaPlayerScreen> createState() => _MediaPlayerScreenState();
}

class _AdoptedPlayback {
  final Player player;
  final VideoController video;
  final _ActivePlaybackMedia media;
  final JellyfinPlaybackReporter? jellyfin;
  final String? mixedEntryId;
  final bool autoSeries;
  final String qualityRoute;
  final bool fullscreenOnEntry;

  const _AdoptedPlayback({
    required this.player,
    required this.video,
    required this.media,
    required this.jellyfin,
    required this.mixedEntryId,
    required this.autoSeries,
    required this.qualityRoute,
    required this.fullscreenOnEntry,
  });
}

class _MediaPlayerScreenState extends State<_MediaPlayerScreen>
    with WidgetsBindingObserver {
  final memory = VideoPlaybackMemory();
  final subtitleProviders = const SubtitleProviderService();
  late JellyfinPlaybackReporter? jellyfin = widget.jellyfin;
  Player? player;
  VideoController? video;
  Track selectedTrack = const Track();
  Tracks tracks = const Tracks();
  final subscriptions = <StreamSubscription<dynamic>>[];
  PlaybackDiagnostics? _diagnostics;
  final Stopwatch _sessionWatch = Stopwatch()..start();
  Duration duration = Duration.zero;
  Duration position = Duration.zero;
  bool playing = false;
  bool buffering = false;
  String error = '';
  String statusMessage = '';
  String playbackEngineStatus = 'GPU decode: checking...';
  Timer? playbackStatusTimer;
  Timer? controlsHideTimer;
  bool fullscreen = false;
  bool controlsVisible = true;
  void Function()? _stopFullscreenListener;
  bool _fullscreenOnEntry = false;
  List<JellyfinSubtitle> _serverSubtitles = const [];
  JellyfinSubtitle? _selectedServerSubtitle;
  // Browsers: the lines of the chosen subtitle file, drawn over the video by
  // the app itself (the browser player cannot show a subtitle file of its own).
  List<SubtitleCue> _webCues = const [];

  /// The video an automatic online subtitle lookup was already tried for.
  String? _autoSubtitleFor;
  late final String _viewingSessionKey =
      'media-player:${identityHashCode(this)}';
  bool autoplayNext = true;
  bool muted = false;
  double volume = 100;
  double preMuteVolume = 100;
  double playbackSpeed = 1.0;
  String subtitleFontFamily = 'Default';
  int seekIncrementSeconds = 10;
  String aspectMode = 'contain';
  String audioOutputProfile = 'auto';
  List<int> bookmarksMs = const <int>[];
  bool pauseHistory = false;
  bool qualityAdaptive = true;
  bool attemptedRecovery = false;
  int? resumePositionMs;
  bool showingResumePrompt = false;

  /// Where playback starts, decided by the Resume/Restart prompt before the
  /// stream opens (see _initialize). Null until asked.
  int? _chosenStartMs;

  /// Messages on the player's error stream that were not failures by
  /// themselves; a stall soon after one means the stream needs reopening.
  DateTime? _lastTransientErrorAtUtc;
  Duration _watchdogPosition = Duration.zero;
  int _watchdogStalledTicks = 0;

  /// Reopens of the current title. Unlike [recoveryAttempts] this is never
  /// reset, so a stream that keeps failing cannot restart for ever.
  int _totalRecoveries = 0;
  bool _recoveryGuardEngaged = false;
  Duration _recoveredAt = Duration.zero;
  bool creditsVisible = false;
  bool playNextPromptVisible = false;
  bool playNextPromptDismissed = false;
  int nextMoviePromptRemainingMs = const Duration(minutes: 5).inMilliseconds;
  bool nextEpisodePrompted = false;
  double? scrubPreviewMs;
  int recoveryAttempts = 0;
  bool forceCompatiblePlayback = false;
  bool attemptedCompatibleFallback = false;
  int maxBandwidthKbpsRemote = 4500;
  int maxBandwidthKbpsLocal = 18000;
  String playbackRoute = 'unknown';
  String qualityRoute = 'original';
  String transcodeReason = 'None';
  String outputEnvironment = 'Unknown';
  bool compatibilityProfileApplied = false;
  bool didAutoSelectTracks = false;
  String preferredAudioLanguage = 'en';
  String preferredSubtitleLanguage = 'en';
  bool preferSdh = false;
  bool preferForcedSubtitles = true;
  bool preferAudioDescription = false;
  bool subtitlesEnabled = true;
  bool highContrastInterface = false;
  bool reducedMotion = false;
  double subtitleFontSize = 46;
  double subtitleOpacity = 1.0;
  double subtitlePosition = 92;
  double subtitleDelaySeconds = 0.0;

  /// The timing bar is open: it stays over the picture so the effect of each
  /// nudge is seen on the subtitles at once.
  bool _subtitleAdjustOpen = false;
  Timer? _subtitleDelaySaveTimer;
  double playerTextScale = 1.0;
  Color subtitleForeground = _LiveTvMediaPaint.onSurface;
  Color subtitleBackground = _LiveTvMediaPaint.overlayStrong;
  Color subtitleOutline = _LiveTvMediaPaint.overlayStrong;
  bool spoilerSafeEpisodes = false;
  bool screenReaderHints = true;
  DateTime lastProgressWrite = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? bufferingStartedAtUtc;
  int bufferingEpisodes = 0;
  int bufferingSessionMs = 0;
  late List<_MovieQueueEntry> _movieQueue = List<_MovieQueueEntry>.from(
    widget.movieQueue,
  );
  late int _movieQueueIndex = widget.movieQueueIndex;
  late final List<_SeriesEpisodeEntry> _seriesEpisodes =
      List<_SeriesEpisodeEntry>.from(widget.seriesEpisodes);
  late int _seriesEpisodeIndex = widget.seriesEpisodeIndex;

  /// Set when a Jellyfin episode was opened on its own (Continue watching,
  /// Home, Mavae...): the player looked up the next episode itself.
  bool _autoSeries = false;
  bool _lookingUpNextEpisode = false;
  bool get _seriesMode => widget.seriesEpisodePlayback || _autoSeries;
  int? _episodeBrowseSeason;
  Future<void> _episodeTransitionChain = Future<void>.value();
  bool _episodeTransitionInProgress = false;
  int _playbackSessionId = 0;
  bool _backActionInProgress = false;
  bool _routeExitTriggered = false;
  bool _mixedExitSent = false;
  bool _globalShortcutsSuppressed = false;
  DateTime? _lastManualSeekAtUtc;
  int? _lastManualSeekTargetMs;
  String? _activeMixedEntryId;
  final FocusScopeNode _panelFocusNode = FocusScopeNode();
  late _ActivePlaybackMedia _activeMedia = _initialActiveMedia();
  bool showMovieQueuePanel = false;
  bool showSeriesEpisodesPanel = false;
  bool get _hasMixedSession =>
      widget.mixedSession != null && _activeMixedEntryId != null;
  bool get _hasMovieQueue => _movieQueue.isNotEmpty;
  bool get _hasPreviousMovieQueueItem => _hasMovieQueue && _movieQueueIndex > 0;
  bool get _hasNextMovieQueueItem =>
      _hasMovieQueue && _movieQueueIndex < _movieQueue.length - 1;
  bool get _hasSeriesEpisodes => _seriesEpisodes.isNotEmpty;
  bool get _hasPreviousSeriesEpisode =>
      _hasSeriesEpisodes && _seriesEpisodeIndex > 0;
  bool get _hasNextSeriesEpisode =>
      _hasSeriesEpisodes && _seriesEpisodeIndex < _seriesEpisodes.length - 1;
  bool get _seriesSkipControlsEnabled => _seriesMode;
  String? get _nextMovieTitle =>
      _hasNextMovieQueueItem ? _movieQueue[_movieQueueIndex + 1].title : null;
  String? get _nextSeriesEpisodeLabel => _hasNextSeriesEpisode
      ? 'S${_seriesEpisodes[_seriesEpisodeIndex + 1].season}'
            'E${_seriesEpisodes[_seriesEpisodeIndex + 1].episode}'
            ' · ${_seriesEpisodes[_seriesEpisodeIndex + 1].title}'
      : null;
  /// "S1E3 · Title" (or the movie's name) for the strip above the seek bar.
  String? get _nowPlayingLabel {
    if (_seriesMode &&
        _hasSeriesEpisodes &&
        _seriesEpisodeIndex >= 0 &&
        _seriesEpisodeIndex < _seriesEpisodes.length) {
      final current = _seriesEpisodes[_seriesEpisodeIndex];
      return 'S${current.season}E${current.episode} · ${current.title}';
    }
    final title = _activeMedia.title.trim();
    return title.isEmpty ? null : title;
  }

  /// What plays after this, whether or not autoplay is switched on.
  String? get _upNextLabel {
    if (_seriesMode && _hasNextSeriesEpisode) return _nextSeriesEpisodeLabel;
    if (_hasNextMovieQueueItem) return _nextMovieTitle;
    final next = widget.nextEpisodeTitle?.trim();
    return next == null || next.isEmpty ? null : next;
  }

  bool get _showPlayNextOverlay =>
      (((widget.nextEpisodeStreamUrl?.trim().isNotEmpty == true) ||
              (_seriesMode && _hasNextSeriesEpisode)) &&
          creditsVisible) ||
      (_hasNextMovieQueueItem && playNextPromptVisible);

  String? _mixedQueueLabel() {
    final session = widget.mixedSession;
    if (session == null || session.entries.isEmpty) {
      return null;
    }
    final entryId = _activeMixedEntryId;
    var index = session.currentIndex;
    if (entryId != null) {
      final explicit = session.entries.indexWhere(
        (entry) => entry.entryId == entryId,
      );
      if (explicit >= 0) {
        index = explicit;
      }
    }
    return '${index + 1}/${session.entries.length}';
  }

  int get _resolvedProfileId {
    final scoped = SelectedProfileScope.maybeOf(context)?.profile.id;
    if (scoped != null) {
      return scoped;
    }
    final raw = widget.profileKey.replaceFirst('profile-', '');
    return int.tryParse(raw) ?? 1;
  }

  void _exitMixed(PlaylistPlaybackExit exit) {
    if (!mounted || _mixedExitSent) {
      return;
    }
    _mixedExitSent = true;
    Navigator.of(context).pop<Object?>(exit);
  }

  _ActivePlaybackMedia _initialActiveMedia() {
    if (_seriesMode && _seriesEpisodes.isNotEmpty) {
      final entry = _seriesEpisodes[_seriesEpisodeIndex];
      return _ActivePlaybackMedia(
        id: entry.id,
        title: widget.title,
        subtitle: 'S${entry.season}E${entry.episode} · ${entry.title}',
        streamUrl: entry.streamUrl,
        streamUrlCandidates: <String>[entry.streamUrl],
        posterUrl: entry.posterUrl ?? widget.posterUrl,
        description: entry.description ?? widget.description,
      );
    }
    if (_movieQueue.isNotEmpty) {
      final entry = _movieQueue[_movieQueueIndex];
      return _ActivePlaybackMedia(
        id: entry.id,
        title: entry.title,
        subtitle: entry.subtitle,
        streamUrl: entry.streamUrl,
        streamUrlCandidates: entry.streamUrlCandidates,
        posterUrl: entry.posterUrl ?? widget.posterUrl,
        description: entry.description ?? widget.description,
      );
    }
    return _ActivePlaybackMedia(
      id: widget.streamUrl,
      title: widget.title,
      subtitle: widget.subtitle,
      streamUrl: widget.streamUrl,
      streamUrlCandidates: widget.streamUrlCandidates,
      posterUrl: widget.posterUrl,
      description: widget.description,
    );
  }

  void _syncActiveMediaFromState() {
    _activeMedia = _initialActiveMedia();
    jellyfin =
        widget.jellyfinFor?.call(_activeMedia.streamUrl) ?? widget.jellyfin;
    _episodeBrowseSeason ??= _hasSeriesEpisodes
        ? _seriesEpisodes[_seriesEpisodeIndex].season
        : null;
  }

  @override
  void initState() {
    super.initState();
    _activeMixedEntryId = widget.mixedSessionEntryId;
    if (_movieQueue.isNotEmpty) {
      _movieQueueIndex = _movieQueueIndex.clamp(0, _movieQueue.length - 1);
    } else {
      _movieQueueIndex = 0;
    }
    if (_seriesEpisodes.isNotEmpty) {
      _seriesEpisodeIndex = _seriesEpisodeIndex.clamp(
        0,
        _seriesEpisodes.length - 1,
      );
    } else {
      _seriesEpisodeIndex = 0;
    }
    _syncActiveMediaFromState();
    final adopted = widget.adopted;
    if (adopted != null) {
      _activeMedia = adopted.media;
      jellyfin = adopted.jellyfin;
      _activeMixedEntryId = adopted.mixedEntryId;
      _autoSeries = adopted.autoSeries;
      qualityRoute = adopted.qualityRoute;
    }
    FocusManager.instance.addListener(_handleGlobalFocusChanged);
    _handleGlobalFocusChanged();
    WidgetsBinding.instance.addObserver(this);
    try {
      // The viewing (screen-off) timer closes this player when it runs out.
      ViewingSessions.instance.register(
        _viewingSessionKey,
        _closeForViewingTimer,
      );
    } catch (_) {}
    if (kIsWeb) {
      _stopFullscreenListener = listenBrowserFullscreen((value) {
        if (mounted && value != fullscreen) {
          setState(() => fullscreen = value);
        }
      });
    }
    unawaited(
      currentWindowFullscreen().then((value) {
        _fullscreenOnEntry = widget.adopted?.fullscreenOnEntry ?? value;
        if (mounted && value != fullscreen) {
          setState(() => fullscreen = value);
        }
      }),
    );
    unawaited(_initialize());
  }

  @override
  void dispose() {
    _finishBufferingTelemetry(aborted: true);
    _diagnostics?.close('closed');
    _diagnostics = null;
    AppLog.event(
      'media.play',
      props: {
        'title': _activeMedia.title,
        'seconds': _sessionWatch.elapsed.inSeconds,
        'jellyfin': jellyfin != null,
        'route': qualityRoute,
        'hadError': error.isNotEmpty,
        'bufferEpisodes': bufferingEpisodes,
        'bufferMs': bufferingSessionMs,
      },
    );
    WidgetsBinding.instance.removeObserver(this);
    ViewingSessions.instance.remove(_viewingSessionKey);
    _stopFullscreenListener?.call();
    FocusManager.instance.removeListener(_handleGlobalFocusChanged);
    _panelFocusNode.dispose();
    if (fullscreen != _fullscreenOnEntry) {
      unawaited(_setFullscreen(_fullscreenOnEntry));
    }
    unawaited(_saveFinalProgress());
    playbackStatusTimer?.cancel();
    controlsHideTimer?.cancel();
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
    subscriptions.clear();
    final current = player;
    player = null;
    video = null;
    if (current != null) {
      WatchPartyService.instance.unregisterLocalPlayback(current);
    }
    unawaited(WakelockPlus.disable());
    unawaited(current?.dispose() ?? Future<void>.value());
    super.dispose();
  }

  bool get _isLikelyLiveTvStream {
    final lowerTitle = _activeMedia.title.toLowerCase();
    final lowerUrl = _activeMedia.streamUrl.toLowerCase();
    return lowerUrl.contains('/live/') ||
        lowerUrl.contains('.m3u8') ||
        lowerTitle.contains('live') ||
        lowerTitle.contains('channel');
  }

  Future<void> _emitBufferingStartTelemetry() async {
    if (bufferingStartedAtUtc != null) {
      return;
    }
    bufferingStartedAtUtc = DateTime.now().toUtc();
    bufferingEpisodes += 1;
    AppLog.event(
      'live_tv.buffer.start',
      props: {
        'title': _activeMedia.title,
        'positionMs': position.inMilliseconds,
        'liveTv': _isLikelyLiveTvStream,
        'route': qualityRoute,
        'playbackRoute': playbackRoute,
        'attempts': recoveryAttempts,
        'output': outputEnvironment,
      },
    );
  }

  void _finishBufferingTelemetry({bool aborted = false}) {
    final started = bufferingStartedAtUtc;
    if (started == null) {
      return;
    }
    bufferingStartedAtUtc = null;
    final bufferedMs = DateTime.now()
        .toUtc()
        .difference(started)
        .inMilliseconds;
    if (bufferedMs > 0) {
      bufferingSessionMs += bufferedMs;
    }
    AppLog.event(
      'live_tv.buffer.end',
      props: {
        'title': _activeMedia.title,
        'positionMs': position.inMilliseconds,
        'bufferedMs': bufferedMs,
        'aborted': aborted,
        'liveTv': _isLikelyLiveTvStream,
        'route': qualityRoute,
        'playbackRoute': playbackRoute,
        'attempts': recoveryAttempts,
        'output': outputEnvironment,
      },
    );
    if (_isLikelyLiveTvStream && bufferedMs >= 4000) {
      AppLog.warn(
        LogCategory.playback,
        'Live TV buffering spike',
        details: {
          'title': _activeMedia.title,
          'bufferedMs': bufferedMs,
          'route': qualityRoute,
          'playbackRoute': playbackRoute,
          'output': outputEnvironment,
          'positionMs': position.inMilliseconds,
        },
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      final current = player;
      if (current != null && playing) {
        unawaited(current.pause());
      }
      unawaited(_saveProgressSnapshot());
      return;
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(WakelockPlus.enable());
      if (error.isNotEmpty) {
        unawaited(
          _attemptStreamRecovery(reason: 'app_resumed', byListener: true),
        );
      }
      return;
    }
    if (state == AppLifecycleState.detached) {
      unawaited(_saveFinalProgress());
    }
  }

  Future<void> _openWithPolicy(
    Player created, {
    required bool compatibleMode,
    bool playImmediately = true,
    _ActivePlaybackMedia? media,
    JellyfinPlaybackReporter? reporter,
    Duration? startAt,
  }) async {
    final targetMedia = media ?? _activeMedia;
    final targetReporter = reporter ?? jellyfin;
    final candidates = targetReporter != null
        ? <String>[targetReporter.playUrl]
        : <String>[...targetMedia.streamUrlCandidates, targetMedia.streamUrl];
    // The native player starts at the wanted point as part of opening, so
    // there is no separate seek that a reopen could undo. Browsers load
    // first and are moved afterwards by the caller.
    final nativeStart =
        !kIsWeb && startAt != null && startAt > const Duration(seconds: 1)
        ? startAt
        : null;
    Object? lastError;
    StackTrace? lastStack;
    final watch = Stopwatch()..start();
    var attempt = 0;
    String? openedUrl;
    for (final candidate in candidates) {
      attempt++;
      try {
        final mediaUrl = WebProxy.instance.media(candidate);
        _diagnostics?.close('reopened');
        _diagnostics = PlaybackDiagnostics.attach(
          created,
          kind: targetReporter != null ? 'jellyfin' : 'vod',
          title: targetMedia.title,
          url: mediaUrl,
        );
        await created.open(
          Media(mediaUrl, start: nativeStart),
          play: playImmediately,
        );
        lastError = null;
        openedUrl = candidate;
        unawaited(_addJellyfinSubtitles(created, targetReporter));
        AppLog.info(
          LogCategory.playback,
          'Playback opened "${targetMedia.title}"',
          details: {
            'attempt': attempt,
            'candidates': candidates.length,
            'compatible': compatibleMode,
            'jellyfin': targetReporter != null,
            'ms': watch.elapsedMilliseconds,
            'startAtMs': startAt?.inMilliseconds ?? 0,
            'recoveries': _totalRecoveries,
          },
        );
        break;
      } catch (error, stack) {
        lastError = error;
        lastStack = stack;
        AppLog.warn(
          LogCategory.playback,
          'Stream candidate $attempt/${candidates.length} failed for '
          '"${targetMedia.title}"',
          error: error,
          details: {'url': candidate},
        );
      }
    }
    if (lastError != null) {
      AppLog.error(
        LogCategory.playback,
        'Could not open "${targetMedia.title}"',
        error: lastError,
        stackTrace: lastStack,
        details: {
          'candidates': candidates.length,
          'compatible': compatibleMode,
        },
      );
      throw lastError;
    }
    if (openedUrl != null) {
      final mixed = widget.mixedSession;
      final queue = _mixedQueueLabel();
      WatchPartyService.instance.registerLocalPlayback(
        created,
        WatchPartyMedia(
          kind: _seriesMode ? 'episode' : 'movie',
          title: targetMedia.title,
          subtitle: targetMedia.subtitle,
          posterUrl: targetMedia.posterUrl,
          queueLabel: queue == null
              ? (widget.movieQueue.length > 1
                    ? 'Queue ${widget.movieQueueIndex + 1}/${widget.movieQueue.length}'
                    : null)
              : '${mixed?.shuffled == true ? 'Shuffle' : 'Playlist'} $queue',
          upstreamUrl: openedUrl,
        ),
      );
    }
    if (qualityAdaptive) {
      try {
        await created.setVideoTrack(VideoTrack.auto());
      } catch (_) {}
    }
    if (compatibleMode) {
      try {
        final platform = created.platform;
        if (platform is NativePlayer) {
          await platform.setProperty('hwdec', 'no');
        }
      } catch (_) {}
      await created.setRate(1.0);
    } else {
      await created.setRate(playbackSpeed);
    }
    await created.setVolume(muted ? 0 : volume.clamp(0, 100));
  }

  Future<void> _tryCompatiblePlayback() async {
    final current = player;
    if (current == null) {
      return;
    }
    setState(() {
      statusMessage = 'Trying compatible playback profile...';
      error = '';
    });
    try {
      await _openWithPolicy(current, compatibleMode: true);
      forceCompatiblePlayback = true;
      compatibilityProfileApplied = true;
      await _rememberProvenLimitation('Manual compatible playback recovery');
      await _savePlayerPreferences();
      if (mounted) {
        setState(() {
          playbackSpeed = 1.0;
          qualityRoute = 'compatibility-constrained';
          transcodeReason = 'Compatible playback profile requested manually.';
          statusMessage = 'Compatible playback active.';
        });
      }
      await _applyBandwidthPolicy();
    } catch (e) {
      if (mounted) {
        setState(
          () => error =
              'Compatible playback could not start: ${e.toString().replaceFirst('Bad state: ', '')}',
        );
      }
    }
  }

  void _listenToPlayer(Player created) {
    subscriptions.add(
      created.stream.track.listen((value) {
        if (mounted) {
          setState(() => selectedTrack = value);
        }
      }),
    );
    subscriptions.add(
      created.stream.duration.listen((value) {
        if (mounted) {
          setState(() => duration = value);
        }
      }),
    );
    subscriptions.add(
      created.stream.position.listen((value) {
        final nowUtc = DateTime.now().toUtc();
        final recentSeek =
            _lastManualSeekAtUtc != null &&
            nowUtc.difference(_lastManualSeekAtUtc!) <
                const Duration(seconds: 2);
        final seekTargetMs = _lastManualSeekTargetMs;
        if (recentSeek &&
            seekTargetMs != null &&
            seekTargetMs > 15000 &&
            value.inMilliseconds < 2000) {
          unawaited(created.seek(Duration(milliseconds: seekTargetMs)));
          return;
        }
        if (mounted) {
          setState(() {
            position = value;
            final totalMs = duration.inMilliseconds;
            if (totalMs > 0) {
              if (_hasNextMovieQueueItem) {
                final remainingMs = max(0, totalMs - value.inMilliseconds);
                if (playNextPromptDismissed) {
                  playNextPromptVisible = false;
                } else {
                  playNextPromptVisible =
                      remainingMs <= nextMoviePromptRemainingMs;
                }
                creditsVisible = false;
              } else {
                final creditsThreshold = max(
                  0,
                  totalMs - const Duration(seconds: 45).inMilliseconds,
                );
                creditsVisible = value.inMilliseconds >= creditsThreshold;
                playNextPromptVisible = false;
              }
            } else {
              creditsVisible = false;
              playNextPromptVisible = false;
            }
          });
          _maybeAutoAdvance(value);
        }
        if (nowUtc.difference(lastProgressWrite) >=
            const Duration(seconds: 5)) {
          lastProgressWrite = nowUtc;
          unawaited(_saveProgressSnapshot());
        }
      }),
    );
    subscriptions.add(
      created.stream.playing.listen((value) {
        if (mounted) {
          setState(() => playing = value);
          _scheduleControlsAutoHide();
        }
      }),
    );
    subscriptions.add(
      created.stream.buffering.listen((value) {
        if (value) {
          unawaited(_emitBufferingStartTelemetry());
        } else {
          _finishBufferingTelemetry();
        }
        if (mounted) {
          setState(() => buffering = value);
          _scheduleControlsAutoHide();
        }
      }),
    );
    subscriptions.add(
      created.stream.volume.listen((value) {
        if (mounted) {
          setState(() {
            volume = value;
            muted = value <= 0.0001;
          });
        } else {
          volume = value;
          muted = value <= 0.0001;
        }
      }),
    );
    subscriptions.add(
      created.stream.tracks.listen((value) {
        if (mounted) {
          setState(() => tracks = value);
          if (!compatibilityProfileApplied) {
            compatibilityProfileApplied = true;
            unawaited(_applyBandwidthPolicy());
          }
          unawaited(_autoSelectCompatibleTracks());
        }
      }),
    );
    subscriptions.add(
      created.stream.error.listen((message) {
        if (kIsWeb) {
          switch (classifyWebPlayError(message)) {
            case WebPlayError.interrupted:
              // A seek or new load cut a play() short; nothing failed.
              return;
            case WebPlayError.needsUserGesture:
              // Retrying can't help: the browser waits for a tap on play.
              AppLog.info(
                LogCategory.playback,
                'Browser blocked autoplay for "${_activeMedia.title}"',
              );
              if (mounted) {
                setState(() {
                  playing = false;
                  statusMessage = 'Press play to start.';
                  controlsVisible = true;
                });
              }
              return;
            case WebPlayError.failure:
              break;
          }
        } else {
          // The native player reports every error-level log line here.
          // Most are not failures; reopening the stream for each one
          // restarted the video every few seconds.
          switch (classifyNativePlayError(message)) {
            case NativePlayError.harmless:
              AppLog.debug(
                LogCategory.playback,
                'Player notice (not a failure)',
                details: {'message': message.toString()},
              );
              return;
            case NativePlayError.transient:
              _lastTransientErrorAtUtc = DateTime.now().toUtc();
              AppLog.warn(
                LogCategory.playback,
                'Player reported a problem it may recover from during '
                '"${_activeMedia.title}"',
                error: message,
                details: {
                  'positionMs': position.inMilliseconds,
                  'playing': playing,
                  'buffering': buffering,
                  'route': qualityRoute,
                },
              );
              return;
            case NativePlayError.fatal:
              break;
          }
        }
        AppLog.error(
          LogCategory.playback,
          'Player error during "${_activeMedia.title}"',
          error: message,
          details: {
            'route': qualityRoute,
            'positionMs': position.inMilliseconds,
            'recoveries': _totalRecoveries,
          },
        );
        if (mounted) {
          setState(
            () => error =
                'Playback encountered an error. Attempting recovery with current profile...',
          );
        }
        unawaited(_attemptStreamRecovery(reason: 'player_error'));
      }),
    );
    subscriptions.add(
      created.stream.completed.listen((done) {
        if (!done) {
          return;
        }
        // A stream that fails to load also reports "completed" (notably in
        // browsers). Only move on when the video really reached its end,
        // otherwise every next episode fails the same way in a tight loop
        // and freezes the page.
        if (!_reachedEnd()) {
          AppLog.warn(
            LogCategory.playback,
            'Playback ended early for "${_activeMedia.title}"; not moving to the next item',
            details: {
              'positionMs': position.inMilliseconds,
              'durationMs': duration.inMilliseconds,
              'recoveries': _totalRecoveries,
            },
          );
          if (!kIsWeb && position > const Duration(seconds: 5)) {
            // On mobile data a dropped connection ends the stream. Pick
            // up from the same point instead of stopping with an error.
            unawaited(_attemptStreamRecovery(reason: 'ended_early'));
            return;
          }
          if (mounted) {
            setState(
              () => error =
                  'This video stopped unexpectedly. Try again, or choose another episode.',
            );
          }
          return;
        }
        unawaited(_handlePlaybackCompleted());
      }),
    );
  }

  /// Takes over a player that kept running in picture-in-picture, keeping its
  /// position, tracks and state; nothing is reopened.
  Future<void> _adoptPlayback(_AdoptedPlayback adopted) async {
    final created = adopted.player;
    try {
      await _loadPlayerPreferences();
    } catch (_) {}
    outputEnvironment = _detectOutputEnvironment();
    final state = created.state;
    duration = state.duration;
    position = state.position;
    playing = state.playing;
    buffering = state.buffering;
    tracks = state.tracks;
    selectedTrack = state.track;
    volume = state.volume;
    muted = state.volume <= 0.0001;
    playbackSpeed = state.rate;
    compatibilityProfileApplied = true;
    _listenToPlayer(created);
    try {
      await WakelockPlus.enable();
      await _applySubtitleRenderingPreferences();
    } catch (_) {}
    if (!mounted) {
      WatchPartyService.instance.unregisterLocalPlayback(created);
      await created.dispose();
      return;
    }
    await _refreshPlaybackEngineStatus(created);
    playbackStatusTimer?.cancel();
    playbackStatusTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      final current = player;
      if (current == null || !mounted) {
        return;
      }
      unawaited(_refreshPlaybackEngineStatus(current));
      _watchForStall(current);
    });
    setState(() {
      player = created;
      video = adopted.video;
    });
    _scheduleControlsAutoHide();
  }

  /// The player screen as it is now, wrapped around [current] so expanding
  /// picture-in-picture brings back this exact screen.
  Widget _restoredScreen(Player current, VideoController controller) =>
      _MediaPlayerScreen(
        profileKey: widget.profileKey,
        title: widget.title,
        subtitle: widget.subtitle,
        streamUrl: widget.streamUrl,
        streamUrlCandidates: widget.streamUrlCandidates,
        posterUrl: widget.posterUrl,
        description: widget.description,
        playbackPerformance: widget.playbackPerformance,
        nextEpisodeStreamUrl: widget.nextEpisodeStreamUrl,
        nextEpisodeTitle: widget.nextEpisodeTitle,
        seriesEpisodePlayback: widget.seriesEpisodePlayback,
        movieQueue: List<_MovieQueueEntry>.from(_movieQueue),
        movieQueueIndex: _movieQueueIndex,
        seriesEpisodes: List<_SeriesEpisodeEntry>.from(_seriesEpisodes),
        seriesEpisodeIndex: _seriesEpisodeIndex,
        jellyfin: widget.jellyfin,
        jellyfinFor: widget.jellyfinFor,
        mixedSession: widget.mixedSession,
        mixedSessionEntryId: widget.mixedSessionEntryId,
        onAddToPlaylist: widget.onAddToPlaylist,
        onToggleFavorite: widget.onToggleFavorite,
        isFavoriteForStream: widget.isFavoriteForStream,
        onShowDetailsForStream: widget.onShowDetailsForStream,
        adopted: _AdoptedPlayback(
          player: current,
          video: controller,
          media: _activeMedia,
          jellyfin: jellyfin,
          mixedEntryId: _activeMixedEntryId,
          autoSeries: _autoSeries,
          qualityRoute: qualityRoute,
          fullscreenOnEntry: _fullscreenOnEntry,
        ),
      );

  Future<void> _initialize() async {
    final adopted = widget.adopted;
    if (adopted != null) {
      await _adoptPlayback(adopted);
      return;
    }
    try {
      await _loadPlayerPreferences();
      // Another device may have moved this title on since this one last
      // synced: fetch the newest saved position first (short wait, offline
      // is fine) so resume continues from the spot you actually left.
      await ProfileSync.pullWatchState(
        _resolvedProfileId,
        timeout: const Duration(seconds: 3),
      );
      final prior = await memory.loadProgress(_activeMedia.streamUrl);
      final priorPosition = int.tryParse(prior['positionMs']?.toString() ?? '');
      // The most recently updated of this app's synced position and
      // Jellyfin's resume point wins.
      final remoteResume = jellyfin?.resumeMs ?? 0;
      final pickedResume = PlaybackProgressRules.pickResumeMs(
        localMs: priorPosition,
        localAt: SyncMerge.parseUtc(prior['updatedAtUtc']),
        remoteMs: remoteResume,
        remoteAt: jellyfin?.resumeAt,
      );
      if (pickedResume != null && pickedResume > 0) {
        resumePositionMs = pickedResume;
      }
      if (widget.resumeWithoutPrompt &&
          _chosenStartMs == null &&
          _needsResumeChoice()) {
        _chosenStartMs = resumePositionMs;
      }
      final needsResumeChoice = _needsResumeChoice();
      if (needsResumeChoice && _chosenStartMs == null) {
        // Ask Resume/Restart before the stream opens, on every platform.
        // Browsers only start playback in direct response to a tap, and on
        // phones a stream opened paused behind the prompt could be reopened
        // from the beginning, which lost the resume point.
        final choice = await _askResumeChoice(resumePositionMs!);
        _chosenStartMs = choice == 'restart' ? 0 : resumePositionMs;
        AppLog.event(
          'playback.resume_choice',
          props: {
            'title': _activeMedia.title,
            'choice': choice ?? 'dismissed',
            'resumeMs': resumePositionMs,
            'startMs': _chosenStartMs,
            'jellyfin': jellyfin != null,
            'jellyfinResumeMs': remoteResume,
            'localResumeMs': priorPosition ?? 0,
          },
        );
        if (!mounted) {
          return;
        }
      }
      MediaKit.ensureInitialized();
      final created = Player(
        configuration: playerConfigurationFor(widget.playbackPerformance),
      );
      try {
        await applyNetworkResilience(created, live: false);
      } catch (_) {}
      try {
        await applyNativePlaybackPerformance(
          created,
          widget.playbackPerformance,
        );
      } catch (error) {
        if (mounted) {
          setState(
            () => this.error =
                'Playback tuning is partially unavailable on this device: $error',
          );
        }
      }
      final controller = VideoController(
        created,
        configuration: videoControllerConfigurationFor(widget.playbackPerformance),
      );
      outputEnvironment = _detectOutputEnvironment();
      _listenToPlayer(created);
      final startMs = _chosenStartMs ?? 0;
      await _openWithPolicy(
        created,
        compatibleMode: forceCompatiblePlayback,
        startAt: Duration(milliseconds: startMs),
      );
      if (kIsWeb && startMs > 0) {
        unawaited(() async {
          await _waitUntilLoaded(created);
          if (mounted && identical(player ?? created, created)) {
            await created.seek(Duration(milliseconds: startMs));
            AppLog.info(
              LogCategory.playback,
              'Moved to the resume point for "${_activeMedia.title}"',
              details: {
                'startMs': startMs,
                'durationMs': created.state.duration.inMilliseconds,
              },
            );
          }
        }());
      }
      compatibilityProfileApplied = forceCompatiblePlayback;
      unawaited(_loadJellyfinNextEpisode());
      if (forceCompatiblePlayback) {
        qualityRoute = 'compatibility-constrained';
        transcodeReason = 'Proven device limitation for this stream host.';
      } else {
        qualityRoute = 'original';
      }
      await WakelockPlus.enable();
      await _applySubtitleRenderingPreferences();
      if (!mounted) {
        WatchPartyService.instance.unregisterLocalPlayback(created);
        await created.dispose();
        return;
      }
      await _refreshPlaybackEngineStatus(created);
      playbackStatusTimer?.cancel();
      playbackStatusTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        final current = player;
        if (current == null || !mounted) {
          return;
        }
        unawaited(_refreshPlaybackEngineStatus(current));
        _watchForStall(current);
      });
      setState(() {
        player = created;
        video = controller;
      });
      _scheduleControlsAutoHide();
    } catch (e) {
      if (!attemptedCompatibleFallback) {
        attemptedCompatibleFallback = true;
        forceCompatiblePlayback = true;
        await _rememberProvenLimitation('Automatic compatible fallback');
        await _initialize();
        return;
      }
      if (mounted) {
        final detail = e.toString().replaceFirst('Bad state: ', '');
        setState(
          () => error =
              'Playback could not start. $detail\n'
              'Reason: unsupported codec/container, network denial, or provider restrictions.\n'
              'Use "Try compatible playback" to force safe decode.',
        );
      }
    }
  }

  Future<void> _refreshPlaybackEngineStatus(Player current) async {
    final label = await playbackEngineStatusLabel(
      current,
      widget.playbackPerformance,
    );
    if (!mounted) {
      return;
    }
    setState(() => playbackEngineStatus = label);
  }

  bool _isLocalAddress(String host) {
    final lower = host.toLowerCase();
    if (lower == 'localhost' || lower == '127.0.0.1' || lower == '::1') {
      return true;
    }
    if (lower.startsWith('10.') || lower.startsWith('192.168.')) {
      return true;
    }
    final octets = lower.split('.');
    final secondOctet = octets.length > 1 ? int.tryParse(octets[1]) : null;
    if (lower.startsWith('172.') &&
        secondOctet != null &&
        secondOctet >= 16 &&
        secondOctet <= 31) {
      return true;
    }
    return false;
  }

  String get _effectiveStreamUrl => jellyfin?.playUrl ?? _activeMedia.streamUrl;

  /// Loads the subtitles Jellyfin has for this title. Native players get
  /// the files beside the video added as tracks (the direct stream already
  /// carries the embedded ones); browsers play an HLS stream with no
  /// subtitles, so there every text subtitle is offered as a WebVTT file.
  /// All of them are listed in the subtitle picker either way.
  Future<void> _addJellyfinSubtitles(
    Player target,
    JellyfinPlaybackReporter? reporter,
  ) async {
    if (reporter == null) {
      if (mounted && _serverSubtitles.isNotEmpty) {
        setState(() {
          _serverSubtitles = const [];
          _selectedServerSubtitle = null;
        });
      }
      unawaited(_autoOnlineSubtitles(target));
      return;
    }
    try {
      final subtitles = await reporter.subtitleFiles();
      // The first open happens before the player is stored; later ones must
      // still be the current player (not one already replaced).
      if (player != null && !identical(player, target)) {
        return;
      }
      if (mounted) {
        setState(() {
          _serverSubtitles = subtitles;
          _selectedServerSubtitle = null;
        });
      }
      if (subtitles.isEmpty) return;
      final platform = target.platform;
      if (platform is NativePlayer) {
        for (final subtitle in subtitles.where((s) => s.isExternal)) {
          try {
            // `command` exists only in the desktop/mobile player; the web
            // build's stand-in lacks it, so call it dynamically.
            await (platform as dynamic).command(<String>[
              'sub-add',
              subtitle.url,
              'auto',
              subtitle.title,
              subtitle.language ?? '',
            ]);
          } catch (error) {
            // Still reachable from the subtitle picker, which loads the
            // file directly.
            AppLog.warn(
              LogCategory.playback,
              'Jellyfin subtitle file could not be added as a track',
              error: error,
              details: {'title': subtitle.title},
            );
          }
        }
        // Re-apply the viewer's subtitle preference now that more tracks exist.
        await Future<void>.delayed(const Duration(milliseconds: 600));
        if (mounted && identical(player, target) && subtitlesEnabled) {
          await _selectSubtitleByPolicy();
        }
        return;
      }
      if (subtitlesEnabled) {
        final choice = _serverSubtitleByPolicy(subtitles);
        if (choice != null) {
          await _loadServerSubtitle(target, choice);
        }
      }
    } catch (error) {
      AppLog.warn(
        LogCategory.playback,
        'Jellyfin subtitle files could not be added',
        error: error,
      );
    }
  }

  /// Subtitles from Jellyfin that the player's own track list doesn't
  /// already show (on native players those are only files mpv failed to add).
  List<JellyfinSubtitle> get _pickableServerSubtitles {
    if (kIsWeb) return _serverSubtitles;
    final listed = {
      for (final track in _realSubtitles)
        (track.title ?? '').trim().toLowerCase(),
    };
    return [
      for (final subtitle in _serverSubtitles)
        if (subtitle.isExternal &&
            !listed.contains(subtitle.title.trim().toLowerCase()))
          subtitle,
    ];
  }

  JellyfinSubtitle? _serverSubtitleByPolicy(List<JellyfinSubtitle> options) {
    if (options.isEmpty) return null;
    final preferred = preferredSubtitleLanguage.toLowerCase();
    bool matchesLanguage(JellyfinSubtitle s) =>
        (s.language ?? '').toLowerCase().contains(preferred);
    bool isSdh(JellyfinSubtitle s) {
      final lower = s.title.toLowerCase();
      return lower.contains('sdh') ||
          lower.contains('cc') ||
          lower.contains('closed caption');
    }

    JellyfinSubtitle? first(bool Function(JellyfinSubtitle) test) {
      for (final option in options) {
        if (test(option)) return option;
      }
      return null;
    }

    JellyfinSubtitle? chosen;
    if (preferForcedSubtitles) chosen = first((s) => s.isForced);
    if (chosen == null && preferSdh) chosen = first(isSdh);
    chosen ??= first((s) => s.isDefault && matchesLanguage(s));
    chosen ??= first(matchesLanguage);
    return chosen ?? options.first;
  }

  /// Loads one Jellyfin subtitle file straight into the player and shows it.
  Future<void> _loadServerSubtitle(
    Player target,
    JellyfinSubtitle subtitle,
  ) async {
    if (kIsWeb) {
      final routed = await WebProxy.instance.route(Uri.parse(subtitle.vttUrl));
      final response = await http
          .get(routed.uri, headers: routed.headers)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw StateError('Subtitles returned HTTP ${response.statusCode}');
      }
      final cues = parseSubtitleCues(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (cues.isEmpty) {
        throw StateError('Subtitle file had no readable lines');
      }
      if (mounted) {
        setState(() {
          _webCues = cues;
          _selectedServerSubtitle = subtitle;
          subtitlesEnabled = true;
          statusMessage = 'Subtitles: ${subtitle.title}';
        });
      }
      return;
    }
    final url = subtitle.url;
    await target.setSubtitleTrack(
      SubtitleTrack.uri(
        url,
        title: subtitle.title,
        language: subtitle.language,
      ),
    );
    if (mounted) {
      setState(() {
        _selectedServerSubtitle = subtitle;
        statusMessage = 'Subtitles: ${subtitle.title}';
      });
    }
  }

  /// Subtitle lines for the web app, drawn over the picture.
  Widget _webSubtitleOverlay() {
    if (!kIsWeb || _webCues.isEmpty || !subtitlesEnabled) {
      return const SizedBox.shrink();
    }
    final shifted = position - Duration(milliseconds: (subtitleDelaySeconds * 1000).round());
    final text = subtitleTextAt(_webCues, shifted);
    if (text == null) {
      return const SizedBox.shrink();
    }
    final height = MediaQuery.sizeOf(context).height;
    final bottom = (height * (100 - subtitlePosition) / 100).clamp(24.0, height / 2);
    return IgnorePointer(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, bottom),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: subtitleBackground.withValues(alpha: 0.55 * subtitleOpacity),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: subtitleForeground.withValues(alpha: subtitleOpacity),
                fontSize: (subtitleFontSize * 0.55).clamp(16.0, 40.0),
                fontWeight: FontWeight.w600,
                height: 1.25,
                shadows: const [Shadow(blurRadius: 3, color: Colors.black)],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _streamHost() {
    final uri = Uri.tryParse(_effectiveStreamUrl);
    return uri?.host.toLowerCase() ?? '';
  }

  int _maxBandwidthKbpsForCurrentRoute() {
    final uri = Uri.tryParse(_effectiveStreamUrl);
    final host = uri?.host ?? '';
    final local = host.isNotEmpty && _isLocalAddress(host);
    playbackRoute = local ? 'local-network' : 'remote-streaming';
    return local ? maxBandwidthKbpsLocal : maxBandwidthKbpsRemote;
  }

  String _detectOutputEnvironment() {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return fullscreen
          ? 'Android fullscreen output'
          : 'Android embedded output';
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return 'iOS output';
    }
    if (defaultTargetPlatform == TargetPlatform.windows) {
      return fullscreen
          ? 'Windows fullscreen output'
          : 'Windows windowed output';
    }
    if (defaultTargetPlatform == TargetPlatform.linux) {
      return fullscreen ? 'Linux fullscreen output' : 'Linux windowed output';
    }
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      return fullscreen ? 'macOS fullscreen output' : 'macOS windowed output';
    }
    return 'Generic output';
  }

  String _promisedSubtitleFormats() {
    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS) {
      return 'SRT, ASS/SSA, WebVTT (backend/decoder dependent)';
    }
    if (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS) {
      return 'SRT, WebVTT (ASS/SSA depends on decoder build)';
    }
    return 'SRT, WebVTT';
  }

  Future<void> _rememberProvenLimitation(String reason) async {
    final prefs = await memory.loadPrefs(widget.profileKey);
    final host = _streamHost();
    if (host.isEmpty) {
      return;
    }
    final prior = prefs['provenCompatibleHosts'];
    final values = <String>{
      if (prior is List)
        ...prior
            .map((item) => item.toString().trim())
            .where((item) => item.isNotEmpty),
      host,
    };
    prefs['provenCompatibleHosts'] = values.toList();
    prefs['lastCompatibilityReason'] = reason;
    await memory.savePrefs(widget.profileKey, prefs);
  }

  static const _languageNames = {
    'en': 'English',
    'eng': 'English',
    'es': 'Spanish',
    'spa': 'Spanish',
    'fr': 'French',
    'fra': 'French',
    'fre': 'French',
    'de': 'German',
    'ger': 'German',
    'deu': 'German',
    'it': 'Italian',
    'ita': 'Italian',
    'pt': 'Portuguese',
    'por': 'Portuguese',
    'pt-br': 'Portuguese (Brazil)',
    'ru': 'Russian',
    'rus': 'Russian',
    'ar': 'Arabic',
    'ara': 'Arabic',
    'zh': 'Chinese',
    'chi': 'Chinese',
    'zho': 'Chinese',
    'ja': 'Japanese',
    'jpn': 'Japanese',
    'ko': 'Korean',
    'kor': 'Korean',
    'hi': 'Hindi',
    'hin': 'Hindi',
    'nl': 'Dutch',
    'dut': 'Dutch',
    'nld': 'Dutch',
    'pl': 'Polish',
    'pol': 'Polish',
    'tr': 'Turkish',
    'tur': 'Turkish',
    'sv': 'Swedish',
    'swe': 'Swedish',
    'no': 'Norwegian',
    'nor': 'Norwegian',
    'nob': 'Norwegian',
    'da': 'Danish',
    'dan': 'Danish',
    'fi': 'Finnish',
    'fin': 'Finnish',
    'el': 'Greek',
    'gre': 'Greek',
    'ell': 'Greek',
    'he': 'Hebrew',
    'heb': 'Hebrew',
    'vi': 'Vietnamese',
    'vie': 'Vietnamese',
    'th': 'Thai',
    'tha': 'Thai',
    'id': 'Indonesian',
    'ind': 'Indonesian',
    'ro': 'Romanian',
    'rum': 'Romanian',
    'ron': 'Romanian',
    'hu': 'Hungarian',
    'hun': 'Hungarian',
    'cs': 'Czech',
    'cze': 'Czech',
    'ces': 'Czech',
    'uk': 'Ukrainian',
    'ukr': 'Ukrainian',
    'tl': 'Filipino',
    'fil': 'Filipino',
    'ht': 'Haitian Creole',
    'hat': 'Haitian Creole',
  };

  String _langLabel(String? value) {
    final code = (value ?? '').trim().toLowerCase();
    if (code.isEmpty || code == 'und' || code == 'unknown' || code == 'mis') {
      return 'Unknown';
    }
    final known =
        _languageNames[code] ??
        _languageNames[code.split(RegExp(r'[-_]')).first];
    if (known != null) return known;
    // Some files already spell it out ("English", "english (sdh)").
    if (code.length > 3) {
      return code[0].toUpperCase() + code.substring(1);
    }
    return code.toUpperCase();
  }

  /// Real subtitle tracks only. The player also lists two built-in entries
  /// ("auto" and "no") that have no name or language; showing or choosing
  /// them is what produced "Unknown" and subtitles that never appeared.
  List<SubtitleTrack> get _realSubtitles => tracks.subtitle
      .where((track) => track.id != 'auto' && track.id != 'no')
      .toList();

  String _subtitleTrackTitle(SubtitleTrack track, int index) {
    final title = (track.title ?? '').trim();
    final lower = title.toLowerCase();
    if (title.isNotEmpty &&
        !lower.contains('unnamed subtitle') &&
        lower != 'subtitle' &&
        lower != 'track') {
      return title;
    }
    final language = _langLabel(track.language);
    final kind = _trackKindLabel(title);
    final name = language == 'Unknown' ? 'Subtitles' : language;
    if (kind == 'Standard') {
      return language == 'Unknown' ? '$name ${index + 1}' : name;
    }
    return '$name ($kind)';
  }

  String _movieQueueMetadata(_MovieQueueEntry entry) {
    final parts = <String>[];
    if (entry.year != null) {
      parts.add('${entry.year}');
    } else if (entry.releaseDate != null) {
      parts.add('${entry.releaseDate!.year}');
    }
    if (entry.genres.isNotEmpty) {
      parts.add(entry.genres.take(2).join(' · '));
    }
    if (entry.subtitle != null && entry.subtitle!.trim().isNotEmpty) {
      parts.add(entry.subtitle!.trim());
    }
    if (parts.isEmpty) {
      return 'Metadata not available';
    }
    return parts.join(' • ');
  }

  String _currentTopMetaLine() {
    if (_seriesMode && _hasSeriesEpisodes) {
      final entry = _seriesEpisodes[_seriesEpisodeIndex];
      return 'S${entry.season}E${entry.episode} · ${entry.title}';
    }
    if (_movieQueue.isNotEmpty) {
      return _movieQueueMetadata(_movieQueue[_movieQueueIndex]);
    }
    return _activeMedia.subtitle?.trim().isNotEmpty == true
        ? _activeMedia.subtitle!.trim()
        : 'Now playing';
  }

  String? _currentTopDescription() {
    if (_seriesMode && _hasSeriesEpisodes) {
      return _seriesEpisodes[_seriesEpisodeIndex].description;
    }
    if (_movieQueue.isNotEmpty) {
      return _movieQueue[_movieQueueIndex].description;
    }
    return _activeMedia.description;
  }

  String? _currentTopPosterUrl() {
    if (_seriesMode && _hasSeriesEpisodes) {
      return _seriesEpisodes[_seriesEpisodeIndex].posterUrl;
    }
    if (_movieQueue.isNotEmpty) {
      return _movieQueue[_movieQueueIndex].posterUrl;
    }
    return _activeMedia.posterUrl;
  }

  bool get _canManageCurrentLibraryItem =>
      widget.onAddToPlaylist != null || widget.onToggleFavorite != null;

  bool get _currentIsFavorite =>
      widget.isFavoriteForStream?.call(_activeMedia.streamUrl) ?? false;

  Future<void> _toggleCurrentFavorite() async {
    final action = widget.onToggleFavorite;
    if (action == null) {
      return;
    }
    await action(_activeMedia.streamUrl);
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _addCurrentToPlaylist() async {
    final action = widget.onAddToPlaylist;
    if (action == null) {
      return;
    }
    await action(_activeMedia.streamUrl);
    if (mounted) {
      setState(() => statusMessage = 'Added to playlist.');
    } else {
      statusMessage = 'Added to playlist.';
    }
  }

  String _trackKindLabel(String title) {
    final lower = title.toLowerCase();
    final flags = <String>[];
    if (lower.contains('forced')) {
      flags.add('Forced');
    }
    if (lower.contains('sdh') ||
        lower.contains('cc') ||
        lower.contains('closed caption')) {
      flags.add('SDH/CC');
    }
    if (lower.contains('commentary')) {
      flags.add('Commentary');
    }
    if (lower.contains('descriptive') || lower.contains('audio description')) {
      flags.add('Audio description');
    }
    if (flags.isEmpty) {
      return 'Standard';
    }
    return flags.join(' · ');
  }

  String _toMpvHex(Color color, {double opacity = 1.0}) {
    final a = (opacity.clamp(0.0, 1.0) * 255).round().clamp(0, 255);
    final r = color.red;
    final g = color.green;
    final b = color.blue;
    String hex(int value) => value.toRadixString(16).padLeft(2, '0');
    return '#${hex(r)}${hex(g)}${hex(b)}${hex(a)}';
  }

  Future<void> _applySubtitleRenderingPreferences() async {
    final current = player;
    if (current == null) {
      return;
    }
    final platform = current.platform;
    if (platform is! NativePlayer) {
      return;
    }
    try {
      await platform.setProperty(
        'sub-font-size',
        subtitleFontSize.toStringAsFixed(0),
      );
      await platform.setProperty(
        'sub-font',
        subtitleFontFamily == 'Default' ? '' : subtitleFontFamily,
      );
      await platform.setProperty(
        'sub-color',
        _toMpvHex(subtitleForeground, opacity: subtitleOpacity),
      );
      await platform.setProperty(
        'sub-back-color',
        _toMpvHex(subtitleBackground, opacity: subtitleOpacity),
      );
      await platform.setProperty(
        'sub-border-color',
        _toMpvHex(subtitleOutline, opacity: subtitleOpacity),
      );
      await platform.setProperty(
        'sub-pos',
        subtitlePosition.toStringAsFixed(0),
      );
      await platform.setProperty(
        'sub-delay',
        subtitleDelaySeconds.toStringAsFixed(2),
      );
      await platform.setProperty(
        'sub-shadow-offset',
        reducedMotion ? '0' : '1',
      );
      await platform.setProperty('sub-ass-override', 'force');
    } catch (_) {}
  }

  /// Moves the subtitles earlier (negative) or later (positive) right now,
  /// in 0.05 s steps, and remembers the choice for the next video.
  Future<void> _setSubtitleDelay(double value) async {
    final next = (value.clamp(-30.0, 30.0) * 20).round() / 20;
    if (mounted) setState(() => subtitleDelaySeconds = next);
    final platform = player?.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty('sub-delay', next.toStringAsFixed(2));
      } catch (_) {}
    }
    _subtitleDelaySaveTimer?.cancel();
    _subtitleDelaySaveTimer = Timer(
      const Duration(milliseconds: 700),
      () => unawaited(_savePlayerPreferences()),
    );
  }

  void _openSubtitleAdjust() {
    if (!mounted) return;
    setState(() => _subtitleAdjustOpen = true);
  }

  /// A small panel at the top of the picture, outside the usual controls, so
  /// it does not hide while the subtitles are playing underneath it.
  Widget _subtitleAdjustPanel() {
    final value = subtitleDelaySeconds;
    final state = value == 0
        ? 'In sync'
        : value > 0
        ? 'Subtitles ${value.abs().toStringAsFixed(2)} s later'
        : 'Subtitles ${value.abs().toStringAsFixed(2)} s earlier';
    Widget step(String label, double delta) => OutlinedButton(
      onPressed: () => unawaited(_setSubtitleDelay(subtitleDelaySeconds + delta)),
      child: Text(label),
    );
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
        child: Material(
          color: Colors.black.withAlpha(215),
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Subtitle timing',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Text(
                        state,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    autofocus: true,
                    value: value.clamp(-10.0, 10.0),
                    min: -10,
                    max: 10,
                    divisions: 400,
                    onChanged: (v) => unawaited(_setSubtitleDelay(v)),
                  ),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      step('−1 s', -1),
                      step('−0.5', -0.5),
                      step('−0.1', -0.1),
                      step('+0.1', 0.1),
                      step('+0.5', 0.5),
                      step('+1 s', 1),
                      TextButton(
                        onPressed: () => unawaited(_setSubtitleDelay(0)),
                        child: const Text('Reset'),
                      ),
                      FilledButton(
                        onPressed: () =>
                            setState(() => _subtitleAdjustOpen = false),
                        child: const Text('Done'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _toggleSubtitles(bool value) async {
    final current = player;
    if (current == null) {
      return;
    }
    if (kIsWeb && !value && mounted) {
      setState(() => _webCues = const []);
    }
    try {
      if (!value) {
        await current.setSubtitleTrack(SubtitleTrack.no());
      } else if (_realSubtitles.isNotEmpty) {
        await _selectSubtitleByPolicy();
      }
      if (mounted) {
        setState(() => subtitlesEnabled = value);
      } else {
        subtitlesEnabled = value;
      }
      await _savePlayerPreferences();
    } catch (_) {
      if (mounted) {
        setState(() {
          error = 'Subtitles could not be changed for this stream.';
        });
      }
    }
  }

  Future<void> _applyBandwidthPolicy() async {
    final current = player;
    if (current == null || tracks.video.isEmpty) {
      return;
    }
    final limitKbps = _maxBandwidthKbpsForCurrentRoute();
    if (!qualityAdaptive) {
      qualityRoute = 'manual';
      return;
    }
    VideoTrack? best;
    var bestScore = -1;
    final widthPattern = RegExp(r'(\d{3,4})p', caseSensitive: false);
    final kbpsPattern = RegExp(r'(\d{3,6})\s?kbps', caseSensitive: false);
    for (final track in tracks.video) {
      final label = '${track.title ?? ''} ${track.language ?? ''}'
          .toLowerCase();
      final width = int.tryParse(
        widthPattern.firstMatch(label)?.group(1) ?? '',
      );
      final kbps = int.tryParse(kbpsPattern.firstMatch(label)?.group(1) ?? '');
      final score = kbps ?? ((width ?? 0) * 8);
      if (score <= limitKbps && score > bestScore) {
        bestScore = score;
        best = track;
      }
    }
    if (best != null) {
      await current.setVideoTrack(best);
      qualityRoute = best == selectedTrack.video
          ? 'original'
          : 'compatibility-constrained';
      if (qualityRoute == 'compatibility-constrained') {
        transcodeReason =
            'Bandwidth policy ($playbackRoute <= ${limitKbps}kbps) selected a lower compatible quality.';
      }
    } else {
      qualityRoute = 'original';
      transcodeReason = 'No constrained profile matched; original stream used.';
    }
  }

  Future<void> _autoSelectCompatibleTracks() async {
    if (didAutoSelectTracks) {
      return;
    }
    didAutoSelectTracks = true;
    await _selectAudioByPolicy();
    if (subtitlesEnabled) {
      await _selectSubtitleByPolicy();
    }
  }

  Future<void> _selectAudioByPolicy() async {
    final current = player;
    if (current == null || tracks.audio.isEmpty) {
      return;
    }
    final byLanguage = tracks.audio.where((track) {
      final lang = (track.language ?? '').toLowerCase();
      return lang.contains(preferredAudioLanguage.toLowerCase());
    }).toList();
    AudioTrack chosen = byLanguage.isNotEmpty
        ? byLanguage.first
        : tracks.audio.first;
    if (preferAudioDescription) {
      for (final track in byLanguage.isNotEmpty ? byLanguage : tracks.audio) {
        if (_trackKindLabel(
          track.title ?? '',
        ).toLowerCase().contains('audio description')) {
          chosen = track;
          break;
        }
      }
    }
    await current.setAudioTrack(chosen);
    if (mounted) {
      setState(
        () => statusMessage =
            'Audio selected: ${_langLabel(chosen.language)} · ${_trackKindLabel(chosen.title ?? '')}',
      );
    }
  }

  Future<void> _selectSubtitleByPolicy() async {
    final current = player;
    if (current == null || _realSubtitles.isEmpty) {
      return;
    }
    SubtitleTrack? forced;
    SubtitleTrack? sdh;
    SubtitleTrack? language;
    for (final track in _realSubtitles) {
      final title = track.title ?? '';
      final lower = title.toLowerCase();
      final lang = (track.language ?? '').toLowerCase();
      if (forced == null && lower.contains('forced')) {
        forced = track;
      }
      if (sdh == null &&
          (lower.contains('sdh') ||
              lower.contains('cc') ||
              lower.contains('closed caption'))) {
        sdh = track;
      }
      if (language == null &&
          lang.contains(preferredSubtitleLanguage.toLowerCase())) {
        language = track;
      }
    }
    SubtitleTrack? chosen;
    if (preferForcedSubtitles) {
      chosen = forced;
    }
    if (chosen == null && preferSdh) {
      chosen = sdh;
    }
    chosen ??= language;
    if (chosen == null) {
      chosen = _realSubtitles.first;
      if (mounted) {
        setState(
          () => statusMessage =
              'No subtitle matched your policy; safe default selected.',
        );
      }
    }
    final chosenTrack = chosen;
    await current.setSubtitleTrack(chosenTrack);
    if (mounted) {
      setState(
        () => statusMessage =
            'Subtitles: ${_subtitleTrackTitle(chosenTrack, _realSubtitles.indexOf(chosenTrack))}',
      );
    }
  }

  Future<void> _loadPlayerPreferences() async {
    final prefs = await memory.loadPrefs(widget.profileKey);
    final profileId = int.tryParse(
      widget.profileKey.replaceFirst('profile-', ''),
    );
    Map<String, dynamic> defaults = const {};
    if (profileId != null) {
      try {
        defaults = await HomePreferences().liveTvPlayerDefaults(profileId);
      } catch (_) {}
    }
    seekIncrementSeconds =
        int.tryParse(prefs['seekIncrementSeconds']?.toString() ?? '') ?? 10;
    if (seekIncrementSeconds < 5) {
      seekIncrementSeconds = 5;
    }
    if (seekIncrementSeconds > 60) {
      seekIncrementSeconds = 60;
    }
    autoplayNext = prefs['autoplayNext'] != false;
    qualityAdaptive = prefs['qualityAdaptive'] != false;
    pauseHistory = prefs['pauseHistory'] == true;
    aspectMode = prefs['aspectMode']?.toString() ?? 'contain';
    audioOutputProfile = prefs['audioOutputProfile']?.toString() ?? 'auto';
    preferredAudioLanguage =
        prefs['preferredAudioLanguage']?.toString() ?? 'en';
    preferredSubtitleLanguage =
        prefs['preferredSubtitleLanguage']?.toString() ?? 'en';
    preferSdh = prefs['preferSdh'] == true;
    preferForcedSubtitles = prefs['preferForcedSubtitles'] != false;
    preferAudioDescription = prefs['preferAudioDescription'] == true;
    subtitlesEnabled = prefs['subtitlesEnabled'] != false;
    highContrastInterface = prefs['highContrastInterface'] == true;
    reducedMotion = prefs['reducedMotion'] == true;
    spoilerSafeEpisodes = prefs['spoilerSafeEpisodes'] == true;
    screenReaderHints = prefs['screenReaderHints'] != false;
    subtitleFontSize =
        double.tryParse(prefs['subtitleFontSize']?.toString() ?? '') ?? 46;
    subtitleOpacity =
        double.tryParse(prefs['subtitleOpacity']?.toString() ?? '') ?? 1.0;
    subtitlePosition =
        double.tryParse(prefs['subtitlePosition']?.toString() ?? '') ?? 92;
    subtitleDelaySeconds =
        double.tryParse(prefs['subtitleDelaySeconds']?.toString() ?? '') ?? 0.0;
    subtitleFontFamily =
        prefs['subtitleFontFamily']?.toString().trim().isNotEmpty == true
        ? prefs['subtitleFontFamily'].toString().trim()
        : 'Default';
    playerTextScale =
        double.tryParse(prefs['playerTextScale']?.toString() ?? '') ?? 1.0;
    subtitleForeground = Color(
      int.tryParse(prefs['subtitleForeground']?.toString() ?? '') ??
          _LiveTvMediaPaint.onSurface.value,
    );
    subtitleBackground = Color(
      int.tryParse(prefs['subtitleBackground']?.toString() ?? '') ??
          _LiveTvMediaPaint.overlayStrong.value,
    );
    subtitleOutline = Color(
      int.tryParse(prefs['subtitleOutline']?.toString() ?? '') ??
          _LiveTvMediaPaint.overlayStrong.value,
    );
    maxBandwidthKbpsRemote =
        int.tryParse(prefs['maxBandwidthKbpsRemote']?.toString() ?? '') ?? 4500;
    maxBandwidthKbpsLocal =
        int.tryParse(prefs['maxBandwidthKbpsLocal']?.toString() ?? '') ?? 18000;
    final defaultRemote = int.tryParse(
      defaults['maxBandwidthKbpsRemote']?.toString() ?? '',
    );
    final defaultLocal = int.tryParse(
      defaults['maxBandwidthKbpsLocal']?.toString() ?? '',
    );
    if (defaultRemote != null && defaultRemote >= 1200) {
      maxBandwidthKbpsRemote = defaultRemote;
    }
    if (defaultLocal != null && defaultLocal >= maxBandwidthKbpsRemote) {
      maxBandwidthKbpsLocal = defaultLocal;
    }
    final defaultFont = defaults['subtitleFontFamily']?.toString().trim() ?? '';
    if (defaultFont.isNotEmpty) {
      subtitleFontFamily = defaultFont;
    }
    final defaultFontSize = double.tryParse(
      defaults['subtitleFontSize']?.toString() ?? '',
    );
    if (defaultFontSize != null &&
        defaultFontSize >= 26 &&
        defaultFontSize <= 82) {
      subtitleFontSize = defaultFontSize;
    }
    final defaultOffset = double.tryParse(
      defaults['subtitleDelaySeconds']?.toString() ?? '',
    );
    if (defaultOffset != null && defaultOffset >= -10 && defaultOffset <= 10) {
      subtitleDelaySeconds = defaultOffset;
    }
    final defaultOpacity = double.tryParse(
      defaults['subtitleOpacity']?.toString() ?? '',
    );
    if (defaultOpacity != null &&
        defaultOpacity >= 0.2 &&
        defaultOpacity <= 1.0) {
      subtitleOpacity = defaultOpacity;
    }
    final defaultPosition = double.tryParse(
      defaults['subtitlePosition']?.toString() ?? '',
    );
    if (defaultPosition != null &&
        defaultPosition >= 10 &&
        defaultPosition <= 100) {
      subtitlePosition = defaultPosition;
    }
    final defaultForeground = int.tryParse(
      defaults['subtitleForeground']?.toString() ?? '',
    );
    if (defaultForeground != null) {
      subtitleForeground = Color(defaultForeground);
    }
    final defaultBackground = int.tryParse(
      defaults['subtitleBackground']?.toString() ?? '',
    );
    if (defaultBackground != null) {
      subtitleBackground = Color(defaultBackground);
    }
    final defaultOutline = int.tryParse(
      defaults['subtitleOutline']?.toString() ?? '',
    );
    if (defaultOutline != null) {
      subtitleOutline = Color(defaultOutline);
    }
    if (maxBandwidthKbpsRemote < 1200) {
      maxBandwidthKbpsRemote = 1200;
    }
    if (maxBandwidthKbpsLocal < maxBandwidthKbpsRemote) {
      maxBandwidthKbpsLocal = maxBandwidthKbpsRemote;
    }
    final provenHosts = prefs['provenCompatibleHosts'];
    final host = _streamHost();
    forceCompatiblePlayback =
        provenHosts is List &&
        host.isNotEmpty &&
        provenHosts.map((item) => item.toString().toLowerCase()).contains(host);
    final speed = double.tryParse(prefs['playbackSpeed']?.toString() ?? '');
    if (speed != null && speed >= 0.5 && speed <= 2.0) {
      playbackSpeed = speed;
    }
    bookmarksMs = await memory.loadBookmarks(_activeMedia.streamUrl);
  }

  Future<void> _savePlayerPreferences() async {
    await memory.savePrefs(widget.profileKey, {
      'seekIncrementSeconds': seekIncrementSeconds,
      'autoplayNext': autoplayNext,
      'qualityAdaptive': qualityAdaptive,
      'pauseHistory': pauseHistory,
      'aspectMode': aspectMode,
      'audioOutputProfile': audioOutputProfile,
      'preferredAudioLanguage': preferredAudioLanguage,
      'preferredSubtitleLanguage': preferredSubtitleLanguage,
      'preferSdh': preferSdh,
      'preferForcedSubtitles': preferForcedSubtitles,
      'preferAudioDescription': preferAudioDescription,
      'subtitlesEnabled': subtitlesEnabled,
      'highContrastInterface': highContrastInterface,
      'reducedMotion': reducedMotion,
      'spoilerSafeEpisodes': spoilerSafeEpisodes,
      'screenReaderHints': screenReaderHints,
      'subtitleFontSize': subtitleFontSize,
      'subtitleOpacity': subtitleOpacity,
      'subtitlePosition': subtitlePosition,
      'subtitleDelaySeconds': subtitleDelaySeconds,
      'subtitleFontFamily': subtitleFontFamily,
      'playerTextScale': playerTextScale,
      'subtitleForeground': subtitleForeground.value,
      'subtitleBackground': subtitleBackground.value,
      'subtitleOutline': subtitleOutline.value,
      'maxBandwidthKbpsRemote': maxBandwidthKbpsRemote,
      'maxBandwidthKbpsLocal': maxBandwidthKbpsLocal,
      'playbackSpeed': playbackSpeed,
    });
  }

  DateTime _lastProgressPush = DateTime.fromMillisecondsSinceEpoch(0);

  /// Uploads the position so another device resumes where this one stopped.
  /// While playing it is throttled to every 15 s; pausing, leaving, or moving
  /// to another episode uploads right away.
  void _pushProgressToServer({required bool urgent}) {
    final now = DateTime.now();
    if (!urgent &&
        now.difference(_lastProgressPush) < const Duration(seconds: 15)) {
      return;
    }
    _lastProgressPush = now;
    ProfileSync.schedulePush(
      _resolvedProfileId,
      delay: urgent ? const Duration(milliseconds: 300) : const Duration(seconds: 1),
    );
  }

  /// The player moved to another episode: record it in the watch history
  /// (and upload) so other devices open this episode, not the previous one.
  Future<void> _recordEpisodeChange({
    required Set<String> fromUrls,
    required String toUrl,
    String? subtitle,
    List<QueuedEpisode> upNext = const <QueuedEpisode>[],
  }) async {
    try {
      final moved = await HomePreferences().advanceLiveTvRecentMediaEpisode(
        _resolvedProfileId,
        episodeUrls: fromUrls,
        streamUrl: toUrl,
        subtitle: subtitle,
        upNext: upNext,
      );
      if (moved) {
        ProfileSync.schedulePush(
          _resolvedProfileId,
          delay: const Duration(milliseconds: 300),
        );
      }
    } catch (_) {}
  }

  Future<void> _saveProgressSnapshot({
    _ActivePlaybackMedia? media,
    JellyfinPlaybackReporter? reporter,
    int? sessionId,
    bool allowDuringTransition = false,
  }) async {
    if (_episodeTransitionInProgress &&
        !allowDuringTransition &&
        media == null) {
      return;
    }
    final targetMedia = media ?? _activeMedia;
    final targetReporter = reporter ?? jellyfin;
    final targetSessionId = sessionId ?? _playbackSessionId;
    if (pauseHistory) {
      return;
    }
    if (targetSessionId != _playbackSessionId && media == null) {
      return;
    }
    final durationMs = duration.inMilliseconds;
    final positionMs = position.inMilliseconds;
    final complete = PlaybackProgressRules.isComplete(positionMs, durationMs);
    if (positionMs > 0) {
      targetReporter?.progress(positionMs, paused: !playing);
    }
    await memory.saveProgress(
      targetMedia.streamUrl,
      positionMs: positionMs,
      durationMs: durationMs,
      complete: complete,
    );
    _pushProgressToServer(urgent: !playing || media != null);
    await memory.appendStatsEvent(
      widget.profileKey,
      type: 'progress',
      payload: {
        'streamUrl': targetMedia.streamUrl,
        'positionMs': positionMs,
        'durationMs': durationMs,
        'buffering': buffering,
        'sessionId': targetSessionId,
      },
    );
  }

  Future<void> _saveFinalProgress({
    _ActivePlaybackMedia? media,
    JellyfinPlaybackReporter? reporter,
    int? sessionId,
    bool allowDuringTransition = false,
  }) async {
    final targetMedia = media ?? _activeMedia;
    final targetReporter = reporter ?? jellyfin;
    final targetSessionId = sessionId ?? _playbackSessionId;
    try {
      await _saveProgressSnapshot(
        media: targetMedia,
        reporter: targetReporter,
        sessionId: targetSessionId,
        allowDuringTransition: allowDuringTransition,
      );
      await targetReporter?.stopped(position.inMilliseconds);
      await memory.appendStatsEvent(
        widget.profileKey,
        type: 'final_progress',
        payload: {
          'streamUrl': targetMedia.streamUrl,
          'positionMs': position.inMilliseconds,
          'durationMs': duration.inMilliseconds,
          'title': targetMedia.title,
          'sessionId': targetSessionId,
        },
      );
    } catch (_) {}
  }

  /// True when playback got to (near) the end of a video of known length.
  bool _reachedEnd() {
    final total = duration.inMilliseconds;
    if (total <= 0) return false;
    return position.inMilliseconds >= total - 45000 ||
        position.inMilliseconds >= total * 0.95;
  }

  /// Waits (briefly) until the player knows the video's length, so seeking
  /// to a resume point lands in the right place instead of at 0:00.
  Future<void> _waitUntilLoaded(Player current) async {
    if (current.state.duration > Duration.zero) return;
    try {
      await current.stream.duration
          .firstWhere((value) => value > Duration.zero)
          .timeout(const Duration(seconds: 20));
    } catch (_) {}
  }

  bool _needsResumeChoice() {
    final resumeMs = resumePositionMs;
    if (resumeMs == null || resumeMs <= 15000) {
      return false;
    }
    if (duration.inMilliseconds > 0 &&
        resumeMs >=
            duration.inMilliseconds -
                const Duration(seconds: 12).inMilliseconds) {
      return false;
    }
    return true;
  }

  /// 'resume', 'restart', or null when dismissed.
  Future<String?> _askResumeChoice(int resumeMs) async {
    showingResumePrompt = true;
    try {
      return await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Resume playback'),
          content: Text(
            'Resume from ${_clockText(Duration(milliseconds: resumeMs))} or restart from beginning?',
          ),
          actions: [
            TextButton(
              key: const ValueKey('player-resume-restart'),
              onPressed: () => Navigator.pop(context, 'restart'),
              child: const Text('Restart'),
            ),
            FilledButton(
              key: const ValueKey('player-resume-resume'),
              onPressed: () => Navigator.pop(context, 'resume'),
              child: const Text('Resume'),
            ),
          ],
        ),
      );
    } finally {
      showingResumePrompt = false;
    }
  }

  /// Runs every few seconds while a video is open. A stream that has
  /// stopped moving is reopened at the same point.
  void _watchForStall(Player current) {
    if (kIsWeb ||
        attemptedRecovery ||
        showingResumePrompt ||
        _recoveryGuardEngaged) {
      _watchdogStalledTicks = 0;
      return;
    }
    final state = current.state;
    final now = state.position;
    if (now != _watchdogPosition || !state.playing || state.completed) {
      if (recoveryAttempts > 0 &&
          now > _recoveredAt + const Duration(seconds: 30)) {
        // Half a minute of real playback since the last reopen.
        recoveryAttempts = 0;
      }
      _watchdogPosition = now;
      _watchdogStalledTicks = 0;
      return;
    }
    _watchdogStalledTicks++;
    final problemAt = _lastTransientErrorAtUtc;
    final recentProblem =
        problemAt != null &&
        DateTime.now().toUtc().difference(problemAt) <
            const Duration(seconds: 90);
    // Not buffering and not moving for 12 seconds is a dead stream. Slow
    // data is normal while buffering, so there only a long stall straight
    // after the player reported a problem counts.
    final stalled = state.buffering
        ? recentProblem && _watchdogStalledTicks >= 8
        : _watchdogStalledTicks >= 3;
    if (!stalled) {
      return;
    }
    final stalledSeconds = _watchdogStalledTicks * 4;
    _watchdogStalledTicks = 0;
    AppLog.warn(
      LogCategory.playback,
      'Playback stalled during "${_activeMedia.title}"',
      details: {
        'positionMs': now.inMilliseconds,
        'durationMs': state.duration.inMilliseconds,
        'buffering': state.buffering,
        'stalledSeconds': stalledSeconds,
        'recentProblem': recentProblem,
        'route': qualityRoute,
        'engine': playbackEngineStatus,
      },
    );
    unawaited(
      _attemptStreamRecovery(
        reason: state.buffering ? 'stalled_buffering' : 'stalled',
      ),
    );
  }

  /// Reopens the stream at the current position. [byListener] is true when
  /// the person asked for it (returning to the app), which clears the
  /// restart-loop guard.
  Future<void> _attemptStreamRecovery({
    String reason = 'unknown',
    bool byListener = false,
  }) async {
    if (attemptedRecovery) {
      return;
    }
    final current = player;
    if (current == null) {
      return;
    }
    if (byListener) {
      recoveryAttempts = 0;
      _totalRecoveries = 0;
      _recoveryGuardEngaged = false;
    }
    attemptedRecovery = true;
    recoveryAttempts += 1;
    _totalRecoveries += 1;
    if (recoveryAttempts > 3 || _totalRecoveries > 8) {
      attemptedRecovery = false;
      _recoveryGuardEngaged = true;
      AppLog.error(
        LogCategory.playback,
        'Automatic recovery stopped for "${_activeMedia.title}"',
        details: {
          'reason': reason,
          'attempts': recoveryAttempts,
          'totalRecoveries': _totalRecoveries,
          'positionMs': position.inMilliseconds,
          'route': qualityRoute,
        },
      );
      if (mounted) {
        setState(
          () => error =
              'Automatic recovery stopped to avoid restart loops. Use "Try compatible playback" or Retry.',
        );
      }
      await _rememberProvenLimitation('Recovery loop guard engaged');
      return;
    }
    final resumeFrom = position;
    AppLog.warn(
      LogCategory.playback,
      'Reopening "${_activeMedia.title}" after a playback problem',
      details: {
        'reason': reason,
        'attempt': recoveryAttempts,
        'totalRecoveries': _totalRecoveries,
        'resumeFromMs': resumeFrom.inMilliseconds,
        'route': qualityRoute,
      },
    );
    try {
      await _openWithPolicy(
        current,
        compatibleMode: forceCompatiblePlayback,
        startAt: resumeFrom,
      );
      if (kIsWeb && resumeFrom > Duration.zero) {
        await current.seek(resumeFrom);
      }
      // [recoveryAttempts] is cleared by the watchdog once playback has
      // really moved on; clearing it here let a failing stream loop.
      _recoveredAt = resumeFrom;
      _watchdogStalledTicks = 0;
      if (mounted) {
        setState(() => error = '');
      } else {
        error = '';
      }
    } catch (_) {
      if (recoveryAttempts < 3) {
        Future<void>.delayed(const Duration(seconds: 2), () async {
          if (!mounted || player == null) {
            return;
          }
          await _attemptStreamRecovery(reason: 'retry_after_failed_reopen');
        });
      }
      if (mounted) {
        setState(
          () =>
              error = 'Playback could not recover automatically. Please retry.',
        );
      } else {
        error = 'Playback could not recover automatically. Please retry.';
      }
    } finally {
      attemptedRecovery = false;
    }
  }

  // The video that has already moved on, so the end of an episode starts the
  // next one once even though both the player's "completed" signal and the
  // position check below notice it.
  String? _completedHandledFor;

  /// Starts the next episode when this one runs out. The player's own
  /// "completed" signal is not reliable everywhere (browsers in particular),
  /// and without it the Play next button waited for a tap forever.
  void _maybeAutoAdvance(Duration at) {
    final total = duration.inMilliseconds;
    if (total <= 0) {
      return;
    }
    if (at.inMilliseconds < total - 60000) {
      _completedHandledFor = null;
      return;
    }
    if (_episodeTransitionInProgress || at.inMilliseconds < total - 1500) {
      return;
    }
    // A playlist moves on by itself (the session's own autoplay switch is
    // checked when the item finishes). Without this the browser, whose
    // "completed" signal is unreliable, stopped after the first item.
    if (_hasMixedSession) {
      unawaited(_handlePlaybackCompleted());
      return;
    }
    if (!autoplayNext) {
      return;
    }
    final hasNext =
        (_seriesMode && _hasNextSeriesEpisode) ||
        (widget.nextEpisodeStreamUrl?.trim().isNotEmpty ?? false);
    if (!hasNext) {
      return;
    }
    unawaited(_handlePlaybackCompleted());
  }

  Future<void> _handlePlaybackCompleted({bool force = false}) async {
    if (!force) {
      if (_completedHandledFor == _activeMedia.id) {
        return;
      }
      _completedHandledFor = _activeMedia.id;
    }
    await _saveFinalProgress();
    if (_hasMixedSession) {
      final session = widget.mixedSession!;
      final current = session.current;
      if (current == null || current.entryId != _activeMixedEntryId) {
        return;
      }
      if (!session.autoplay && !force) {
        return;
      }
      if (!mounted) {
        return;
      }
      _exitMixed(const PlaylistPlaybackExit.completed());
      return;
    }
    if (!autoplayNext && !force) {
      return;
    }
    if (_seriesMode && _hasNextSeriesEpisode) {
      await _openSeriesEpisodeAt(
        _seriesEpisodeIndex + 1,
        status: _nextSeriesEpisodeLabel == null
            ? 'Starting next episode...'
            : 'Starting $_nextSeriesEpisodeLabel...',
        autoplayed: true,
      );
      return;
    }
    final nextStream = widget.nextEpisodeStreamUrl?.trim();
    if (nextStream == null || nextStream.isEmpty) {
      if (_hasNextMovieQueueItem) {
        await _openMovieQueueItem(
          _movieQueueIndex + 1,
          status: _nextMovieTitle == null
              ? 'Starting next movie...'
              : 'Starting $_nextMovieTitle...',
        );
      }
      return;
    }
    if (nextEpisodePrompted) {
      return;
    }
    nextEpisodePrompted = true;
    if (mounted) {
      setState(() {
        statusMessage = widget.nextEpisodeTitle == null
            ? 'Starting next episode...'
            : 'Starting ${widget.nextEpisodeTitle}...';
      });
    }
    final current = player;
    if (current == null) {
      nextEpisodePrompted = false;
      return;
    }
    unawaited(
      _recordEpisodeChange(
        fromUrls: {_activeMedia.streamUrl},
        toUrl: nextStream,
        subtitle: widget.nextEpisodeTitle,
      ),
    );
    jellyfin = widget.jellyfinFor?.call(nextStream);
    await current.open(
      Media(WebProxy.instance.media(jellyfin?.playUrl ?? nextStream)),
      play: true,
    );
    unawaited(_addJellyfinSubtitles(current, jellyfin));
    resumePositionMs = 0;
    nextEpisodePrompted = false;
    if (mounted) {
      setState(() {
        error = '';
        creditsVisible = false;
      });
    }
    await memory.saveProgress(
      nextStream,
      positionMs: 0,
      durationMs: 0,
      complete: false,
    );
  }

  Future<void> _openMovieQueueItem(int index, {String? status}) async {
    if (!_hasMovieQueue || index < 0 || index >= _movieQueue.length) {
      return;
    }
    final entry = _movieQueue[index];
    await _saveFinalProgress(allowDuringTransition: true);
    if (!mounted) {
      return;
    }
    final current = player;
    if (current != null) {
      _playbackSessionId += 1;
      _activeMedia = _ActivePlaybackMedia(
        id: entry.id,
        title: entry.title,
        subtitle: entry.subtitle,
        streamUrl: entry.streamUrl,
        streamUrlCandidates: entry.streamUrlCandidates,
        posterUrl: entry.posterUrl ?? widget.posterUrl,
        description: entry.description ?? widget.description,
      );
      jellyfin = widget.jellyfinFor?.call(entry.streamUrl);
      resumePositionMs = 0;
      _lastManualSeekAtUtc = null;
      _lastManualSeekTargetMs = null;
      await current.open(
        Media(WebProxy.instance.media(jellyfin?.playUrl ?? entry.streamUrl)),
        play: true,
      );
      unawaited(_addJellyfinSubtitles(current, jellyfin));
      if (!mounted) {
        return;
      }
      setState(() {
        _movieQueueIndex = index;
        error = '';
        creditsVisible = false;
        playNextPromptVisible = false;
        playNextPromptDismissed = false;
        nextMoviePromptRemainingMs = const Duration(minutes: 5).inMilliseconds;
        if (status != null && status.trim().isNotEmpty) {
          statusMessage = status;
        }
      });
      return;
    }
    if (status != null && status.trim().isNotEmpty) {
      setState(() => statusMessage = status);
    }
    await Navigator.of(context).pushReplacement<void, void>(
      MaterialPageRoute<void>(
        builder: (_) => _MediaPlayerScreen(
          profileKey: widget.profileKey,
          title: entry.title,
          subtitle: entry.subtitle,
          streamUrl: entry.streamUrl,
          streamUrlCandidates: entry.streamUrlCandidates,
          posterUrl: entry.posterUrl,
          description: entry.description,
          playbackPerformance: widget.playbackPerformance,
          seriesEpisodePlayback: false,
          movieQueue: _movieQueue,
          movieQueueIndex: index,
          jellyfin: widget.jellyfinFor?.call(entry.streamUrl),
          jellyfinFor: widget.jellyfinFor,
          onShowDetailsForStream: widget.onShowDetailsForStream,
          onAddToPlaylist: widget.onAddToPlaylist,
          onToggleFavorite: widget.onToggleFavorite,
          isFavoriteForStream: widget.isFavoriteForStream,
        ),
      ),
    );
  }

  Future<void> _openMovieQueue() async {
    Future<void> showDetails(_MovieQueueEntry entry, int index) async {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (detailsCtx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    entry.title,
                    style: Theme.of(detailsCtx).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _movieQueueMetadata(entry),
                    style: Theme.of(detailsCtx).textTheme.bodySmall,
                  ),
                  if (entry.releaseDate != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Released ${entry.releaseDate!.toLocal().toString().split(' ').first}',
                      style: Theme.of(detailsCtx).textTheme.bodySmall,
                    ),
                  ],
                  if (entry.addedAt != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Added ${entry.addedAt!.toLocal().toString().split(' ').first}',
                      style: Theme.of(detailsCtx).textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (entry.description?.trim().isNotEmpty == true)
                    Text(entry.description!.trim())
                  else
                    const Text('No description available for this movie.'),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () async {
                          Navigator.pop(detailsCtx);
                          await _openMovieQueueItem(index);
                        },
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Play now'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () {
                          _queueMovieForPlayNext(index);
                          Navigator.pop(detailsCtx);
                        },
                        icon: const Icon(Icons.playlist_play),
                        label: const Text('Play next'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final selected = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          children: [
            ListTile(
              title: Text(
                'Movie queue (${_movieQueue.length})',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text('Shuffled order • premium metadata'),
            ),
            for (var i = 0; i < _movieQueue.length; i++)
              ListTile(
                leading: _movieQueue[i].posterUrl?.trim().isNotEmpty == true
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: NetImage(
                          _movieQueue[i].posterUrl!,
                          width: 42,
                          height: 62,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Icon(
                            i == _movieQueueIndex
                                ? Icons.play_arrow
                                : Icons.movie_outlined,
                          ),
                        ),
                      )
                    : Icon(
                        i == _movieQueueIndex
                            ? Icons.play_arrow
                            : Icons.movie_outlined,
                      ),
                title: Text(_movieQueue[i].title),
                subtitle: Text(
                  _movieQueueMetadata(_movieQueue[i]),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                selected: i == _movieQueueIndex,
                trailing: Wrap(
                  spacing: 4,
                  children: [
                    IconButton(
                      tooltip: 'Play next',
                      onPressed: i == _movieQueueIndex
                          ? null
                          : () => _queueMovieForPlayNext(i),
                      icon: const Icon(Icons.playlist_play),
                    ),
                    IconButton(
                      tooltip: 'Details',
                      onPressed: () =>
                          unawaited(showDetails(_movieQueue[i], i)),
                      icon: const Icon(Icons.info_outline),
                    ),
                  ],
                ),
                onTap: () => Navigator.pop(ctx, i),
              ),
          ],
        ),
      ),
    );
    if (selected == null || selected == _movieQueueIndex) {
      return;
    }
    await _openMovieQueueItem(selected);
  }

  void _queueMovieForPlayNext(int index) {
    if (!_hasMovieQueue ||
        index < 0 ||
        index >= _movieQueue.length ||
        index == _movieQueueIndex) {
      return;
    }
    final target = _movieQueue[index];
    final reordered = List<_MovieQueueEntry>.from(_movieQueue)
      ..removeAt(index)
      ..insert(_movieQueueIndex + 1, target);
    setState(() {
      _movieQueue = reordered;
      statusMessage = 'Queued "${target.title}" to play next.';
    });
  }

  Future<void> _openSeriesEpisodeAt(
    int index, {
    String? status,
    bool autoplayed = false,
  }) async {
    _episodeTransitionChain = _episodeTransitionChain
        .then((_) async {
          if (!_hasSeriesEpisodes ||
              index < 0 ||
              index >= _seriesEpisodes.length ||
              player == null) {
            return;
          }
          if (_episodeTransitionInProgress) {
            return;
          }
          _episodeTransitionInProgress = true;
          final outgoingMedia = _activeMedia;
          final outgoingReporter = jellyfin;
          final outgoingSession = _playbackSessionId;
          final entry = _seriesEpisodes[index];
          await _saveFinalProgress(
            media: outgoingMedia,
            reporter: outgoingReporter,
            sessionId: outgoingSession,
            allowDuringTransition: true,
          );
          if (mounted && status != null && status.trim().isNotEmpty) {
            setState(() => statusMessage = status);
          }
          final incomingMedia = _ActivePlaybackMedia(
            id: entry.id,
            title: widget.title,
            subtitle: 'S${entry.season}E${entry.episode} · ${entry.title}',
            streamUrl: entry.streamUrl,
            streamUrlCandidates: <String>[entry.streamUrl],
            posterUrl: entry.posterUrl ?? widget.posterUrl,
            description: entry.description ?? widget.description,
          );
          unawaited(
            _recordEpisodeChange(
              fromUrls: {
                outgoingMedia.streamUrl,
                for (final episode in _seriesEpisodes) episode.streamUrl,
              },
              toUrl: entry.streamUrl,
              subtitle: 'S${entry.season}E${entry.episode} ${entry.title}',
              upNext: [
                for (final queued in _seriesEpisodes.skip(index).take(
                  LiveTvRecentMedia.queueLimit,
                ))
                  QueuedEpisode(
                    id: queued.id,
                    title: queued.title,
                    streamUrl: queued.streamUrl,
                    season: queued.season,
                    episode: queued.episode,
                  ),
              ],
            ),
          );
          final incomingReporter = widget.jellyfinFor?.call(entry.streamUrl);
          var incomingResumeMs = incomingReporter?.resumeMs;
          if (incomingResumeMs == null || incomingResumeMs <= 0) {
            final prior = await memory.loadProgress(incomingMedia.streamUrl);
            incomingResumeMs = int.tryParse(
              prior['positionMs']?.toString() ?? '',
            );
          }
          await _openWithPolicy(
            player!,
            compatibleMode: forceCompatiblePlayback,
            media: incomingMedia,
            reporter: incomingReporter,
          );
          if (incomingResumeMs != null && incomingResumeMs > 0) {
            await _waitUntilLoaded(player!);
            await player!.seek(Duration(milliseconds: incomingResumeMs));
          }
          if (!mounted) {
            _activeMedia = incomingMedia;
            jellyfin = incomingReporter;
            _seriesEpisodeIndex = index;
            _episodeBrowseSeason = entry.season;
            _playbackSessionId += 1;
          } else {
            setState(() {
              _activeMedia = incomingMedia;
              jellyfin = incomingReporter;
              _seriesEpisodeIndex = index;
              _episodeBrowseSeason = entry.season;
              _playbackSessionId += 1;
              if (autoplayed) {
                showSeriesEpisodesPanel = false;
              }
              error = '';
              creditsVisible = false;
            });
          }
        })
        .catchError((_) {
          if (mounted) {
            setState(() {
              error = 'Could not switch episode. Please try again.';
            });
          }
        })
        .whenComplete(() {
          _episodeTransitionInProgress = false;
        });
    await _episodeTransitionChain;
    // Keep Play next going through the show.
    unawaited(_loadJellyfinNextEpisode());
  }

  /// When this Jellyfin episode was opened without its season list, ask
  /// Jellyfin for the next episode so Play next, the Next episode button and
  /// autoplay all work.
  Future<void> _loadJellyfinNextEpisode() async {
    final reporter = jellyfin;
    if (reporter == null ||
        widget.jellyfinFor == null ||
        _lookingUpNextEpisode ||
        _hasMixedSession ||
        _hasNextMovieQueueItem ||
        _hasNextSeriesEpisode ||
        (widget.nextEpisodeStreamUrl?.trim().isNotEmpty ?? false)) {
      return;
    }
    _lookingUpNextEpisode = true;
    try {
      final found = await reporter.nextEpisode();
      if (found == null || !mounted || !identical(jellyfin, reporter)) return;
      _SeriesEpisodeEntry entryFor(JellyfinEntry e) => _SeriesEpisodeEntry(
        id: e.media.id,
        title: e.media.title,
        streamUrl: e.media.streamUrl,
        season: e.season ?? 1,
        episode: e.episode ?? 1,
        posterUrl: e.media.posterUrl,
        description: e.media.description,
      );
      setState(() {
        if (_seriesEpisodes.isEmpty) {
          _seriesEpisodes
            ..add(entryFor(found.current))
            ..add(entryFor(found.next));
          _seriesEpisodeIndex = 0;
        } else if (_seriesEpisodeIndex == _seriesEpisodes.length - 1) {
          _seriesEpisodes.add(entryFor(found.next));
        }
        _autoSeries = true;
      });
    } catch (error) {
      AppLog.warn(
        LogCategory.playback,
        'Could not look up the next Jellyfin episode',
        error: error,
      );
    } finally {
      _lookingUpNextEpisode = false;
    }
  }

  void _toggleContextPanel() {
    if (_seriesMode && _hasSeriesEpisodes) {
      setState(() {
        showSeriesEpisodesPanel = !showSeriesEpisodesPanel;
        if (showSeriesEpisodesPanel) {
          showMovieQueuePanel = false;
        }
      });
      return;
    }
    if (MediaQuery.sizeOf(context).width < 960) {
      unawaited(_openMovieQueue());
      return;
    }
    setState(() {
      showMovieQueuePanel = !showMovieQueuePanel;
      if (showMovieQueuePanel) {
        showSeriesEpisodesPanel = false;
      }
    });
  }

  Future<void> _showCurrentDescription() async {
    final detailsAction = widget.onShowDetailsForStream;
    if (detailsAction != null) {
      await detailsAction(_activeMedia.streamUrl);
      return;
    }
    final description = _currentTopDescription();
    if (description == null || description.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Description is unavailable for this title.'),
          ),
        );
      }
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Description'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(child: Text(description.trim())),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _buildMovieQueueSidePanel() {
    if (_hasMixedSession) {
      return _buildMixedQueueSidePanel();
    }
    bool canMoveUp(int index) => index > _movieQueueIndex + 1;
    bool canMoveDown(int index) =>
        index > _movieQueueIndex && index < _movieQueue.length - 1;
    bool canRemove(int index) => index > _movieQueueIndex;
    return MovieQueuePanel(
      items: [
        for (var i = 0; i < _movieQueue.length; i++)
          MediaQueueRow(
            id: _movieQueue[i].id,
            title: _movieQueue[i].title,
            subtitle: i == _movieQueueIndex
                ? '${_movieQueueMetadata(_movieQueue[i])} • Now playing'
                : (i == _movieQueueIndex + 1
                      ? '${_movieQueueMetadata(_movieQueue[i])} • Up next'
                      : _movieQueueMetadata(_movieQueue[i])),
            nowPlaying: i == _movieQueueIndex,
            canMoveUp: canMoveUp(i),
            canMoveDown: canMoveDown(i),
            canRemove: canRemove(i),
            poster: _movieQueue[i].posterUrl?.trim().isNotEmpty == true
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: NetImage(
                      _movieQueue[i].posterUrl!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          const Icon(Icons.movie_outlined),
                    ),
                  )
                : null,
          ),
      ],
      autoplay: autoplayNext,
      onAutoplayChanged: (value) {
        setState(() => autoplayNext = value);
        unawaited(_savePlayerPreferences());
      },
      onPlay: (id) {
        final index = _movieQueue.indexWhere((entry) => entry.id == id);
        if (index < 0) {
          return;
        }
        unawaited(_openMovieQueueItem(index));
      },
      onMoveUp: (id) {
        final index = _movieQueue.indexWhere((entry) => entry.id == id);
        if (index < 0 || !canMoveUp(index)) {
          return;
        }
        _moveQueueItem(index, index - 1);
      },
      onMoveDown: (id) {
        final index = _movieQueue.indexWhere((entry) => entry.id == id);
        if (index < 0 || !canMoveDown(index)) {
          return;
        }
        _moveQueueItem(index, index + 1);
      },
      onRemove: (id) {
        final index = _movieQueue.indexWhere((entry) => entry.id == id);
        if (index < 0 || index >= _movieQueue.length || !canRemove(index)) {
          return;
        }
        final current = _movieQueueIndex;
        final updated = List<_MovieQueueEntry>.from(_movieQueue)
          ..removeAt(index);
        setState(() {
          _movieQueue = updated;
          if (_movieQueue.isEmpty) {
            _movieQueueIndex = 0;
            showMovieQueuePanel = false;
          } else if (index < current) {
            _movieQueueIndex = current - 1;
          } else if (index == current) {
            _movieQueueIndex = _movieQueueIndex.clamp(
              0,
              _movieQueue.length - 1,
            );
          }
        });
      },
      onReorder: (oldIndex, newIndex) {
        if (oldIndex <= _movieQueueIndex || newIndex <= _movieQueueIndex) {
          return;
        }
        if (oldIndex == newIndex ||
            oldIndex < 0 ||
            newIndex < 0 ||
            oldIndex >= _movieQueue.length ||
            newIndex >= _movieQueue.length) {
          return;
        }
        _moveQueueItem(oldIndex, newIndex);
      },
    );
  }

  Widget _buildMixedQueueSidePanel() {
    final session = widget.mixedSession!;
    bool canMoveUp(int index) => index > session.currentIndex + 1;
    bool canMoveDown(int index) =>
        index > session.currentIndex && index < session.entries.length - 1;
    bool canRemove(int index) => index > session.currentIndex;
    return AnimatedBuilder(
      animation: session,
      builder: (_, __) => Column(
        children: [
          ListTile(
            title: Text(session.playlistName),
            subtitle: Text(
              session.shuffled
                  ? 'Mixed playlist queue · shuffled'
                  : 'Mixed playlist queue',
            ),
            trailing: Wrap(
              spacing: 4,
              children: [
                IconButton(
                  tooltip: 'Previous item',
                  onPressed: session.hasPrevious
                      ? () => unawaited(_switchToMixedPrevious())
                      : null,
                  icon: const Icon(Icons.skip_previous),
                ),
                IconButton(
                  tooltip: 'Next item',
                  onPressed: session.hasNext
                      ? () => unawaited(_switchToMixedNext())
                      : null,
                  icon: const Icon(Icons.skip_next),
                ),
              ],
            ),
          ),
          Expanded(
            child: MovieQueuePanel(
              items: [
                for (var i = 0; i < session.entries.length; i++)
                  MediaQueueRow(
                    id: session.entries[i].entryId,
                    title: session.entries[i].item.title,
                    subtitle: session.entries[i].item.subtitle.trim().isEmpty
                        ? session.entries[i].item.sourceName
                        : '${session.entries[i].item.sourceName} · ${session.entries[i].item.subtitle}',
                    nowPlaying: i == session.currentIndex,
                    canMoveUp: canMoveUp(i),
                    canMoveDown: canMoveDown(i),
                    canRemove: canRemove(i),
                    poster: session.entries[i].item.artwork.trim().isNotEmpty
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: NetImage(
                              session.entries[i].item.artwork,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) =>
                                  const Icon(Icons.movie_outlined),
                            ),
                          )
                        : null,
                  ),
              ],
              autoplay: session.autoplay,
              onAutoplayChanged: session.setAutoplay,
              onPlay: (entryId) {
                unawaited(_switchToMixedEntry(entryId));
              },
              onMoveUp: (entryId) {
                final oldIndex = session.entries.indexWhere(
                  (entry) => entry.entryId == entryId,
                );
                if (oldIndex > 0) {
                  session.reorderPending(oldIndex, oldIndex - 1);
                }
              },
              onMoveDown: (entryId) {
                final oldIndex = session.entries.indexWhere(
                  (entry) => entry.entryId == entryId,
                );
                if (oldIndex >= 0) {
                  session.reorderPending(oldIndex, oldIndex + 1);
                }
              },
              onRemove: session.removePending,
              onReorder: session.reorderPending,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _switchToMixedEntry(String entryId) async {
    final session = widget.mixedSession;
    final target = session?.entryById(entryId);
    if (session == null ||
        target == null ||
        session.current?.entryId == entryId) {
      return;
    }
    if (await _openMixedEntryInPlace(target)) {
      return;
    }
    await _saveFinalProgress(allowDuringTransition: true);
    _exitMixed(PlaylistPlaybackExit.switched(entryId));
  }

  Future<void> _switchToMixedPrevious() async {
    final session = widget.mixedSession;
    final target = session?.previousEntry;
    if (target == null) {
      return;
    }
    if (await _openMixedEntryInPlace(target)) {
      return;
    }
    await _saveFinalProgress(allowDuringTransition: true);
    _exitMixed(PlaylistPlaybackExit.switched(target.entryId));
  }

  Future<void> _switchToMixedNext() async {
    final session = widget.mixedSession;
    final target = session?.nextEntry;
    if (target == null) {
      return;
    }
    if (await _openMixedEntryInPlace(target)) {
      return;
    }
    await _saveFinalProgress(allowDuringTransition: true);
    _exitMixed(PlaylistPlaybackExit.switched(target.entryId));
  }

  Future<bool> _openMixedEntryInPlace(PlaylistPlaybackEntry target) async {
    final current = player;
    final session = widget.mixedSession;
    if (current == null || session == null) {
      return false;
    }
    final raw = target.item.payload;
    LiveTvLibraryItem item;
    try {
      item = LiveTvLibraryItem.fromJson(Map<String, dynamic>.from(raw));
    } catch (_) {
      return false;
    }
    final stream = item.streamUrl?.trim() ?? '';
    if (stream.isEmpty) {
      return false;
    }
    await _saveFinalProgress(allowDuringTransition: true);
    session.playEntry(target.entryId);
    _activeMixedEntryId = target.entryId;
    _playbackSessionId += 1;
    _activeMedia = _ActivePlaybackMedia(
      id: item.mediaId,
      title: item.title,
      subtitle: item.subtitle ?? item.sourceName,
      streamUrl: stream,
      streamUrlCandidates: <String>[stream],
      posterUrl: item.posterUrl,
      description: item.subtitle,
    );
    jellyfin = widget.jellyfinFor?.call(stream);
    resumePositionMs = 0;
    _lastManualSeekAtUtc = null;
    _lastManualSeekTargetMs = null;
    await current.open(
      Media(WebProxy.instance.media(jellyfin?.playUrl ?? stream)),
      play: true,
    );
    unawaited(_addJellyfinSubtitles(current, jellyfin));
    if (!mounted) {
      return true;
    }
    setState(() {
      error = '';
      creditsVisible = false;
      playNextPromptVisible = false;
      playNextPromptDismissed = false;
      nextMoviePromptRemainingMs = const Duration(minutes: 5).inMilliseconds;
      statusMessage = 'Playing ${item.title}';
    });
    return true;
  }

  void _moveQueueItem(int oldIndex, int newIndex) {
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        newIndex < 0 ||
        oldIndex >= _movieQueue.length ||
        newIndex >= _movieQueue.length ||
        oldIndex <= _movieQueueIndex ||
        newIndex <= _movieQueueIndex) {
      return;
    }
    final moved = _movieQueue[oldIndex];
    final reordered = List<_MovieQueueEntry>.from(_movieQueue)
      ..removeAt(oldIndex)
      ..insert(newIndex, moved);
    setState(() {
      _movieQueue = reordered;
      statusMessage = 'Queue order updated.';
    });
  }

  String? _episodeProgressKey;
  Map<String, double> _lastEpisodeProgress = const {};
  Future<Map<String, double>>? _episodeProgressFuture;

  /// How much of each episode in the list has been watched (by list index).
  /// Cached per episode and playback session so the panel does not read the
  /// saved progress on every frame.
  Future<Map<String, double>> _episodeProgress() {
    final key =
        '$_playbackSessionId:$_seriesEpisodeIndex:${_seriesEpisodes.length}';
    if (_episodeProgressKey != key || _episodeProgressFuture == null) {
      _episodeProgressKey = key;
      _episodeProgressFuture = _loadEpisodeProgress();
    }
    return _episodeProgressFuture!;
  }

  /// What Jellyfin says about every episode of the show being played, by
  /// episode id (watched in any Jellyfin app counts). Empty when this is not
  /// a Jellyfin show or the server cannot be reached.
  Future<Map<String, double>> _jellyfinEpisodeProgress() async {
    final reporter = jellyfin;
    final userId = reporter?.userId;
    if (reporter == null || userId == null || userId.isEmpty) {
      return const {};
    }
    try {
      final current = await reporter.api.item(userId, reporter.itemId);
      final seriesId = current?.seriesId;
      if (seriesId == null || seriesId.isEmpty) {
        return const {};
      }
      final entries = await reporter.api.episodes(userId, seriesId);
      final byId = <String, double>{};
      for (final entry in entries) {
        final data = entry.userData;
        double fraction = 0;
        if (data.played) {
          fraction = 1.0;
        } else if (data.playedPercentage != null) {
          fraction = (data.playedPercentage! / 100).clamp(0.0, 1.0);
        } else if (data.positionMs > 0 && (entry.runtimeMs ?? 0) > 0) {
          fraction = (data.positionMs / entry.runtimeMs!).clamp(0.0, 1.0);
        }
        if (fraction > 0) {
          byId[entry.itemId] = fraction;
        }
      }
      return byId;
    } catch (error) {
      AppLog.warn(
        LogCategory.jellyfin,
        'Could not read Jellyfin watched state for the episode list',
        error: error,
      );
      return const {};
    }
  }

  Future<Map<String, double>> _loadEpisodeProgress() async {
    final result = <String, double>{};
    final server = await _jellyfinEpisodeProgress();
    for (var i = 0; i < _seriesEpisodes.length; i++) {
      final streamUrl = _seriesEpisodes[i].streamUrl;
      final jellyfinId = jellyfinItemIdFromUrl(streamUrl);
      double fraction = jellyfinId == null ? 0 : (server[jellyfinId] ?? 0);
      try {
        final saved = await memory.loadProgress(streamUrl);
        final position = int.tryParse('${saved['positionMs']}') ?? 0;
        final total = int.tryParse('${saved['durationMs']}') ?? 0;
        double local = 0;
        if (saved['complete'] == true) {
          local = 1.0;
        } else if (total > 0) {
          local = (position / total).clamp(0.0, 1.0);
        }
        if (local > fraction) {
          fraction = local;
        }
      } catch (_) {}
      if (fraction > 0) {
        result['$i'] = fraction;
      }
    }
    return result;
  }

  Widget _buildSeriesEpisodesSidePanel() {
    return FutureBuilder<Map<String, double>>(
      future: _episodeProgress(),
      initialData: _lastEpisodeProgress,
      builder: (context, snapshot) {
        final data = snapshot.data ?? const <String, double>{};
        _lastEpisodeProgress = data;
        return _seriesEpisodesPanel(data);
      },
    );
  }

  Widget _seriesEpisodesPanel(Map<String, double> progress) {
    final seasons =
        _seriesEpisodes.map((entry) => entry.season).toSet().toList()..sort();
    final selectedSeason =
        _episodeBrowseSeason ??
        (_hasSeriesEpisodes
            ? _seriesEpisodes[_seriesEpisodeIndex].season
            : (seasons.isNotEmpty ? seasons.first : null));
    return SeriesEpisodesPanel(
      seasons: seasons,
      selectedSeason: selectedSeason,
      onSeasonChanged: (season) {
        setState(() => _episodeBrowseSeason = season);
      },
      episodes: [
        for (var i = 0; i < _seriesEpisodes.length; i++)
          EpisodeRow(
            id: '$i',
            season: _seriesEpisodes[i].season,
            number: _seriesEpisodes[i].episode,
            title: _seriesEpisodes[i].title,
            subtitle: _seriesEpisodes[i].description?.trim().isNotEmpty == true
                ? _seriesEpisodes[i].description!
                : 'Season ${_seriesEpisodes[i].season}',
            nowPlaying: i == _seriesEpisodeIndex,
            progress: progress['$i'] ?? 0,
            thumbnail: _seriesEpisodes[i].posterUrl?.trim().isNotEmpty == true
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: NetImage(
                      _seriesEpisodes[i].posterUrl!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const Icon(Icons.tv),
                    ),
                  )
                : null,
          ),
      ],
      onPlay: (id) {
        final index = int.tryParse(id);
        if (index == null) {
          return;
        }
        unawaited(_openSeriesEpisodeAt(index, status: 'Starting episode...'));
      },
      autoplay: autoplayNext,
      onAutoplayChanged: (value) {
        setState(() => autoplayNext = value);
        unawaited(_savePlayerPreferences());
      },
    );
  }

  void _snoozePlayNextPrompt() {
    final totalMs = duration.inMilliseconds;
    if (!_hasNextMovieQueueItem || totalMs <= 0) {
      return;
    }
    final remainingMs = max(0, totalMs - position.inMilliseconds);
    final snoozedTarget = max(
      0,
      remainingMs - const Duration(minutes: 2).inMilliseconds,
    );
    setState(() {
      playNextPromptVisible = false;
      nextMoviePromptRemainingMs = snoozedTarget;
    });
  }

  void _dismissPlayNextPrompt() {
    if (!_hasNextMovieQueueItem) {
      return;
    }
    setState(() {
      playNextPromptVisible = false;
      playNextPromptDismissed = true;
    });
  }

  bool _computeShortcutSuppression() {
    final focused = FocusManager.instance.primaryFocus;
    final context = focused?.context;
    if (context == null) {
      return _panelFocusNode.hasFocus;
    }
    if (context.widget is EditableText ||
        context.findAncestorWidgetOfExactType<EditableText>() != null) {
      return true;
    }
    if (context.widget is Slider ||
        context.findAncestorWidgetOfExactType<Slider>() != null) {
      return true;
    }
    if (context.widget is DropdownButton ||
        context.findAncestorWidgetOfExactType<DropdownButton>() != null) {
      return true;
    }
    if (_panelFocusNode.hasFocus) {
      return true;
    }
    return false;
  }

  void _handleGlobalFocusChanged() {
    final next = _computeShortcutSuppression();
    if (next == _globalShortcutsSuppressed || !mounted) {
      return;
    }
    setState(() => _globalShortcutsSuppressed = next);
  }

  bool get _canSystemPop =>
      !_backActionInProgress &&
      !_subtitleAdjustOpen &&
      !showMovieQueuePanel &&
      !showSeriesEpisodesPanel &&
      !(fullscreen && !_fullscreenOnEntry);

  /// Stops playback and leaves the player when the viewing timer runs out.
  Future<void> _closeForViewingTimer() async {
    try {
      await player?.pause();
    } catch (_) {}
    await _saveProgressSnapshot();
    if (!mounted || _routeExitTriggered) {
      return;
    }
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    // Close any sheet or dialog that is open over the player.
    navigator.popUntil((r) => identical(r, route) || r.isFirst);
    if (fullscreen != _fullscreenOnEntry) {
      await _setFullscreen(_fullscreenOnEntry);
    }
    if (!mounted || _routeExitTriggered || route?.isCurrent != true) {
      return;
    }
    _routeExitTriggered = true;
    if (_hasMixedSession) {
      widget.mixedSession?.stop();
      _exitMixed(const PlaylistPlaybackExit.explicitBack());
    } else {
      navigator.pop();
    }
  }

  Future<void> _handleBackIntent({bool didPop = false}) async {
    if (didPop) {
      _routeExitTriggered = true;
      return;
    }
    if (_backActionInProgress) {
      return;
    }
    if (_subtitleAdjustOpen) {
      setState(() => _subtitleAdjustOpen = false);
      return;
    }
    _backActionInProgress = true;
    if (showMovieQueuePanel || showSeriesEpisodesPanel) {
      setState(() {
        showMovieQueuePanel = false;
        showSeriesEpisodesPanel = false;
      });
      _backActionInProgress = false;
      return;
    }
    if (fullscreen && !_fullscreenOnEntry) {
      await _setFullscreen(false);
      _backActionInProgress = false;
      return;
    }
    if (mounted && !_routeExitTriggered) {
      _routeExitTriggered = true;
      if (_hasMixedSession) {
        widget.mixedSession?.stop();
        _exitMixed(const PlaylistPlaybackExit.explicitBack());
      } else {
        Navigator.of(context).pop();
      }
    }
    if (!_routeExitTriggered) {
      _backActionInProgress = false;
    }
  }

  Future<void> _pickAudioTrack() async {
    final current = player;
    if (current == null) {
      return;
    }
    final options = tracks.audio;
    if (options.isEmpty) {
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          children: [
            const ListTile(
              title: Text(
                'Audio Tracks',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            for (final track in options)
              ListTile(
                leading: Icon(
                  selectedTrack.audio == track
                      ? Icons.check_circle
                      : Icons.audiotrack_outlined,
                ),
                title: Text(track.title ?? '(Unnamed audio track)'),
                subtitle: Text(
                  '${_langLabel(track.language)} • ${_trackKindLabel(track.title ?? '')}',
                ),
                onTap: () async {
                  await current.setAudioTrack(track);
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickVideoTrackQuality() async {
    final current = player;
    if (current == null) {
      return;
    }
    final options = tracks.video;
    if (options.isEmpty) {
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          children: [
            SwitchListTile(
              value: qualityAdaptive,
              title: const Text('Adaptive quality'),
              onChanged: (value) async {
                if (mounted) {
                  setState(() {
                    qualityAdaptive = value;
                    statusMessage = value
                        ? 'Adaptive quality enabled.'
                        : 'Manual quality mode enabled.';
                  });
                } else {
                  qualityAdaptive = value;
                }
                await _savePlayerPreferences();
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                }
              },
            ),
            const ListTile(
              title: Text(
                'Manual quality',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            for (final track in options)
              ListTile(
                leading: Icon(
                  selectedTrack.video == track
                      ? Icons.check_circle
                      : Icons.high_quality_outlined,
                ),
                title: Text(track.title ?? '(Quality ${track.id})'),
                onTap: () async {
                  await current.setVideoTrack(track);
                  if (mounted) {
                    setState(() => qualityAdaptive = false);
                  } else {
                    qualityAdaptive = false;
                  }
                  await _savePlayerPreferences();
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _setPlaybackSpeed(double speed) async {
    final current = player;
    if (current == null) {
      return;
    }
    await current.setRate(speed);
    if (mounted) {
      setState(() => playbackSpeed = speed);
    } else {
      playbackSpeed = speed;
    }
    await _savePlayerPreferences();
  }

  Future<void> _toggleMute() async {
    final current = player;
    if (current == null) {
      return;
    }
    if (muted || volume <= 0.0001) {
      final target = preMuteVolume <= 0.0001 ? 100.0 : preMuteVolume;
      await current.setVolume(target.clamp(0, 100));
      if (mounted) {
        setState(() {
          muted = false;
          volume = target;
        });
      }
      return;
    }
    preMuteVolume = volume;
    await current.setVolume(0);
    if (mounted) {
      setState(() => muted = true);
    }
  }

  Future<void> _setVolume(double value) async {
    final current = player;
    if (current == null) {
      return;
    }
    await current.setVolume(value);
    if (!mounted) {
      return;
    }
    setState(() {
      volume = value;
      if (value > 0) {
        muted = false;
      } else {
        muted = true;
      }
    });
  }

  Future<void> _addBookmark() async {
    final value = position.inMilliseconds.clamp(
      0,
      max(0, duration.inMilliseconds),
    );
    final next = [...bookmarksMs, value.toInt()].toSet().toList()..sort();
    bookmarksMs = next;
    await memory.saveBookmarks(_activeMedia.streamUrl, bookmarksMs);
    if (mounted) {
      setState(
        () => statusMessage =
            'Bookmark added at ${_clockText(Duration(milliseconds: value.toInt()))}.',
      );
    }
  }

  Future<void> _openBookmarks() async {
    if (bookmarksMs.isEmpty) {
      return;
    }
    final target = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          children: [
            const ListTile(
              title: Text(
                'Bookmarks',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            for (final mark in bookmarksMs)
              ListTile(
                title: Text(_clockText(Duration(milliseconds: mark))),
                onTap: () => Navigator.pop(ctx, mark),
              ),
          ],
        ),
      ),
    );
    if (target != null) {
      await player?.seek(Duration(milliseconds: target));
    }
  }

  List<int> _chapters() {
    final total = duration.inMilliseconds;
    if (total <= 0) {
      return const <int>[];
    }
    final result = <int>[];
    for (var i = 1; i < 10; i++) {
      result.add((total * (i / 10)).round());
    }
    return result;
  }

  Future<void> _openChapters() async {
    final chapters = _chapters();
    if (chapters.isEmpty) {
      return;
    }
    final target = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          children: [
            const ListTile(
              title: Text(
                'Chapters',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            for (var i = 0; i < chapters.length; i++)
              ListTile(
                title: Text('Chapter ${i + 1}'),
                subtitle: Text(_clockText(Duration(milliseconds: chapters[i]))),
                onTap: () => Navigator.pop(ctx, chapters[i]),
              ),
          ],
        ),
      ),
    );
    if (target != null) {
      await player?.seek(Duration(milliseconds: target));
    }
  }

  Future<void> _createSessionHandoff() async {
    final code = await memory.createSessionHandoff(
      title: _activeMedia.title,
      streamUrl: _activeMedia.streamUrl,
      positionMs: position.inMilliseconds,
      durationMs: duration.inMilliseconds,
    );
    if (!mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Session handoff'),
        content: SelectableText('Use this code on another device: $code'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _consumeSessionHandoff() async {
    final controller = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Continue from handoff'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(labelText: 'Handoff code'),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (code == null || code.trim().isEmpty) {
      return;
    }
    final payload = await memory.consumeSessionHandoff(code);
    if (payload == null) {
      if (mounted) {
        setState(() => error = 'Handoff code not found or expired.');
      }
      return;
    }
    final stream = payload['streamUrl']?.toString().trim() ?? '';
    final seekMs = int.tryParse(payload['positionMs']?.toString() ?? '') ?? 0;
    if (stream.isEmpty || player == null) {
      return;
    }
    await player!.open(Media(WebProxy.instance.media(stream)), play: true);
    if (seekMs > 0) {
      await player!.seek(Duration(milliseconds: seekMs));
    }
  }

  Future<void> _openExternalPlayer() async {
    await Clipboard.setData(ClipboardData(text: _activeMedia.streamUrl));
    if (mounted) {
      setState(() => statusMessage = 'Stream URL copied for external player.');
    }
  }

  Future<void> _stepFrame(int direction) async {
    if (playing) {
      return;
    }
    await _seekRelative(Duration(milliseconds: 33 * direction));
  }

  Future<void> _restartPlayback() async {
    await player?.seek(Duration.zero);
    if (mounted) {
      setState(() => statusMessage = 'Restarted from the beginning.');
    }
  }

  Future<void> _resumeSavedPosition() async {
    final saved = resumePositionMs ?? 0;
    if (saved <= 0) {
      return;
    }
    await player?.seek(Duration(milliseconds: saved));
    if (mounted) {
      setState(() => statusMessage = 'Resumed from saved progress.');
    }
  }

  Future<void> _setFullscreen(bool value) async {
    try {
      if (value) {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
        await SystemChrome.setPreferredOrientations([
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      } else {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
        await SystemChrome.setPreferredOrientations(const []);
      }
    } catch (_) {}
    if (kIsWeb) {
      await setBrowserFullscreen(value);
    }
    try {
      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.windows ||
              defaultTargetPlatform == TargetPlatform.linux ||
              defaultTargetPlatform == TargetPlatform.macOS)) {
        await windowManager.setFullScreen(value);
        if (!value) {
          await windowManager.show();
          await windowManager.focus();
        }
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        fullscreen = value;
        controlsVisible = true;
        outputEnvironment = _detectOutputEnvironment();
      });
    } else {
      fullscreen = value;
      controlsVisible = true;
      outputEnvironment = _detectOutputEnvironment();
    }
    _scheduleControlsAutoHide();
  }

  void _registerControlsInteraction() {
    if (!mounted) {
      return;
    }
    if (!controlsVisible) {
      setState(() => controlsVisible = true);
    }
    _scheduleControlsAutoHide();
  }

  void _scheduleControlsAutoHide() {
    controlsHideTimer?.cancel();
    final shouldAutoHide =
        playing &&
        !buffering &&
        error.isEmpty &&
        !creditsVisible &&
        !showMovieQueuePanel &&
        !showSeriesEpisodesPanel;
    if (!shouldAutoHide) {
      if (mounted && !controlsVisible) {
        setState(() => controlsVisible = true);
      } else {
        controlsVisible = true;
      }
      return;
    }
    controlsHideTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted || !playing || buffering) {
        return;
      }
      setState(() => controlsVisible = false);
    });
  }

  BoxFit _aspectFit() {
    switch (aspectMode) {
      case 'cover':
        return BoxFit.cover;
      case 'fill':
        return BoxFit.fill;
      case 'fitWidth':
        return BoxFit.fitWidth;
      case 'fitHeight':
        return BoxFit.fitHeight;
      default:
        return BoxFit.contain;
    }
  }

  Future<void> _setAspectMode(String value) async {
    aspectMode = value;
    if (mounted) {
      setState(() => statusMessage = 'Aspect mode: $value');
    }
    await _savePlayerPreferences();
  }

  Future<void> _setAudioOutputProfile(String value) async {
    audioOutputProfile = value;
    final current = player;
    if (current != null) {
      if (value == 'night') {
        await current.setVolume(min(volume, 70));
      } else if (value == 'theater') {
        await current.setVolume(max(volume, 80));
      }
    }
    if (mounted) {
      setState(() => statusMessage = 'Output profile: $value');
    }
    await _savePlayerPreferences();
  }

  Future<void> _showPlaybackStats() async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Playback statistics'),
        content: SelectableText(
          'Position: ${_clockText(position)}\n'
          'Duration: ${_runtimeText(duration)}\n'
          'Buffering: ${buffering ? 'yes' : 'no'}\n'
          'Engine: $playbackEngineStatus\n'
          'Output env: $outputEnvironment\n'
          'Route: $playbackRoute\n'
          'Quality route: $qualityRoute\n'
          'Reason: $transcodeReason\n'
          'Volume: ${volume.toStringAsFixed(0)}%\n'
          'Speed: ${playbackSpeed.toStringAsFixed(2)}x\n'
          'Aspect: $aspectMode\n'
          'Output: $audioOutputProfile',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _showCapabilitiesReport() async {
    final sourceScheme =
        Uri.tryParse(_activeMedia.streamUrl)?.scheme.toLowerCase() ?? 'unknown';
    final canSelectAudio = tracks.audio.isNotEmpty;
    final canSelectSubtitle = _realSubtitles.isNotEmpty;
    final canSelectQuality = tracks.video.isNotEmpty;
    final canUseFallback = player != null;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Client capability report'),
        content: SelectableText(
          'Scheme: $sourceScheme\n'
          'Output environment: $outputEnvironment\n'
          'Route policy: $playbackRoute\n'
          'Audio track selection: ${canSelectAudio ? 'supported' : 'not exposed by source'}\n'
          'Subtitle selection: ${canSelectSubtitle ? 'supported' : 'not exposed by source'}\n'
          'Quality selection: ${canSelectQuality ? 'supported' : 'not exposed by source'}\n'
          'Promised subtitle formats: ${_promisedSubtitleFormats()}\n'
          'Bandwidth policy: local <= ${maxBandwidthKbpsLocal} kbps, remote <= ${maxBandwidthKbpsRemote} kbps\n'
          'Fallback profile: ${canUseFallback ? 'available (compatible playback)' : 'unavailable'}\n'
          'Avoid restart loops: automatic recovery capped at 3 attempts\n'
          '\nTrack policy:\n'
          'Preferred audio language -> Preferred subtitle language -> Forced-subtitle rules -> SDH preference -> Remembered host/device limitation -> Safe default',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _openSubtitleAccessibilitySettings() async {
    final audioLang = TextEditingController(text: preferredAudioLanguage);
    final subLang = TextEditingController(text: preferredSubtitleLanguage);
    final colorOptions = <MapEntry<String, Color>>[
      MapEntry('Primary', _LiveTvMediaPaint.onSurface),
      MapEntry('Accent', _LiveTvMediaPaint.accent),
      MapEntry('Muted', _LiveTvMediaPaint.onSurface70),
      MapEntry('Panel', _LiveTvMediaPaint.panel),
      MapEntry('Backdrop', _LiveTvMediaPaint.overlayStrong),
    ];
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: StatefulBuilder(
          builder: (context, setLocalState) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Subtitle & accessibility (premium)',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                ),
                const SizedBox(height: 10),
                SwitchListTile(
                  value: subtitlesEnabled,
                  title: const Text('Subtitles on/off'),
                  onChanged: (value) async {
                    setLocalState(() => subtitlesEnabled = value);
                    await _toggleSubtitles(value);
                  },
                ),
                SwitchListTile(
                  value: preferForcedSubtitles,
                  title: const Text('Prefer forced subtitles'),
                  onChanged: (value) =>
                      setLocalState(() => preferForcedSubtitles = value),
                ),
                SwitchListTile(
                  value: preferSdh,
                  title: const Text('Prefer SDH/closed captions'),
                  onChanged: (value) => setLocalState(() => preferSdh = value),
                ),
                SwitchListTile(
                  value: preferAudioDescription,
                  title: const Text('Prefer audio description'),
                  onChanged: (value) =>
                      setLocalState(() => preferAudioDescription = value),
                ),
                SwitchListTile(
                  value: highContrastInterface,
                  title: const Text('High-contrast interface'),
                  onChanged: (value) =>
                      setLocalState(() => highContrastInterface = value),
                ),
                SwitchListTile(
                  value: reducedMotion,
                  title: const Text('Reduced motion'),
                  onChanged: (value) =>
                      setLocalState(() => reducedMotion = value),
                ),
                SwitchListTile(
                  value: screenReaderHints,
                  title: const Text('Screen-reader hints'),
                  onChanged: (value) =>
                      setLocalState(() => screenReaderHints = value),
                ),
                ListTile(
                  title: const Text('Preferred audio language'),
                  subtitle: TextField(
                    controller: audioLang,
                    decoration: const InputDecoration(hintText: 'en'),
                  ),
                ),
                ListTile(
                  title: const Text('Preferred subtitle language'),
                  subtitle: TextField(
                    controller: subLang,
                    decoration: const InputDecoration(hintText: 'en'),
                  ),
                ),
                ListTile(
                  title: const Text('Subtitle foreground color'),
                  subtitle: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final option in colorOptions)
                        ChoiceChip(
                          label: Text(option.key),
                          selected:
                              subtitleForeground.value == option.value.value,
                          onSelected: (_) => setLocalState(
                            () => subtitleForeground = option.value,
                          ),
                        ),
                    ],
                  ),
                ),
                ListTile(
                  title: const Text('Subtitle background color'),
                  subtitle: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final option in colorOptions)
                        ChoiceChip(
                          label: Text(option.key),
                          selected:
                              subtitleBackground.value == option.value.value,
                          onSelected: (_) => setLocalState(
                            () => subtitleBackground = option.value,
                          ),
                        ),
                    ],
                  ),
                ),
                ListTile(
                  title: const Text('Subtitle outline/shadow color'),
                  subtitle: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final option in colorOptions)
                        ChoiceChip(
                          label: Text(option.key),
                          selected: subtitleOutline.value == option.value.value,
                          onSelected: (_) => setLocalState(
                            () => subtitleOutline = option.value,
                          ),
                        ),
                    ],
                  ),
                ),
                ListTile(
                  title: const Text('Subtitle font family'),
                  subtitle: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final family in const [
                        'Default',
                        'Arial',
                        'Roboto',
                        'Noto Sans',
                        'Open Sans',
                        'Verdana',
                      ])
                        ChoiceChip(
                          label: Text(family),
                          selected: subtitleFontFamily == family,
                          onSelected: (_) =>
                              setLocalState(() => subtitleFontFamily = family),
                        ),
                    ],
                  ),
                ),
                ListTile(
                  title: Text(
                    'Subtitle font size: ${subtitleFontSize.toStringAsFixed(0)}',
                  ),
                  subtitle: Slider(
                    value: subtitleFontSize.clamp(26, 82),
                    min: 26,
                    max: 82,
                    onChanged: (value) =>
                        setLocalState(() => subtitleFontSize = value),
                  ),
                ),
                ListTile(
                  title: Text(
                    'Subtitle opacity: ${(subtitleOpacity * 100).round()}%',
                  ),
                  subtitle: Slider(
                    value: subtitleOpacity.clamp(0.2, 1.0),
                    min: 0.2,
                    max: 1.0,
                    onChanged: (value) =>
                        setLocalState(() => subtitleOpacity = value),
                  ),
                ),
                ListTile(
                  title: Text(
                    'Subtitle position: ${subtitlePosition.toStringAsFixed(0)}',
                  ),
                  subtitle: Slider(
                    value: subtitlePosition.clamp(10, 100),
                    min: 10,
                    max: 100,
                    onChanged: (value) =>
                        setLocalState(() => subtitlePosition = value),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.av_timer),
                  title: Text(
                    'Subtitle timing: ${subtitleDelaySeconds.toStringAsFixed(2)} s',
                  ),
                  subtitle: const Text(
                    'Adjust while the subtitles play, so you can see each change',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await _savePlayerPreferences();
                    await _applySubtitleRenderingPreferences();
                    if (ctx.mounted) Navigator.pop(ctx);
                    _openSubtitleAdjust();
                  },
                ),
                ListTile(
                  title: Text(
                    'Text scaling: ${playerTextScale.toStringAsFixed(2)}x',
                  ),
                  subtitle: Slider(
                    value: playerTextScale.clamp(0.8, 1.8),
                    min: 0.8,
                    max: 1.8,
                    onChanged: (value) =>
                        setLocalState(() => playerTextScale = value),
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed: () async {
                      preferredAudioLanguage = audioLang.text.trim().isEmpty
                          ? 'en'
                          : audioLang.text.trim().toLowerCase();
                      preferredSubtitleLanguage = subLang.text.trim().isEmpty
                          ? 'en'
                          : subLang.text.trim().toLowerCase();
                      await _savePlayerPreferences();
                      await _applySubtitleRenderingPreferences();
                      await _selectAudioByPolicy();
                      if (subtitlesEnabled) {
                        await _selectSubtitleByPolicy();
                      }
                      if (ctx.mounted) {
                        Navigator.pop(ctx);
                      }
                    },
                    child: const Text('Apply'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _importSubtitleFile() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Subtitle files',
          extensions: ['srt', 'ass', 'ssa', 'vtt', 'sub'],
        ),
      ],
    );
    if (file == null) {
      return;
    }
    final current = player;
    if (current == null) {
      return;
    }
    final platform = current.platform;
    if (platform is! NativePlayer) {
      // The web player draws subtitles itself, from the file's text.
      try {
        await _applySubtitleText(
          utf8.decode(await file.readAsBytes(), allowMalformed: true),
          file.name,
        );
      } catch (e) {
        if (mounted) {
          setState(() => error = '$e'.replaceFirst('Bad state: ', ''));
        }
      }
      return;
    }
    try {
      await platform.setProperty('sub-files-append', file.path);
      if (mounted) {
        setState(() => statusMessage = 'Subtitle file loaded: ${file.name}');
      }
    } catch (_) {
      if (mounted) {
        setState(() => error = 'Could not load subtitle file.');
      }
    }
  }

  Future<void> _subtitleQualityReport() async {
    final items = _realSubtitles;
    final summary = <String>[];
    if (items.isEmpty) {
      summary.add('No subtitle tracks were exposed by this source.');
    } else {
      for (final track in items) {
        final title = track.title ?? '(untitled)';
        final kind = _trackKindLabel(title);
        final lang = _langLabel(track.language);
        summary.add('$lang · $kind · $title');
      }
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Subtitle quality report'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(child: Text(summary.join('\n'))),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<Map<String, dynamic>> _loadSubtitleProviderPrefs() async {
    final legacy = await memory.loadPrefs(widget.profileKey);
    final profileId = int.tryParse(widget.profileKey);
    if (profileId == null) {
      return legacy;
    }
    final home = await HomePreferences().subtitleProviderSettings(profileId);
    final merged = <String, dynamic>{...legacy, ...home};
    return merged;
  }

  Future<void> _saveSubtitleProviderPrefs(Map<String, dynamic> next) async {
    final profileId = int.tryParse(widget.profileKey);
    if (profileId != null) {
      await HomePreferences().saveSubtitleProviderSettings(profileId, next);
    }
    final merged = await memory.loadPrefs(widget.profileKey);
    merged.addAll(next);
    await memory.savePrefs(widget.profileKey, merged);
  }

  /// Shows subtitle text in the player: drawn over the picture on the web,
  /// added as a track on the apps.
  Future<void> _applySubtitleText(String text, String label) async {
    if (kIsWeb) {
      final cues = parseSubtitleCues(text);
      if (cues.isEmpty) {
        throw StateError('That subtitle file had no readable lines.');
      }
      if (!mounted) return;
      setState(() {
        _webCues = cues;
        _selectedServerSubtitle = null;
        subtitlesEnabled = true;
        statusMessage = 'Subtitles: $label';
      });
      return;
    }
    final platform = player?.platform;
    if (platform is! NativePlayer) {
      throw StateError('Subtitles cannot be loaded into this player.');
    }
    final path = await subtitleProviders.saveTextToTemp(
      text,
      baseName: _activeMedia.title,
    );
    await platform.setProperty('sub-files-append', path);
    if (mounted) {
      setState(() => statusMessage = 'Subtitles: $label');
    }
  }

  /// Subtitle files already fetched in this window, so previewing one and
  /// then using it downloads it once (providers limit downloads per day).
  final Map<String, String> _onlineSubtitleCache = {};

  Future<String> _onlineSubtitleText(
    OnlineSubtitle item,
    Map<String, dynamic> prefs,
  ) async {
    final key = '${item.provider}|${item.id}';
    final cached = _onlineSubtitleCache[key];
    if (cached != null) return cached;
    final text = await OnlineSubtitles().download(
      item,
      keys: OnlineSubtitles.keysFrom(prefs),
      context: SubtitleQuery.fromMedia(
        _activeMedia.title,
        _activeMedia.subtitle ?? '',
      ),
      language: preferredSubtitleLanguage,
    );
    _onlineSubtitleCache[key] = text;
    return text;
  }

  /// Shows the first lines of a subtitle (and how long it runs) so it can be
  /// judged before it is loaded. True when the viewer chose to use it.
  Future<bool> _previewOnlineSubtitle(
    OnlineSubtitle item,
    Map<String, dynamic> prefs,
  ) async {
    final text = await _onlineSubtitleText(item, prefs);
    final cues = parseSubtitleCues(text);
    if (!mounted) return false;
    String clock(Duration value) {
      final total = value.inSeconds;
      final h = total ~/ 3600;
      final m = (total % 3600) ~/ 60;
      final s = total % 60;
      final mm = m.toString().padLeft(h > 0 ? 2 : 1, '0');
      final ss = s.toString().padLeft(2, '0');
      return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
    }

    final last = cues.isEmpty ? Duration.zero : cues.last.end;
    final mismatch =
        cues.isNotEmpty &&
        duration > Duration.zero &&
        (duration - last).abs() > const Duration(minutes: 8);
    final use = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Preview · ${item.release.isNotEmpty ? item.release : item.title}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        content: SizedBox(
          width: 560,
          child: cues.isEmpty
              ? const Text('This file had no readable subtitle lines.')
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${cues.length} lines · first at ${clock(cues.first.start)}'
                      ' · last ends ${clock(last)}'
                      '${duration > Duration.zero ? ' (video is ${clock(duration)})' : ''}',
                    ),
                    if (mismatch)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text(
                          'The length is quite different from this video, so '
                          'it may be for another cut. Use the timing control '
                          'if it drifts.',
                          style: TextStyle(color: Color(0xFFFFB454)),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final cue in cues.take(14))
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 3),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 58,
                                    child: Text(
                                      clock(cue.start),
                                      style: const TextStyle(
                                        color: Colors.white54,
                                      ),
                                    ),
                                  ),
                                  Expanded(child: Text(cue.text)),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Back'),
          ),
          FilledButton(
            onPressed: cues.isEmpty ? null : () => Navigator.pop(ctx, true),
            child: const Text('Use these subtitles'),
          ),
        ],
      ),
    );
    return use == true;
  }

  Future<void> _useOnlineSubtitle(
    OnlineSubtitle item,
    Map<String, dynamic> prefs,
  ) async {
    final text = await _onlineSubtitleText(item, prefs);
    await _applySubtitleText(
      text,
      '${item.release.isNotEmpty ? item.release : item.title} · ${item.providerLabel}',
    );
  }

  /// When a video has no subtitles of its own (most provider files), look
  /// one up and load the best match, so they show up without any steps.
  /// Runs once per video, and only if subtitles are switched on.
  Future<void> _autoOnlineSubtitles(Player target) async {
    final url = _activeMedia.streamUrl;
    if (_autoSubtitleFor == url) return;
    _autoSubtitleFor = url;
    if (!subtitlesEnabled) return;
    // Give the file time to report any subtitles it carries.
    await Future<void>.delayed(const Duration(seconds: 4));
    if (!mounted ||
        (player != null && !identical(player, target)) ||
        _activeMedia.streamUrl != url) {
      return;
    }
    if (_realSubtitles.isNotEmpty ||
        _webCues.isNotEmpty ||
        _pickableServerSubtitles.isNotEmpty) {
      return;
    }
    try {
      final prefs = await _loadSubtitleProviderPrefs();
      // The dashboard checks its library first, then looks for the subtitle
      // made for this exact file, so nothing is downloaded twice.
      final found = await OnlineSubtitles().auto(
        SubtitleQuery.fromMedia(
          _activeMedia.title,
          _activeMedia.subtitle ?? '',
        ),
        language: preferredSubtitleLanguage,
        streamUrl: url,
        keys: OnlineSubtitles.keysFrom(prefs),
      );
      if (found == null || !mounted || _activeMedia.streamUrl != url) return;
      await _applySubtitleText(found.text, found.label);
    } on SubtitleKeysMissing {
      // Nothing set up yet: the picker's "Find subtitles online" explains.
    } catch (error) {
      AppLog.warn(
        LogCategory.playback,
        'Automatic subtitle lookup failed',
        error: error,
      );
    }
  }

  /// "Find subtitles online": search OpenSubtitles / SubDL for this video
  /// and load the one the viewer picks.
  Future<void> _findSubtitlesOnline() async {
    final prefs = await _loadSubtitleProviderPrefs();
    final parsed = SubtitleQuery.fromMedia(
      _activeMedia.title,
      _activeMedia.subtitle ?? '',
    );
    final query = TextEditingController(text: parsed.title);
    final openApiKey = TextEditingController(
      text: prefs['openSubtitlesApiKey']?.toString() ?? '',
    );
    final openUser = TextEditingController(
      text: prefs['openSubtitlesUsername']?.toString() ?? '',
    );
    final openPass = TextEditingController(
      text: prefs['openSubtitlesPassword']?.toString() ?? '',
    );
    final subdlKey = TextEditingController(
      text: prefs['subdlApiKey']?.toString() ?? '',
    );
    var busy = false;
    var localError = '';
    var showKeys = false;
    var results = <OnlineSubtitle>[];
    StateSetter? setDialog;

    Map<String, dynamic> typedKeys() => {
      'openSubtitlesApiKey': openApiKey.text.trim(),
      'openSubtitlesUsername': openUser.text.trim(),
      'openSubtitlesPassword': openPass.text.trim(),
      'subdlApiKey': subdlKey.text.trim(),
    };

    Future<void> doSearch() async {
      busy = true;
      localError = '';
      setDialog?.call(() {});
      final keys = typedKeys();
      try {
        results = await OnlineSubtitles().search(
          SubtitleQuery(
            title: query.text.trim(),
            season: parsed.season,
            episode: parsed.episode,
            year: parsed.year,
          ),
          language: preferredSubtitleLanguage,
          keys: OnlineSubtitles.keysFrom(keys),
        );
        if (OnlineSubtitles.keysFrom(keys).isNotEmpty) {
          await _saveSubtitleProviderPrefs(keys);
        }
        if (results.isEmpty) {
          localError =
              'No "$preferredSubtitleLanguage" subtitles found for that title.';
        }
      } on SubtitleKeysMissing catch (error) {
        showKeys = true;
        localError = '$error';
      } catch (error) {
        localError = '$error'.replaceFirst('Bad state: ', '');
      } finally {
        busy = false;
        setDialog?.call(() {});
      }
    }

    final dialog = showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setLocalState) {
          setDialog = setLocalState;
          return AlertDialog(
            title: const Text('Find subtitles online'),
            content: SizedBox(
              width: 680,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (parsed.isEpisode)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          'Season ${parsed.season} · Episode ${parsed.episode}',
                        ),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: query,
                            decoration: const InputDecoration(
                              labelText: 'Title',
                            ),
                            onSubmitted: (_) => doSearch(),
                          ),
                        ),
                        const SizedBox(width: 10),
                        FilledButton.icon(
                          onPressed: busy ? null : doSearch,
                          icon: const Icon(Icons.search),
                          label: const Text('Search'),
                        ),
                      ],
                    ),
                    if (busy)
                      const Padding(
                        padding: EdgeInsets.only(top: 12),
                        child: LinearProgressIndicator(),
                      ),
                    if (localError.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          localError,
                          style: TextStyle(color: _LiveTvMediaPaint.warning),
                        ),
                      ),
                    // The dashboard holds the provider keys for everyone; this
                    // only appears if it has none set up.
                    if (showKeys)
                    ExpansionTile(
                      key: ValueKey(showKeys),
                      initiallyExpanded: showKeys,
                      tilePadding: EdgeInsets.zero,
                      title: const Text('Provider accounts (free)'),
                      subtitle: const Text(
                        'OpenSubtitles and SubDL give a free API key at '
                        'opensubtitles.com/consumers and subdl.com.',
                      ),
                      children: [
                        TextField(
                          controller: openApiKey,
                          decoration: const InputDecoration(
                            labelText: 'OpenSubtitles API key',
                          ),
                        ),
                        TextField(
                          controller: openUser,
                          decoration: const InputDecoration(
                            labelText: 'OpenSubtitles username (for downloads)',
                          ),
                        ),
                        TextField(
                          controller: openPass,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'OpenSubtitles password',
                          ),
                        ),
                        TextField(
                          controller: subdlKey,
                          decoration: const InputDecoration(
                            labelText: 'SubDL API key (alternative)',
                          ),
                        ),
                      ],
                    ),
                    for (final item in results)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          item.release.isNotEmpty ? item.release : item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${item.providerLabel} · ${item.language}'
                          '${item.hearingImpaired ? ' · SDH' : ''}'
                          '${item.downloads > 0 ? ' · ${item.downloads} downloads' : ''}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              onPressed: busy
                                  ? null
                                  : () async {
                                      busy = true;
                                      localError = '';
                                      setLocalState(() {});
                                      try {
                                        final use = await _previewOnlineSubtitle(
                                          item,
                                          typedKeys(),
                                        );
                                        if (use) {
                                          await _useOnlineSubtitle(
                                            item,
                                            typedKeys(),
                                          );
                                          if (dialogContext.mounted) {
                                            Navigator.pop(dialogContext);
                                          }
                                          return;
                                        }
                                      } catch (error) {
                                        localError = '$error'.replaceFirst(
                                          'Bad state: ',
                                          '',
                                        );
                                      }
                                      busy = false;
                                      setLocalState(() {});
                                    },
                              child: const Text('Preview'),
                            ),
                            const SizedBox(width: 6),
                            FilledButton(
                              onPressed: busy
                                  ? null
                                  : () async {
                                      busy = true;
                                      localError = '';
                                      setLocalState(() {});
                                      try {
                                        await _useOnlineSubtitle(
                                          item,
                                          typedKeys(),
                                        );
                                        if (dialogContext.mounted) {
                                          Navigator.pop(dialogContext);
                                        }
                                      } catch (error) {
                                        localError = '$error'.replaceFirst(
                                          'Bad state: ',
                                          '',
                                        );
                                        busy = false;
                                        setLocalState(() {});
                                      }
                                    },
                              child: const Text('Use'),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Close'),
              ),
            ],
          );
        },
      ),
    );
    unawaited(doSearch());
    await dialog;
  }

  Future<void> _translationAuthorizedWorkflow() async {
    final prefs = await _loadSubtitleProviderPrefs();
    final textInput = TextEditingController();
    final source = TextEditingController(text: preferredSubtitleLanguage);
    final target = TextEditingController(text: preferredAudioLanguage);
    final endpoint = TextEditingController(
      text:
          prefs['translateEndpoint']?.toString() ??
          'https://libretranslate.com/translate',
    );
    final apiKey = TextEditingController(
      text: prefs['translateApiKey']?.toString() ?? '',
    );
    var translated = '';
    var localError = '';
    var busy = false;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocalState) => AlertDialog(
          title: const Text('Subtitle translation'),
          content: SizedBox(
            width: 680,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: textInput,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Text to translate',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: source,
                          decoration: const InputDecoration(
                            labelText: 'From (lang code)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: target,
                          decoration: const InputDecoration(
                            labelText: 'To (lang code)',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: endpoint,
                    decoration: const InputDecoration(
                      labelText: 'LibreTranslate endpoint',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: apiKey,
                    decoration: const InputDecoration(
                      labelText: 'LibreTranslate API key (optional)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      FilledButton.icon(
                        onPressed: busy
                            ? null
                            : () async {
                                setLocalState(() {
                                  busy = true;
                                  localError = '';
                                  translated = '';
                                });
                                try {
                                  translated = await subtitleProviders
                                      .translateText(
                                        text: textInput.text,
                                        fromLanguage: source.text.trim().isEmpty
                                            ? 'auto'
                                            : source.text.trim(),
                                        toLanguage: target.text.trim().isEmpty
                                            ? 'en'
                                            : target.text.trim(),
                                        providerConfig: {
                                          'translateEndpoint': endpoint.text
                                              .trim(),
                                          'translateApiKey': apiKey.text.trim(),
                                        },
                                      );
                                  await _saveSubtitleProviderPrefs({
                                    'translateEndpoint': endpoint.text.trim(),
                                    'translateApiKey': apiKey.text.trim(),
                                  });
                                } catch (e) {
                                  localError = e.toString().replaceFirst(
                                    'Bad state: ',
                                    '',
                                  );
                                } finally {
                                  setLocalState(() => busy = false);
                                }
                              },
                        icon: const Icon(Icons.translate),
                        label: const Text('Translate'),
                      ),
                      const SizedBox(width: 10),
                      if (busy) const CircularProgressIndicator(strokeWidth: 2),
                    ],
                  ),
                  if (localError.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        localError,
                        style: TextStyle(color: _LiveTvMediaPaint.warning),
                      ),
                    ),
                  if (translated.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: SelectableText(translated),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickSecondarySubtitleTrack() async {
    final current = player;
    if (current == null || _realSubtitles.isEmpty) {
      return;
    }
    final platform = current.platform;
    if (platform is! NativePlayer) {
      return;
    }
    final pick = await showModalBottomSheet<SubtitleTrack>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          children: [
            const ListTile(
              title: Text(
                'Secondary subtitle track',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            for (var i = 0; i < _realSubtitles.length; i++)
              ListTile(
                title: Text(_subtitleTrackTitle(_realSubtitles[i], i)),
                onTap: () => Navigator.pop(ctx, _realSubtitles[i]),
              ),
          ],
        ),
      ),
    );
    if (pick == null) {
      return;
    }
    try {
      await platform.setProperty('secondary-sid', '${pick.id}');
      if (mounted) {
        setState(() => statusMessage = 'Secondary subtitle enabled.');
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          error =
              'Multiple simultaneous subtitles are not supported by this platform/stream.';
        });
      }
    }
  }

  Future<void> _seekToPreview(double value) async {
    final current = player;
    if (current == null) {
      return;
    }
    final target = value.round().clamp(0, duration.inMilliseconds);
    _lastManualSeekAtUtc = DateTime.now().toUtc();
    _lastManualSeekTargetMs = target;
    await current.seek(Duration(milliseconds: target));
    if (mounted) {
      setState(() {
        position = Duration(milliseconds: target);
        scrubPreviewMs = null;
      });
    } else {
      scrubPreviewMs = null;
    }
  }

  Widget _seekThumbnailPreview() {
    final previewMs = scrubPreviewMs;
    if (previewMs == null) {
      return const SizedBox.shrink();
    }
    return Container(
      width: 170,
      height: 96,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface.withAlpha(210),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _LiveTvMediaPaint.onSurface24),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: _currentTopPosterUrl()?.trim().isNotEmpty == true
                  ? NetImage(
                      _currentTopPosterUrl()!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          ColoredBox(color: context.millitopTheme.panelColor),
                    )
                  : ColoredBox(color: context.millitopTheme.panelColor),
            ),
          ),
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface.withAlpha(192),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(
                  _clockText(Duration(milliseconds: previewMs.round())),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleFullscreen() async {
    await _setFullscreen(!fullscreen);
  }

  Future<void> _minimizeToPipAndGoHome() async {
    if (fullscreen != _fullscreenOnEntry) {
      await _setFullscreen(_fullscreenOnEntry);
    }
    // A TV remote cannot reach the corner window, so on Android TV leaving the
    // player stops playback instead of leaving it running out of reach.
    if (AndroidTvPlatform.instance.isTv) {
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
      return;
    }
    final current = player;
    final controller = video;
    if (current == null || controller == null) {
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
      return;
    }
    await _saveProgressSnapshot();
    _pushProgressToServer(urgent: true);
    playbackStatusTimer?.cancel();
    playbackStatusTimer = null;
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
    subscriptions.clear();
    player = null;
    video = null;
    await PipPlaybackController.instance.minimize(
      PipPlaybackSession(
        player: current,
        video: controller,
        title: _activeMedia.title,
        subtitle: _activeMedia.subtitle,
        seekable: true,
        restore: () => _restoredScreen(current, controller),
        onClose: () async {
          WatchPartyService.instance.unregisterLocalPlayback(current);
          try {
            await current.dispose().timeout(const Duration(seconds: 8));
          } catch (_) {}
        },
      ),
    );
    if (mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  Future<void> _pickSubtitle() async {
    final current = player;
    if (current == null) {
      return;
    }
    final options = _realSubtitles;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          children: [
            const ListTile(
              title: Text(
                'Subtitle Tracks',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.upload_file_outlined),
              title: const Text('Import subtitle file'),
              subtitle: const Text('Load SRT, ASS, SSA, VTT, or SUB file'),
              onTap: () async {
                Navigator.pop(ctx);
                await _importSubtitleFile();
              },
            ),
            ListTile(
              leading: const Icon(Icons.travel_explore),
              title: const Text('Find subtitles online'),
              subtitle: const Text('Search OpenSubtitles and SubDL for this title'),
              onTap: () async {
                Navigator.pop(ctx);
                await _findSubtitlesOnline();
              },
            ),
            ListTile(
              leading: const Icon(Icons.av_timer),
              title: const Text('Subtitle timing'),
              subtitle: const Text('Nudge earlier or later while watching'),
              onTap: () {
                Navigator.pop(ctx);
                _openSubtitleAdjust();
              },
            ),
            ListTile(
              leading: const Icon(Icons.tune),
              title: const Text('Subtitle appearance & timing'),
              subtitle: const Text(
                'Font, size, colors, and subtitle delay/offset',
              ),
              onTap: () async {
                Navigator.pop(ctx);
                await _openSubtitleAccessibilitySettings();
              },
            ),
            if (options.isEmpty && _pickableServerSubtitles.isEmpty)
              const ListTile(
                leading: Icon(Icons.info_outline),
                title: Text('No embedded subtitle tracks'),
                subtitle: Text('Find subtitles online or import a file.'),
              ),
            if (_pickableServerSubtitles.isNotEmpty || options.isNotEmpty)
              ListTile(
                leading: Icon(
                  selectedTrack.subtitle.id == 'no'
                      ? Icons.check_circle
                      : Icons.subtitles_off_outlined,
                ),
                title: const Text('Subtitles off'),
                onTap: () async {
                  try {
                    await current.setSubtitleTrack(SubtitleTrack.no());
                  } catch (_) {}
                  if (mounted) {
                    setState(() {
                      _selectedServerSubtitle = null;
                      _webCues = const [];
                    });
                  }
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                  }
                },
              ),
            for (final subtitle in _pickableServerSubtitles)
              ListTile(
                leading: Icon(
                  identical(_selectedServerSubtitle, subtitle) &&
                          (kIsWeb || selectedTrack.subtitle.uri)
                      ? Icons.check_circle
                      : Icons.subtitles_outlined,
                ),
                title: Text(subtitle.title),
                subtitle: Text(
                  [
                    if (_langLabel(subtitle.language) != 'Unknown')
                      _langLabel(subtitle.language),
                    subtitle.isExternal ? 'Subtitle file' : 'From the video',
                    if (subtitle.isForced) 'Forced',
                  ].join(' • '),
                ),
                onTap: () async {
                  try {
                    await _loadServerSubtitle(current, subtitle);
                  } catch (_) {
                    if (mounted) {
                      setState(
                        () => error =
                            'These subtitles could not be loaded. Try another track.',
                      );
                    }
                  }
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                  }
                },
              ),
            for (var i = 0; i < options.length; i++)
              Builder(
                builder: (context) {
                  final track = options[i];
                  return ListTile(
                    leading: Icon(
                      selectedTrack.subtitle == track
                          ? Icons.check_circle
                          : Icons.subtitles_outlined,
                    ),
                    title: Text(_subtitleTrackTitle(track, i)),
                    subtitle: Text(
                      [
                        if (_langLabel(track.language) != 'Unknown')
                          _langLabel(track.language),
                        _trackKindLabel(track.title ?? ''),
                      ].join(' • '),
                    ),
                    onTap: () async {
                      try {
                        await current.setSubtitleTrack(track);
                        final subtitleLabel =
                            '${track.title ?? ''} ${track.language ?? ''}'
                                .toLowerCase();
                        final likelyImageSubtitle =
                            subtitleLabel.contains('pgs') ||
                            subtitleLabel.contains('dvd') ||
                            subtitleLabel.contains('vobsub');
                        if (mounted) {
                          setState(() {
                            if (likelyImageSubtitle) {
                              transcodeReason =
                                  'Selected subtitle may require provider-side burn-in on some servers.';
                              qualityRoute = 'compatibility-constrained';
                            } else {
                              transcodeReason =
                                  'Subtitle track switched without forced transcoding.';
                            }
                          });
                        }
                      } catch (_) {
                        if (mounted) {
                          setState(() {
                            error =
                                'This subtitle format could not be rendered on this platform. Try another track or compatible playback.';
                          });
                        }
                      }
                      if (ctx.mounted) {
                        Navigator.pop(ctx);
                      }
                    },
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _seekRelative(Duration delta) async {
    final current = player;
    if (current == null || duration <= Duration.zero) {
      return;
    }
    final target = (position + delta).inMilliseconds.clamp(
      0,
      duration.inMilliseconds,
    );
    _lastManualSeekAtUtc = DateTime.now().toUtc();
    _lastManualSeekTargetMs = target;
    await current.seek(Duration(milliseconds: target));
    if (mounted) {
      setState(() => position = Duration(milliseconds: target));
    } else {
      position = Duration(milliseconds: target);
    }
  }

  Future<void> _seekByConfigured(
    int direction, {
    bool accelerated = false,
  }) async {
    final step = seekIncrementSeconds * (accelerated ? 3 : 1);
    await _seekRelative(Duration(seconds: step * direction));
  }

  Future<void> _togglePlayPause() async {
    final current = player;
    if (current == null) {
      return;
    }
    if (playing) {
      await current.pause();
    } else {
      await current.play();
    }
  }

  String _clockText(Duration value) {
    final totalSeconds = value.inSeconds.clamp(0, 359999);
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  String _runtimeText(Duration value) {
    final totalMinutes = value.inMinutes;
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    if (hours > 0) {
      return '${hours}h ${minutes.toString().padLeft(2, '0')}m';
    }
    return '${minutes}m';
  }

  String _endTimeText(Duration remaining) {
    final end = DateTime.now().add(remaining);
    var hour = end.hour;
    final suffix = hour >= 12 ? 'PM' : 'AM';
    hour = hour % 12;
    if (hour == 0) {
      hour = 12;
    }
    return '$hour:${end.minute.toString().padLeft(2, '0')} $suffix';
  }

  Duration _remainingDuration() {
    final remaining = duration - position;
    if (remaining.isNegative) {
      return Duration.zero;
    }
    return remaining;
  }

  Future<void> _showRemoteControlHelp() async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remote & keyboard controls'),
        content: const SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Text(
              'Space/Enter: Play or pause\n'
              'Left/Right: Seek by configured step\n'
              'Up/Down: Volume +/- 10%\n'
              'M: Mute or unmute\n'
              'F: Toggle fullscreen\n'
              'C: Subtitle tracks\n'
              'A: Audio tracks\n'
              'Q: Quality tracks\n'
              'P: Back to home with PiP\n'
              'Esc / Back: Close panel, then exit fullscreen, then go back\n'
              'H: Show this help\n\n'
              'When buffering/transcoding, open Playback stats and choose Try compatible playback.',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _openSpeedPicker() async {
    final selected = await showModalBottomSheet<double>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text(
                'Playback speed',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            for (final speed in const [0.5, 1.0, 1.25, 1.5, 2.0])
              ListTile(
                leading: Icon(
                  (playbackSpeed - speed).abs() < 0.001
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                ),
                title: Text(
                  '${speed.toStringAsFixed(speed == 1.25 || speed == 1.5 ? 2 : 1)}×',
                ),
                onTap: () => Navigator.pop(ctx, speed),
              ),
          ],
        ),
      ),
    );
    if (selected != null) {
      await _setPlaybackSpeed(selected);
    }
  }

  Future<void> _openPlaybackSettings() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text(
                'Playback settings',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.graphic_eq),
              title: const Text('Audio track'),
              subtitle: const Text('Select audio language and mix'),
              onTap: () => Navigator.pop(ctx, 'audio'),
            ),
            ListTile(
              leading: const Icon(Icons.high_quality_outlined),
              title: const Text('Video quality'),
              subtitle: const Text('Choose a quality profile'),
              onTap: () => Navigator.pop(ctx, 'quality'),
            ),
            ListTile(
              leading: const Icon(Icons.keyboard),
              title: const Text('Remote shortcuts'),
              subtitle: const Text('View keyboard and remote controls'),
              onTap: () => Navigator.pop(ctx, 'shortcuts'),
            ),
          ],
        ),
      ),
    );
    if (selected == 'audio') {
      await _pickAudioTrack();
    } else if (selected == 'quality') {
      await _pickVideoTrackQuality();
    } else if (selected == 'shortcuts') {
      await _showRemoteControlHelp();
    }
  }

  @override
  Widget build(BuildContext context) {
    final activePlayer = player;
    final activeVideo = video;
    final playerPanel =
        showSeriesEpisodesPanel && _seriesMode && _hasSeriesEpisodes
        ? PlayerSidePanel.episodes
        : (showMovieQueuePanel ? PlayerSidePanel.queue : PlayerSidePanel.none);

    Future<void> onPanelChanged(PlayerSidePanel panel) async {
      setState(() {
        showMovieQueuePanel = panel == PlayerSidePanel.queue;
        showSeriesEpisodesPanel = panel == PlayerSidePanel.episodes;
      });
    }

    final shortcutBindings = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.escape): () {
        unawaited(_handleBackIntent());
      },
      const SingleActivator(LogicalKeyboardKey.goBack): () {
        unawaited(_handleBackIntent());
      },
      const SingleActivator(LogicalKeyboardKey.home): () {
        unawaited(_handleBackIntent());
      },
      const SingleActivator(LogicalKeyboardKey.browserHome): () {
        unawaited(_handleBackIntent());
      },
      const SingleActivator(LogicalKeyboardKey.goHome): () {
        unawaited(_handleBackIntent());
      },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.keyP): () {
          unawaited(_minimizeToPipAndGoHome());
        },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.enter): () {
          unawaited(_togglePlayPause());
        },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.space): () {
          unawaited(_togglePlayPause());
        },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
          unawaited(_seekByConfigured(-1));
        },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.arrowRight): () {
          unawaited(_seekByConfigured(1));
        },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.arrowUp): () {
          unawaited(_setVolume((volume + 10).clamp(0, 100).toDouble()));
        },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.arrowDown): () {
          unawaited(_setVolume((volume - 10).clamp(0, 100).toDouble()));
        },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.keyM): () {
          unawaited(_toggleMute());
        },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.keyF): () {
          unawaited(_toggleFullscreen());
        },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.keyC): () {
          unawaited(_pickSubtitle());
        },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.keyA): () {
          unawaited(_pickAudioTrack());
        },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.keyQ): () {
          unawaited(_pickVideoTrackQuality());
        },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.keyH): () {
          unawaited(_showRemoteControlHelp());
        },
      const SingleActivator(LogicalKeyboardKey.f2): () {
        unawaited(MavaeAccess.show());
      },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.keyZ): () {
          _openSubtitleAdjust();
          unawaited(_setSubtitleDelay(subtitleDelaySeconds - 0.1));
        },
      if (!_globalShortcutsSuppressed)
        const SingleActivator(LogicalKeyboardKey.keyX): () {
          _openSubtitleAdjust();
          unawaited(_setSubtitleDelay(subtitleDelaySeconds + 0.1));
        },
    };

    return PopScope(
      canPop: _canSystemPop,
      onPopInvokedWithResult: (didPop, __) {
        unawaited(_handleBackIntent(didPop: didPop));
      },
      child: CallbackShortcuts(
        bindings: shortcutBindings,
        child: Focus(
          autofocus: true,
          child: MouseRegion(
            cursor: controlsVisible
                ? MouseCursor.defer
                : SystemMouseCursors.none,
            onHover: (_) => _registerControlsInteraction(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _registerControlsInteraction,
              onPanStart: (_) => _registerControlsInteraction(),
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(
                    playerTextScale.clamp(0.8, 1.8),
                  ),
                ),
                child: Scaffold(
                  backgroundColor: Colors.black,
                  body: activePlayer == null || activeVideo == null
                      ? const Center(child: CircularProgressIndicator())
                      : Stack(
                          fit: StackFit.expand,
                          children: [
                            MediaPlayerChrome(
                          video: Stack(
                            fit: StackFit.expand,
                            children: [
                              Video(
                                controller: activeVideo,
                                controls: NoVideoControls,
                              ),
                              _webSubtitleOverlay(),
                            ],
                          ),
                          title: _activeMedia.title,
                          metadata: _currentTopMetaLine(),
                          description: null,
                          poster:
                              _currentTopPosterUrl()?.trim().isNotEmpty == true
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: NetImage(
                                    _currentTopPosterUrl()!,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) =>
                                        const Icon(Icons.movie_outlined),
                                  ),
                                )
                              : null,
                          playing: playing,
                          position: position,
                          duration: duration,
                          volume: volume,
                          muted: muted,
                          speed: playbackSpeed,
                          onPlayPause: () => unawaited(_togglePlayPause()),
                          onSeek: (target) => unawaited(
                            _seekToPreview(target.inMilliseconds.toDouble()),
                          ),
                          onSeekBack: () => unawaited(_seekByConfigured(-1)),
                          onSeekForward: () => unawaited(_seekByConfigured(1)),
                          seekIntervalSeconds: seekIncrementSeconds,
                          onToggleMute: () => unawaited(_toggleMute()),
                          onVolumeChanged: (value) =>
                              unawaited(_setVolume(value)),
                          onDescription: () =>
                              unawaited(_showCurrentDescription()),
                          onToggleFavorite: _canManageCurrentLibraryItem
                              ? () => unawaited(_toggleCurrentFavorite())
                              : null,
                          favoriteActive: _currentIsFavorite,
                          onAddToPlaylist: _canManageCurrentLibraryItem
                              ? () => unawaited(_addCurrentToPlaylist())
                              : null,
                          onPreviousQueueItem: _hasMixedSession
                              ? () => unawaited(_switchToMixedPrevious())
                              : null,
                          onNextQueueItem: _hasMixedSession
                              ? () => unawaited(_switchToMixedNext())
                              : null,
                          queuePositionLabel: _hasMixedSession
                              ? _mixedQueueLabel()
                              : null,
                          onSubtitles: _pickSubtitle,
                          onSpeed: () => unawaited(_openSpeedPicker()),
                          onSettings: () => unawaited(_openPlaybackSettings()),
                          onFullscreen: () => unawaited(_toggleFullscreen()),
                          onMavae: MavaeAccess.available
                              ? () => unawaited(MavaeAccess.show())
                              : null,
                          onBack: () => unawaited(_handleBackIntent()),
                          onSleepTimer: () => unawaited(
                            showSleepModeSheet(
                              context,
                              profileId: _resolvedProfileId,
                            ),
                          ),
                          sleepTimerActive: SleepMode.instance.deadline != null,
                          sleepTimerRemaining:
                              SleepMode.instance.deadline == null
                              ? null
                              : SleepMode.instance.remaining,
                          nowPlayingLabel: _nowPlayingLabel,
                          upNextLabel: _upNextLabel,
                          autoplayOn: autoplayNext,
                          onPipHome: () => unawaited(_minimizeToPipAndGoHome()),
                          panel: playerPanel,
                          onPanelChanged: (panel) {
                            unawaited(onPanelChanged(panel));
                          },
                          queuePanel: FocusScope(
                            node: _panelFocusNode,
                            child: _buildMovieQueueSidePanel(),
                          ),
                          episodesPanel: _seriesMode && _hasSeriesEpisodes
                              ? FocusScope(
                                  node: _panelFocusNode,
                                  child: _buildSeriesEpisodesSidePanel(),
                                )
                              : null,
                          onPreviousEpisode:
                              _seriesMode && _hasPreviousSeriesEpisode
                              ? () => unawaited(
                                  _openSeriesEpisodeAt(
                                    _seriesEpisodeIndex - 1,
                                    status: 'Starting previous episode...',
                                  ),
                                )
                              : null,
                          onNextEpisode: _seriesMode && _hasNextSeriesEpisode
                              ? () => unawaited(
                                  _openSeriesEpisodeAt(
                                    _seriesEpisodeIndex + 1,
                                    status: _nextSeriesEpisodeLabel == null
                                        ? 'Starting next episode...'
                                        : 'Starting $_nextSeriesEpisodeLabel...',
                                  ),
                                )
                              : null,
                          fullscreen: fullscreen,
                          visible: controlsVisible,
                          onReveal: !controlsVisible
                              ? () {
                                  _registerControlsInteraction();
                                  setState(() => controlsVisible = true);
                                }
                              : null,
                        ),
                            if (_subtitleAdjustOpen) _subtitleAdjustPanel(),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SeriesDetailsScreen extends StatefulWidget {
  final LiveTvSeriesDetails details;
  final String? status;
  final String? contentRating;
  final List<String> genres;
  final List<LiveTvPersonCredit> castCredits;
  final List<LiveTvRelatedTitle> relatedItems;
  final bool followed;
  final String? nextUpLabel;
  final bool hasNewEpisode;
  final double seriesProgress;
  final Future<void> Function(LiveTvSeriesEpisode episode) onPlay;
  final Future<void> Function(LiveTvSeriesEpisode episode) onEpisodeDetails;
  final Future<void> Function() onToggleFollow;
  final Future<void> Function() onAddToPlaylist;
  const _SeriesDetailsScreen({
    required this.details,
    this.status,
    this.contentRating,
    this.genres = const [],
    this.castCredits = const [],
    this.relatedItems = const [],
    required this.followed,
    this.nextUpLabel,
    required this.hasNewEpisode,
    required this.seriesProgress,
    required this.onPlay,
    required this.onEpisodeDetails,
    required this.onToggleFollow,
    required this.onAddToPlaylist,
  });

  @override
  State<_SeriesDetailsScreen> createState() => _SeriesDetailsScreenState();
}

class _SeriesDetailsScreenState extends State<_SeriesDetailsScreen> {
  late int season;
  bool spoilerSafe = false;
  late bool followed;
  final VideoPlaybackMemory _memory = VideoPlaybackMemory();
  Map<String, Map<String, dynamic>> _progress = {};

  @override
  void initState() {
    super.initState();
    season = widget.details.episodes.first.season;
    followed = widget.followed;
    unawaited(_loadProgress());
  }

  /// Saved position for every episode, whatever source it came from.
  Future<void> _loadProgress() async {
    final next = <String, Map<String, dynamic>>{};
    for (final episode in widget.details.episodes) {
      try {
        final record = await _memory.loadProgress(episode.streamUrl);
        if (record.isNotEmpty) {
          next[episode.streamUrl] = record;
        }
      } catch (_) {}
    }
    if (mounted) {
      setState(() => _progress = next);
    }
  }

  bool _isWatched(LiveTvSeriesEpisode e) {
    final r = _progress[e.streamUrl];
    return r != null && r['complete'] == true;
  }

  /// 0..1 for an episode that was started but not finished.
  double? _partial(LiveTvSeriesEpisode e) {
    final r = _progress[e.streamUrl];
    if (r == null || r['complete'] == true) {
      return null;
    }
    final position = (r['positionMs'] as num?)?.toInt() ?? 0;
    final duration = (r['durationMs'] as num?)?.toInt() ?? 0;
    if (position <= 0 || duration <= 0) {
      return null;
    }
    return (position / duration).clamp(0.0, 1.0);
  }

  List<LiveTvSeriesEpisode> get _ordered => [...widget.details.episodes]
    ..sort((a, b) {
      final bySeason = a.season.compareTo(b.season);
      return bySeason != 0 ? bySeason : a.episode.compareTo(b.episode);
    });

  DateTime _touched(LiveTvSeriesEpisode e) =>
      DateTime.tryParse('${_progress[e.streamUrl]?['updatedAtUtc'] ?? ''}') ??
      DateTime.fromMillisecondsSinceEpoch(0);

  /// Where to carry on, from what this device has actually played: the episode
  /// you were part-way through, otherwise the one after the last you finished.
  LiveTvSeriesEpisode? get _resumeEpisode {
    final ordered = _ordered;
    final touched = ordered.where((e) => _progress.containsKey(e.streamUrl)).toList();
    if (touched.isEmpty) {
      return null;
    }
    touched.sort((a, b) => _touched(b).compareTo(_touched(a)));
    final last = touched.first;
    if (!_isWatched(last)) {
      return last;
    }
    final at = ordered.indexOf(last);
    // After a catch-up the furthest watched episode is what matters.
    var furthest = at;
    for (var i = 0; i < ordered.length; i++) {
      if (_isWatched(ordered[i]) && i > furthest) {
        furthest = i;
      }
    }
    return furthest + 1 < ordered.length ? ordered[furthest + 1] : last;
  }

  double get _displayProgress =>
      _localProgress > 0 ? _localProgress : widget.seriesProgress;

  double get _localProgress {
    final all = widget.details.episodes;
    if (all.isEmpty) {
      return 0;
    }
    return all.where(_isWatched).length / all.length;
  }

  Future<void> _mark(List<LiveTvSeriesEpisode> episodes, bool watched) async {
    for (final episode in episodes) {
      try {
        await _memory.setWatched(episode.streamUrl, watched);
      } catch (_) {}
    }
    await _loadProgress();
  }

  Future<void> _episodeMenu(LiveTvSeriesEpisode episode) async {
    final ordered = _ordered;
    final index = ordered.indexOf(episode);
    final watched = _isWatched(episode);
    final inSeason = ordered.where((e) => e.season == episode.season).toList();
    final seasonDone = inSeason.every(_isWatched);
    final pick = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(watched ? Icons.visibility_off_outlined : Icons.check_circle_outline),
              title: Text(watched ? 'Mark unwatched' : 'Mark watched'),
              onTap: () => Navigator.of(ctx).pop('one'),
            ),
            ListTile(
              leading: const Icon(Icons.playlist_add_check),
              title: Text('Mark everything up to S${episode.season}E${episode.episode} watched'),
              subtitle: const Text('Catch up to where you were'),
              onTap: () => Navigator.of(ctx).pop('upto'),
            ),
            ListTile(
              leading: const Icon(Icons.done_all),
              title: Text(seasonDone ? 'Mark season ${episode.season} unwatched' : 'Mark season ${episode.season} watched'),
              onTap: () => Navigator.of(ctx).pop('season'),
            ),
            ListTile(
              leading: const Icon(Icons.restart_alt),
              title: const Text('Mark the whole series unwatched'),
              onTap: () => Navigator.of(ctx).pop('reset'),
            ),
          ],
        ),
      ),
    );
    switch (pick) {
      case 'one':
        await _mark([episode], !watched);
      case 'upto':
        await _mark(ordered.sublist(0, index + 1), true);
      case 'season':
        await _mark(inSeason, !seasonDone);
      case 'reset':
        await _mark(ordered, false);
    }
  }

  List<int> get seasons =>
      widget.details.episodes.map((item) => item.season).toSet().toList()
        ..sort();

  LiveTvSeriesEpisode? get _nextUpEpisode {
    final label = widget.nextUpLabel?.trim() ?? '';
    final episodes = widget.details.episodes;
    for (final episode in episodes) {
      if (label.startsWith('S${episode.season}E${episode.episode} ') ||
          label.startsWith(
            'S${episode.season}E${episode.episode.toString().padLeft(2, '0')}',
          ) ||
          label == 'S${episode.season}E${episode.episode}') {
        return episode;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final background = Theme.of(context).scaffoldBackgroundColor;
    const muted = Color(0xB3FFFFFF);
    final visible = widget.details.episodes
        .where((item) => item.season == season)
        .toList();
    final nextUp = _nextUpEpisode;
    final resume = _resumeEpisode;
    final playTarget =
        resume ?? nextUp ?? (visible.isEmpty ? null : visible.first);
    final description = widget.details.description?.trim().isNotEmpty == true
        ? widget.details.description!
        : 'Series details are not provided by this source.';
    final metaLine = [
      '${seasons.length} season${seasons.length == 1 ? '' : 's'}',
      '${widget.details.episodes.length} episodes',
      if (widget.status?.trim().isNotEmpty == true) widget.status!.trim(),
      if (widget.hasNewEpisode) 'New episodes',
    ].join('   ');

    Widget art(String? url, double width, double height, IconData icon) =>
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: url == null || url.trim().isEmpty
              ? Container(
                  width: width,
                  height: height,
                  color: tokens.panelColor,
                  alignment: Alignment.center,
                  child: Icon(icon, size: 40, color: muted),
                )
              : NetImage(
                  url,
                  width: width,
                  height: height,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(
                    width: width,
                    height: height,
                    color: tokens.panelColor,
                    alignment: Alignment.center,
                    child: Icon(icon, size: 40, color: muted),
                  ),
                ),
        );

    Widget roundAction({
      required String tooltip,
      required IconData icon,
      required VoidCallback onPressed,
      bool active = false,
    }) => Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white.withAlpha(active ? 64 : 30),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: 50,
            height: 50,
            child: Icon(
              icon,
              color: active ? tokens.accentColor : Colors.white,
              size: 26,
            ),
          ),
        ),
      ),
    );

    Widget heading(String title) => Padding(
      padding: const EdgeInsets.only(top: 32, bottom: 12),
      child: Text(
        title,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
      ),
    );

    Widget details() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.details.title,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 40,
            fontWeight: FontWeight.w800,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              metaLine,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 15,
              ),
            ),
            if (widget.contentRating?.trim().isNotEmpty == true)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  border: Border.all(color: muted),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  widget.contentRating!.trim(),
                  style: const TextStyle(color: muted, fontSize: 13),
                ),
              ),
          ],
        ),
        if (widget.genres.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            widget.genres.join(', '),
            style: const TextStyle(color: muted, fontSize: 15),
          ),
        ],
        const SizedBox(height: 22),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (playTarget != null)
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 26,
                    vertical: 16,
                  ),
                  shape: const StadiumBorder(),
                  textStyle: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: () async {
                  await widget.onPlay(playTarget);
                  await _loadProgress();
                },
                icon: const Icon(Icons.play_arrow),
                label: Text('Play S${playTarget.season}E${playTarget.episode}'),
              ),
            roundAction(
              tooltip: followed ? 'Unfollow series' : 'Follow series',
              icon: followed
                  ? Icons.notifications_active
                  : Icons.notifications_none,
              active: followed,
              onPressed: () async {
                await widget.onToggleFollow();
                if (mounted) {
                  setState(() => followed = !followed);
                }
              },
            ),
            roundAction(
              tooltip: 'Add series to playlist',
              icon: Icons.playlist_add,
              onPressed: () => unawaited(widget.onAddToPlaylist()),
            ),
            roundAction(
              tooltip: spoilerSafe
                  ? 'Show episode pictures and synopses'
                  : 'Hide episode pictures and synopses (spoiler-safe)',
              icon: spoilerSafe ? Icons.visibility_off : Icons.visibility,
              active: spoilerSafe,
              onPressed: () => setState(() => spoilerSafe = !spoilerSafe),
            ),
          ],
        ),
        if (widget.nextUpLabel != null || widget.seriesProgress > 0 || _localProgress > 0) ...[
          const SizedBox(height: 18),
          if (resume != null || widget.nextUpLabel != null)
            Text(
              resume != null
                  ? '${_partial(resume) != null ? 'Continue' : 'Next up'}: S${resume.season}E${resume.episode} ${resume.title}'
                  : 'Next Up: ${widget.nextUpLabel}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white),
            ),
          if (_displayProgress > 0) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: 320,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: _displayProgress.clamp(0.0, 1.0),
                  minHeight: 5,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${(_displayProgress * 100).toStringAsFixed(0)}% watched',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ],
        const SizedBox(height: 18),
        Text(
          description,
          style: const TextStyle(
            color: Color(0xE6FFFFFF),
            height: 1.55,
            fontSize: 16,
          ),
        ),
      ],
    );

    Widget episodeRow(LiveTvSeriesEpisode episode) => InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => unawaited(widget.onEpisodeDetails(episode)),
      onLongPress: () => unawaited(_episodeMenu(episode)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                art(
                  spoilerSafe ? null : episode.posterUrl,
                  200,
                  112,
                  Icons.ondemand_video_outlined,
                ),
                Material(
                  color: Colors.black54,
                  shape: const CircleBorder(),
                  child: IconButton(
                    tooltip: 'Play',
                    color: Colors.white,
                    icon: const Icon(Icons.play_arrow),
                    onPressed: () async {
                      await widget.onPlay(episode);
                      await _loadProgress();
                    },
                  ),
                ),
                if (_isWatched(episode))
                  const Positioned(
                    top: 6,
                    right: 6,
                    child: Icon(Icons.check_circle, color: Color(0xFF39B54A), size: 22),
                  ),
                if (_partial(episode) != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LinearProgressIndicator(
                      value: _partial(episode),
                      minHeight: 4,
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${episode.episode}. ${episode.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _isWatched(episode) ? Colors.white60 : Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Watched options',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          _isWatched(episode) ? Icons.check_circle : Icons.more_vert,
                          color: _isWatched(episode) ? const Color(0xFF39B54A) : Colors.white70,
                        ),
                        onPressed: () => unawaited(_episodeMenu(episode)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    spoilerSafe
                        ? 'Spoiler-safe mode is on.'
                        : episode.description?.trim().isNotEmpty == true
                        ? episode.description!
                        : 'No episode synopsis available from source.',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: muted, height: 1.4),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return Scaffold(
      backgroundColor: background,
      body: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 820;
          final pad = narrow ? 18.0 : 48.0;
          final backdrop = widget.details.backdropUrl;
          return Stack(
            children: [
              if (backdrop != null && backdrop.trim().isNotEmpty)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: box.maxHeight * (narrow ? 0.5 : 0.85),
                  child: NetImage(
                    backdrop,
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                    errorBuilder: (_, __, ___) => const SizedBox(),
                  ),
                ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0, 0.3, 0.62],
                      colors: [
                        background.withAlpha(90),
                        background.withAlpha(170),
                        background,
                      ],
                    ),
                  ),
                ),
              ),
              if (!narrow)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          background.withAlpha(220),
                          background.withAlpha(0),
                        ],
                        stops: const [0, 0.7],
                      ),
                    ),
                  ),
                ),
              SafeArea(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(pad, 8, pad, 40),
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                        tooltip: 'Back',
                        color: Colors.white,
                        icon: const Icon(Icons.arrow_back),
                        onPressed: () => Navigator.maybePop(context),
                      ),
                    ),
                    SizedBox(height: narrow ? 120 : box.maxHeight * 0.22),
                    if (narrow)
                      details()
                    else
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          art(widget.details.posterUrl, 240, 360, Icons.tv),
                          const SizedBox(width: 36),
                          Expanded(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 900),
                              child: details(),
                            ),
                          ),
                        ],
                      ),
                    if (widget.castCredits.isNotEmpty) ...[
                      heading('Cast & Crew'),
                      SizedBox(
                        height: 214,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: widget.castCredits.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(width: 16),
                          itemBuilder: (_, index) {
                            final entry = widget.castCredits[index];
                            return SizedBox(
                              width: 120,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  art(entry.photoUrl, 120, 160, Icons.person),
                                  const SizedBox(height: 6),
                                  Text(
                                    entry.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (entry.role?.trim().isNotEmpty == true)
                                    Text(
                                      entry.role!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: muted,
                                        fontSize: 12,
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                    heading(seasons.length > 1 ? 'Seasons' : 'Episodes'),
                    if (seasons.length > 1)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final value in seasons)
                              ChoiceChip(
                                label: Text('Season $value'),
                                selected: season == value,
                                onSelected: (_) =>
                                    setState(() => season = value),
                              ),
                          ],
                        ),
                      ),
                    for (final episode in visible) episodeRow(episode),
                    if (widget.relatedItems.isNotEmpty) ...[
                      heading('More Like This'),
                      SizedBox(
                        height: 262,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: widget.relatedItems.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(width: 16),
                          itemBuilder: (_, index) {
                            final entry = widget.relatedItems[index];
                            return SizedBox(
                              width: 140,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  art(entry.posterUrl, 140, 210, Icons.tv),
                                  const SizedBox(height: 6),
                                  Text(
                                    entry.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (entry.year != null)
                                    Text(
                                      '${entry.year}',
                                      style: const TextStyle(
                                        color: muted,
                                        fontSize: 12,
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _PlaylistsScreen extends StatefulWidget {
  final List<LiveTvUserPlaylist> playlists;
  final Future<List<LiveTvUserPlaylist>> Function() reloadPlaylists;
  final Future<void> Function() onCreate;
  final Future<void> Function(LiveTvLibraryItem item) onPlay;
  final Future<void> Function(LiveTvUserPlaylist playlist) onDeletePlaylist;
  final Future<void> Function(LiveTvUserPlaylist playlist) onUpdatePlaylist;
  const _PlaylistsScreen({
    required this.playlists,
    required this.reloadPlaylists,
    required this.onCreate,
    required this.onPlay,
    required this.onDeletePlaylist,
    required this.onUpdatePlaylist,
  });

  @override
  State<_PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends State<_PlaylistsScreen> {
  late List<LiveTvUserPlaylist> playlists;

  @override
  void initState() {
    super.initState();
    playlists = [...widget.playlists];
  }

  Future<void> _create() async {
    await widget.onCreate();
    final latest = await widget.reloadPlaylists();
    if (mounted) {
      setState(() => playlists = latest);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Playlists'),
      actions: [
        IconButton(
          tooltip: 'Create playlist',
          onPressed: () => unawaited(_create()),
          icon: const Icon(Icons.add),
        ),
      ],
    ),
    body: playlists.isEmpty
        ? const Center(
            child: Text(
              'No playlists yet. Add movies, series, or episodes to create one.',
            ),
          )
        : ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            itemCount: playlists.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final playlist = playlists[index];
              return Card(
                child: ListTile(
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => _PlaylistDetailsScreen(
                        playlist: playlist,
                        onPlay: widget.onPlay,
                        onSave: (updated) async {
                          await widget.onUpdatePlaylist(updated);
                          if (mounted) {
                            setState(() {
                              playlists = [
                                updated,
                                ...playlists.where(
                                  (item) => item.id != updated.id,
                                ),
                              ];
                            });
                          }
                        },
                      ),
                    ),
                  ),
                  leading: const Icon(Icons.playlist_play),
                  title: Text(playlist.name),
                  subtitle: Text('${playlist.items.length} items'),
                  trailing: IconButton(
                    tooltip: 'Delete playlist',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      await widget.onDeletePlaylist(playlist);
                      final latest = await widget.reloadPlaylists();
                      if (mounted) {
                        setState(() => playlists = latest);
                      }
                    },
                  ),
                ),
              );
            },
          ),
  );
}

class _PlaylistDetailsScreen extends StatefulWidget {
  final LiveTvUserPlaylist playlist;
  final Future<void> Function(LiveTvLibraryItem item) onPlay;
  final Future<void> Function(LiveTvUserPlaylist updated) onSave;
  const _PlaylistDetailsScreen({
    required this.playlist,
    required this.onPlay,
    required this.onSave,
  });

  @override
  State<_PlaylistDetailsScreen> createState() => _PlaylistDetailsScreenState();
}

class _PlaylistDetailsScreenState extends State<_PlaylistDetailsScreen> {
  late LiveTvUserPlaylist playlist;
  final random = Random();

  @override
  void initState() {
    super.initState();
    playlist = widget.playlist;
  }

  Future<void> _removeItem(LiveTvLibraryItem item) async {
    final updated = LiveTvUserPlaylist(
      id: playlist.id,
      name: playlist.name,
      items: playlist.items.where((entry) => entry.key != item.key).toList(),
      updatedAtUtc: DateTime.now().toUtc(),
    );
    await widget.onSave(updated);
    if (mounted) {
      setState(() => playlist = updated);
    }
  }

  Future<void> _shufflePlay() async {
    if (playlist.items.isEmpty) {
      return;
    }
    final shuffled = [...playlist.items]..shuffle(random);
    await widget.onPlay(shuffled.first);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(playlist.name),
      actions: [
        IconButton(
          tooltip: 'Shuffle play',
          onPressed: () => unawaited(_shufflePlay()),
          icon: const Icon(Icons.shuffle),
        ),
      ],
    ),
    body: playlist.items.isEmpty
        ? const Center(child: Text('Playlist is empty.'))
        : ListView.separated(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            itemCount: playlist.items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final item = playlist.items[index];
              return Card(
                child: ListTile(
                  onTap: () => unawaited(widget.onPlay(item)),
                  leading: item.posterUrl == null || item.posterUrl!.isEmpty
                      ? const CircleAvatar(child: Icon(Icons.movie))
                      : CircleAvatar(
                          backgroundImage: NetworkImage(
                            WebProxy.instance.image(item.posterUrl!),
                          ),
                        ),
                  title: Text(item.title),
                  subtitle: Text(
                    '${item.mediaType.toUpperCase()} · ${item.sourceName}${item.subtitle == null ? '' : '\n${item.subtitle}'}',
                  ),
                  isThreeLine: item.subtitle != null,
                  trailing: IconButton(
                    tooltip: 'Remove from playlist',
                    onPressed: () => unawaited(_removeItem(item)),
                    icon: const Icon(Icons.remove_circle_outline),
                  ),
                ),
              );
            },
          ),
  );
}
