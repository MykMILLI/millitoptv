import 'dart:async';
import '../services/android_tv_platform.dart';
import '../widgets/tv_home_destination_grid.dart';
import 'dart:math' as math;
import '../services/continue_watching.dart';
import '../services/video_playback_memory.dart';
import '../services/app_log.dart';
import '../services/profile_sync.dart';
import '../services/series_episode_cache.dart';
import '../services/home_preferences.dart';
import '../services/jellyfin_client.dart';
import 'package:flutter/material.dart';
import '../services/device_connection.dart';
import '../services/live_tv_epg.dart';
import '../services/live_tv_now_playing.dart';
import 'home/home_continue_card.dart';
import '../services/preview_playback.dart';
import '../services/live_tv_control.dart';
import '../services/live_tv_playlist.dart';
import '../services/live_tv_source.dart';
import '../services/web_app_catalog.dart';
import '../services/web_app_definition.dart';
import '../services/music_service.dart';
import '../services/podcast_service.dart';
import '../services/podcast_playback.dart';
import '../widgets/animated_media_app_icon.dart';
import '../widgets/millitop_focusable.dart';
import 'live_tv_screen.dart';
import 'live_tv_media_screen.dart';
import 'music_screen.dart';
import 'podcasts_screen.dart';
import 'youtube_screen.dart';
import '../services/service_features.dart';
import 'app_settings_screen.dart';
import 'web_app_screen.dart';

class _HoverCardLift extends StatefulWidget {
  final Widget child;
  const _HoverCardLift({required this.child});

  @override
  State<_HoverCardLift> createState() => _HoverCardLiftState();
}

class _HoverCardLiftState extends State<_HoverCardLift> {
  bool hovering = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => hovering = true),
      onExit: (_) => setState(() => hovering = false),
      child: AnimatedSlide(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        offset: hovering ? const Offset(0, -0.02) : Offset.zero,
        child: AnimatedScale(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          scale: hovering ? 1.01 : 1,
          child: widget.child,
        ),
      ),
    );
  }
}

class HomeAppTiles extends StatefulWidget {
  final int profileId;
  final WebAppCatalog? catalog;
  final PodcastPlayback? podcastPlayback;
  const HomeAppTiles({
    super.key,
    required this.profileId,
    this.catalog,
    this.podcastPlayback,
    this.afterContinue,
  });

  /// Shown right after Continue watching (Home uses it for "Picked for you").
  final Widget? afterContinue;
  @override
  State<HomeAppTiles> createState() => _HomeAppTilesState();
}

class _HomeAppTilesState extends State<HomeAppTiles>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late WebAppCatalog catalog;
  final playlistService = const LiveTvPlaylistService();
  final liveTvControl = LiveTvControlService();
  final musicService = MusicService();
  late PodcastPlayback podcastPlayback;
  PodcastLibrary? lastPodcastLibrary;
  List<PodcastResumeEntry> recentPodcasts = [];
  String podcastError = '';
  int podcastGeneration = 0;
  List<WebAppDefinition> apps = builtinWebApps;
  List<LiveTvRecentChannel> recentLiveTv = [];
  List<LiveTvRecentMedia> recentMedia = [];
  List<ContinueItem> continueMedia = [];
  MusicTrack? recentMusicTrack;
  String recentMusicQueueContext = '';
  Duration recentMusicPosition = Duration.zero;
  bool recentMusicAvailable = false;
  LiveTvProgram? recentNowProgram;
  LiveTvProgram? recentNextProgram;
  late final AnimationController livePulseController;
  late final Animation<double> livePulse;
  late final AnimationController tileFxController;
  late final Animation<double> tileFx;
  String error = '';
  List<String> savedOrder = [];
  Set<String> hiddenApps = {};
  bool arranging = false, savingOrder = false;
  String? hoveredTileId;
  bool _tvShowExtras = false;
  final Map<String, TvHomeDestination> _tvDestinations = {};
  @override
  void initState() {
    super.initState();
    livePulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
      value: 1,
    );
    livePulse = Tween<double>(begin: 0.35, end: 1).animate(livePulseController);
    tileFxController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    tileFx = CurvedAnimation(parent: tileFxController, curve: Curves.easeInOut);
    catalog = widget.catalog ?? WebAppCatalog.instance;
    catalog.addListener(_changed);
    ServiceFeatures.instance.addListener(_featuresChanged);
    unawaited(ServiceFeatures.instance.load());
    podcastPlayback = widget.podcastPlayback ?? PodcastPlayback.instance;
    podcastPlayback.addListener(_podcastChanged);
    unawaited(_refreshPodcasts());
    unawaited(_load());
    WidgetsBinding.instance.addObserver(this);
    // What another device finished leaves Continue watching on its own.
    _continueTimer = Timer.periodic(
      const Duration(seconds: 45),
      (_) => unawaited(_refreshContinue()),
    );
  }

  Timer? _continueTimer;
  bool _refreshingContinue = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refreshContinue());
  }

  /// Pulls this profile's latest progress from the server and redraws the
  /// Continue watching row. Cheap enough to run every few seconds.
  Future<void> _refreshContinue() async {
    if (!mounted || _refreshingContinue) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;
    _refreshingContinue = true;
    try {
      final connection = DeviceConnection.instance;
      if (connection.connectionKey.isNotEmpty && connection.isConnected) {
        try {
          final remote = await liveTvControl
              .pullConfig(
                expectedConnection: connection.connectionKey,
                profileId: widget.profileId,
              )
              .timeout(const Duration(seconds: 8));
          final state = remote['profileState'];
          if (state is Map) {
            await HomePreferences().applyLiveTvProfileSyncState(
              widget.profileId,
              Map<String, dynamic>.from(state),
            );
          }
        } catch (_) {}
      }
      await ContinueWatching.syncJellyfin(widget.profileId);
      final items = await ContinueWatching.load(widget.profileId, limit: 8);
      final recents = await HomePreferences().liveTvRecentMedia(
        widget.profileId,
      );
      if (mounted) {
        setState(() {
          continueMedia = items;
          recentMedia = recents.take(8).toList();
        });
      }
    } catch (_) {
    } finally {
      _refreshingContinue = false;
    }
  }

  void _changed() {
    unawaited(_load());
  }

  void _featuresChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant HomeAppTiles oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.podcastPlayback != widget.podcastPlayback) {
      podcastPlayback.removeListener(_podcastChanged);
      podcastPlayback = widget.podcastPlayback ?? PodcastPlayback.instance;
      podcastPlayback.addListener(_podcastChanged);
      lastPodcastLibrary = null;
    }
    if (oldWidget.profileId != widget.profileId) {
      _tvShowExtras = false;
      _tvDestinations.clear();
      recentPodcasts = [];
      podcastError = '';
      lastPodcastLibrary = null;
      unawaited(_refreshPodcasts());
      unawaited(_load());
    }
  }

  void _podcastChanged() {
    if (!mounted ||
        podcastPlayback.profileId != widget.profileId ||
        identical(lastPodcastLibrary, podcastPlayback.library)) {
      return;
    }
    lastPodcastLibrary = podcastPlayback.library;
    podcastGeneration++;
    _applyPodcastLibrary(podcastPlayback.library);
  }

  void _applyPodcastLibrary(PodcastLibrary library) {
    try {
      final entries = library.resumableEpisodes;
      setState(() {
        recentPodcasts = entries.take(3).toList();
        podcastError = '';
      });
    } catch (e) {
      debugPrint('Podcast continue listening could not load: $e');
      setState(
        () => podcastError = 'Podcast continue listening could not load. $e',
      );
    }
  }

  Future<void> _refreshPodcasts() async {
    final profile = widget.profileId;
    final request = ++podcastGeneration;
    try {
      final library = await PodcastStore().load(profile);
      if (!mounted ||
          request != podcastGeneration ||
          widget.profileId != profile) {
        return;
      }
      _applyPodcastLibrary(library);
    } catch (e) {
      debugPrint('Podcast continue listening could not load: $e');
      if (mounted &&
          request == podcastGeneration &&
          widget.profileId == profile) {
        setState(
          () => podcastError = 'Podcast continue listening could not load. $e',
        );
      }
    }
  }

  Future<void> _openPodcasts([PodcastEpisode? episode]) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PodcastsScreen(
          profileId: widget.profileId,
          initialEpisode: episode,
          playback: podcastPlayback,
        ),
      ),
    );
    if (mounted) await _refreshPodcasts();
  }

  void _syncTileFxActivity() {
    final needsAnimation = hoveredTileId != null || recentMusicAvailable;
    if (needsAnimation) {
      if (!tileFxController.isAnimating) {
        tileFxController.repeat();
      }
      return;
    }
    tileFxController.stop();
    tileFxController.value = 0;
  }

  Future<void> _load() async {
    try {
      final connection = DeviceConnection.instance.connectionKey;
      if (connection.isNotEmpty && DeviceConnection.instance.isConnected) {
        try {
          final remote = await liveTvControl.pullConfig(
            expectedConnection: connection,
            profileId: widget.profileId,
          );
          final sourcesRaw = remote['sources'];
          if (sourcesRaw is List) {
            final remoteSources = <LiveTvSource>[];
            for (final entry in sourcesRaw) {
              if (entry is! Map) {
                continue;
              }
              try {
                remoteSources.add(
                  LiveTvSource.fromJson(Map<String, dynamic>.from(entry)),
                );
              } catch (_) {}
            }
            if (remoteSources.isNotEmpty) {
              await HomePreferences().saveLiveTvSources(
                widget.profileId,
                remoteSources,
              );
            }
          }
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
          // What this device holds that the server doesn't (history watched
          // here, or while it was offline) goes up now, not only after the
          // next thing is played. The server keeps the newest per title.
          ProfileSync.schedulePush(widget.profileId, delay: Duration.zero);
        } catch (error, stack) {
          AppLog.warn(
            LogCategory.sync,
            'Could not download this profile from the server; showing this '
            'device\'s copy',
            error: error,
            stackTrace: stack,
            details: {'profileId': widget.profileId},
          );
        }
      }
      final values = await catalog.load(widget.profileId);
      await _refreshPodcasts();
      final order = await HomePreferences().order(widget.profileId);
      final hidden = await HomePreferences().hiddenApps(widget.profileId);
      final recents = await HomePreferences().liveTvRecentChannels(
        widget.profileId,
      );
      final mediaRecents = await HomePreferences().liveTvRecentMedia(
        widget.profileId,
      );
      await ContinueWatching.syncJellyfin(widget.profileId);
      final continueItems = await ContinueWatching.load(
        widget.profileId,
        limit: 8,
      );
      final musicSession = await musicService.loadPlaybackSession(
        widget.profileId,
      );
      MusicTrack? sessionTrack;
      var sessionContext = '';
      var sessionPosition = Duration.zero;
      var hasMusicSession = false;
      if (musicSession != null) {
        final queueRaw = musicSession['queue'];
        final index =
            int.tryParse(musicSession['index']?.toString() ?? '') ?? 0;
        if (queueRaw is List &&
            queueRaw.isNotEmpty &&
            index >= 0 &&
            index < queueRaw.length) {
          final current = queueRaw[index];
          if (current is Map) {
            try {
              sessionTrack = MusicTrack.fromJson(
                Map<String, dynamic>.from(current),
              );
              hasMusicSession = true;
            } catch (_) {}
          }
        }
        sessionContext =
            musicSession['queueContextLabel']?.toString().trim() ?? '';
        sessionPosition = Duration(
          milliseconds:
              int.tryParse(musicSession['positionMs']?.toString() ?? '') ?? 0,
        );
      }
      if (mounted) {
        setState(() {
          apps = values;
          savedOrder = order;
          hiddenApps = hidden;
          recentLiveTv = recents.take(8).toList();
          recentMedia = mediaRecents.take(8).toList();
          continueMedia = continueItems;
          recentMusicTrack = sessionTrack;
          recentMusicQueueContext = sessionContext;
          recentMusicPosition = sessionPosition;
          recentMusicAvailable = hasMusicSession;
          error = '';
        });
        _syncTileFxActivity();
        if (recents.isNotEmpty) {
          if (!livePulseController.isAnimating) {
            livePulseController.repeat(reverse: true);
          }
        } else {
          livePulseController.stop();
          livePulseController.value = 1;
        }
      }
      unawaited(
        _loadRecentProgramPreview(recents.isEmpty ? null : recents.first),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => error =
              'Web-app settings could not be loaded. Open Settings to review them.',
        );
      }
    }
  }

  Future<void> _syncProfileConfig() async {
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
    } catch (_) {}
  }

  @override
  void dispose() {
    _continueTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    podcastGeneration++;
    podcastPlayback.removeListener(_podcastChanged);
    livePulseController.dispose();
    tileFxController.dispose();
    catalog.removeListener(_changed);
    ServiceFeatures.instance.removeListener(_featuresChanged);
    super.dispose();
  }

  String _clockText(DateTime value) {
    final local = value.toLocal();
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    final suffix = local.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $suffix';
  }

  Future<void> _loadRecentProgramPreview(LiveTvRecentChannel? recent) async {
    if (recent == null) {
      if (mounted) {
        setState(() {
          recentNowProgram = null;
          recentNextProgram = null;
        });
      }
      return;
    }
    try {
      final allSources = await HomePreferences().liveTvSources(
        widget.profileId,
      );
      LiveTvSource? source;
      for (final item in allSources) {
        if (item.id == recent.sourceId) {
          source = item;
          break;
        }
      }
      if (source == null) {
        if (mounted) {
          setState(() {
            recentNowProgram = null;
            recentNextProgram = null;
          });
        }
        return;
      }
      // Works for Xtream sources without a saved EPG address too: the shared
      // helper tries the provider's quick per-channel guide, then XMLTV.
      final nowPlaying = LiveTvNowPlayingService.instance;
      final channel = await nowPlaying.channelForKey(source, recent.channelId);
      final programs = channel == null
          ? const <LiveTvProgram>[]
          : await nowPlaying.programsFor(source, channel);
      final onNow = LiveTvNowPlayingService.nowAndNext(
        programs,
        DateTime.now().toUtc(),
      );
      if (!mounted) {
        return;
      }
      setState(() {
        recentNowProgram = onNow.now;
        recentNextProgram = onNow.next;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          recentNowProgram = null;
          recentNextProgram = null;
        });
      }
    }
  }

  Future<void> _openRecentLiveTv() async {
    if (recentLiveTv.isEmpty) {
      return;
    }
    final recent = recentLiveTv.first;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => LiveTvScreen(
          profileId: widget.profileId,
          initialSourceId: recent.sourceId,
          initialChannelId: recent.channelId,
          quickStart: recent,
          // The channel is already playing; if it has since left the list,
          // keep it playing rather than showing an error.
          initialChannelOptional: recent.streamUrl != null,
        ),
      ),
    );
  }

  Future<void> _removeRecentLiveTv(LiveTvRecentChannel recent) async {
    try {
      await HomePreferences().removeLiveTvRecentChannel(
        widget.profileId,
        sourceId: recent.sourceId,
        channelId: recent.channelId,
      );
      await _load();
    } catch (_) {}
  }

  Future<void> _openRecentMusic() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            MusicScreen(profileId: widget.profileId, resumeSession: true),
      ),
    );
    await _load();
  }

  /// One tap: play the movie or episode at the saved position. The library
  /// screen (catalog load, detail page, Resume) is only the fallback for
  /// entries that cannot start directly, such as a series opened for the
  /// first time since this was added.
  Future<void> _openRecentMedia(ContinueItem entry) async {
    final item = entry.recent;
    ContinuePlayback? plan;
    try {
      plan = await ContinuePlanner.plan(
        entry,
        (sourceId, mediaId) =>
            SeriesEpisodeCache.load(widget.profileId, sourceId, mediaId),
      );
    } catch (_) {
      plan = null;
    }
    if (!mounted) {
      return;
    }
    final direct = plan;
    if (direct != null) {
      // Point the history at the episode being started (and carry the queue
      // after it), so finishing it moves on instead of offering it again, and
      // every other device follows along.
      final from = item.streamUrl;
      if (entry.isSeries && from != null && direct.queue.isNotEmpty) {
        try {
          final moved = await HomePreferences().advanceLiveTvRecentMediaEpisode(
            widget.profileId,
            episodeUrls: {from, direct.streamUrl},
            streamUrl: direct.streamUrl,
            subtitle: direct.subtitle,
            upNext: direct.queue,
          );
          if (moved) {
            ProfileSync.schedulePush(
              widget.profileId,
              delay: const Duration(milliseconds: 300),
            );
          }
        } catch (_) {}
      }
      if (!mounted) {
        return;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => ContinuePlayerScreen(
            profileId: widget.profileId,
            title: direct.title,
            subtitle: direct.subtitle,
            streamUrl: direct.streamUrl,
            posterUrl: direct.posterUrl,
            episodes: direct.episodes,
            episodeIndex: direct.episodeIndex,
          ),
        ),
      );
      if (mounted) {
        await _load();
      }
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => LiveTvMediaScreen(
          profileId: widget.profileId,
          initialSourceId: item.sourceId,
          initialMediaType: item.mediaType,
          initialMediaId: item.mediaId,
          autoResume: true,
        ),
      ),
    );
    // Back on Home: show what was just watched right away.
    if (mounted) unawaited(_refreshContinue());
  }

  /// Opens the show's own page (all seasons), not the episode to resume.
  Future<void> _openSeriesPage(ContinueItem entry) async {
    final item = entry.recent;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => LiveTvMediaScreen(
          profileId: widget.profileId,
          initialSourceId: item.sourceId,
          initialMediaType: 'series',
          initialMediaId: item.mediaId,
          autoResume: true,
        ),
      ),
    );
    if (mounted) await _load();
  }

  /// Marks the movie or episode as played everywhere: here, on the server
  /// (Jellyfin) and on the other devices.
  Future<void> _markPlayed(ContinueItem entry) async {
    final url = entry.recent.streamUrl;
    try {
      if (url != null && url.isNotEmpty) {
        await VideoPlaybackMemory().setWatched(url, true);
        final itemId = jellyfinItemIdFromUrl(url);
        if (itemId != null && isJellyfinSourceId(entry.recent.sourceId)) {
          final account = await JellyfinAccountStore.instance().load(
            widget.profileId,
          );
          if (account != null) {
            try {
              await JellyfinApi.forAccount(
                account,
              ).setPlayed(account.userId, itemId, true);
            } catch (_) {}
          }
        }
      }
      ProfileSync.schedulePush(
        widget.profileId,
        delay: const Duration(milliseconds: 300),
      );
      await _refreshContinue();
    } catch (_) {}
  }

  Future<void> _removeRecentMedia(LiveTvRecentMedia item) async {
    try {
      await HomePreferences().removeLiveTvRecentMedia(
        widget.profileId,
        sourceId: item.sourceId,
        mediaType: item.mediaType,
        mediaId: item.mediaId,
      );
      await _load();
    } catch (_) {}
  }

  Future<void> _open(WebAppDefinition app) async {
    try {
      var current = app;
      if (app.managed) {
        await catalog.sync();
        if (!catalog.lastSyncOk) {
          throw StateError(
            'Cannot confirm this managed app is available. Check the device connection and retry.',
          );
        }
        final matches = (await catalog.load(
          widget.profileId,
        )).where((a) => a.id == app.id).toList();
        if (matches.isEmpty) {
          throw StateError('This app is no longer assigned or enabled.');
        }
        current = matches.first;
      }
      if (mounted) {
        // Opens inside the app (docked app-owned Firefox) with a MILLITOP
        // top bar for Back, the sleep timer and pop-out.
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => WebAppScreen(
              title: current.title,
              url: current.url,
              appId: current.id,
              profileId: widget.profileId,
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Bad state: ', ''))),
        );
      }
    }
  }

  Widget _tile(
    String tileId,
    String title,
    String icon,
    VoidCallback launch, {
    WebAppDefinition? app,
    IconData? iconData,
  }) {
    if (AndroidTvPlatform.instance.isTv && !_tvShowExtras) {
      _tvDestinations[tileId] = TvHomeDestination(
        id: tileId,
        title: title,
        icon:
            iconData ??
            (tileId == 'native:iptvnator'
                ? Icons.live_tv_rounded
                : Icons.apps_rounded),
        onPressed: launch,
      );
      return const SizedBox.shrink();
    }
    if (_touchTiles(context)) {
      return _compactTile(tileId, title, icon, launch, app: app, iconData: iconData);
    }
    final isHovered = hoveredTileId == tileId;
    final tilt = isHovered ? -0.008 : 0.0;
    return MouseRegion(
      onEnter: (_) => setState(() {
        hoveredTileId = tileId;
        _syncTileFxActivity();
      }),
      onExit: (_) => setState(() {
        if (hoveredTileId == tileId) {
          hoveredTileId = null;
        }
        _syncTileFxActivity();
      }),
      child: AnimatedSlide(
        duration: const Duration(milliseconds: 190),
        curve: Curves.easeOutCubic,
        offset: isHovered ? const Offset(0, -0.03) : Offset.zero,
        child: AnimatedScale(
          duration: const Duration(milliseconds: 190),
          curve: Curves.easeOutCubic,
          scale: isHovered ? 1.012 : 1.0,
          child: Transform.rotate(
            angle: tilt,
            child: SizedBox(
              width: MediaQuery.sizeOf(context).width < 700
                  ? ((MediaQuery.sizeOf(context).width - 48) / 2).clamp(
                      150.0,
                      230.0,
                    )
                  : 270.0,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: isHovered
                      ? const [
                          BoxShadow(
                            color: Color(0x3348D1CC),
                            blurRadius: 14,
                            spreadRadius: 1,
                            offset: Offset(0, 6),
                          ),
                        ]
                      : null,
                ),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            SizedBox(
                              width: 62,
                              height: 62,
                              child: Center(
                                child: _buildTileIcon(
                                  tileId: tileId,
                                  title: title,
                                  icon: icon,
                                  iconData: iconData,
                                  isHovered: isHovered,
                                ),
                              ),
                            ),
                            const Spacer(),
                            if (app != null)
                              IconButton(
                                onPressed: () => editWebApp(
                                  context,
                                  widget.profileId,
                                  app,
                                  catalog: catalog,
                                ),
                                icon: Icon(
                                  app.managed
                                      ? Icons.info_outline
                                      : Icons.settings,
                                ),
                                tooltip: app.managed
                                    ? 'Managed app details'
                                    : 'App settings',
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 23),
                        ),
                        if (app?.managed == true)
                          const Text(
                            'Managed',
                            style: TextStyle(color: Colors.white60),
                          ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: launch,
                          child: const Text('Open'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Phones, tablets and foldables: a tidy launcher grid (icon + name, tap to
  /// open, long-press for app settings) instead of big cards with buttons.
  static bool _touchTiles(BuildContext context) =>
      !AndroidTvPlatform.instance.isTv &&
      MediaQuery.sizeOf(context).width < 1000;

  Widget _compactTile(
    String tileId,
    String title,
    String icon,
    VoidCallback launch, {
    WebAppDefinition? app,
    IconData? iconData,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth;
        final columns = available < 360
            ? 3
            : available < 560
            ? 4
            : available < 760
            ? 5
            : 6;
        final width = ((available - 10 * (columns - 1)) / columns)
            .floorToDouble();
        return SizedBox(
          key: ValueKey('home-app-tile-$tileId'),
          width: width,
          child: MillitopFocusable(
            borderRadius: 14,
            focusScale: 1.03,
            semanticLabel: title,
            onPressed: launch,
            onSecondaryAction: app == null
                ? null
                : () => editWebApp(context, widget.profileId, app, catalog: catalog),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(
                      color: Colors.white.withAlpha(14),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white.withAlpha(18)),
                    ),
                    child: Center(
                      child: SizedBox(
                        width: 38,
                        height: 38,
                        child: FittedBox(
                          child: _buildTileIcon(
                            tileId: tileId,
                            title: title,
                            icon: icon,
                            iconData: iconData,
                            isHovered: false,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    title,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, height: 1.2),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildTileIcon({
    required String tileId,
    required String title,
    required String icon,
    required bool isHovered,
    IconData? iconData,
  }) {
    if (tileId == 'native:youtube' || tileId == 'native:podcasts') {
      return AnimatedMediaAppIcon(
        kind: tileId == 'native:youtube'
            ? MediaAppIconKind.youtube
            : MediaAppIconKind.podcasts,
      );
    }
    if (tileId == 'native:iptvnator') {
      return AnimatedBuilder(
        animation: tileFxController,
        builder: (context, _) {
          final flicker = (tileFx.value * 2 * 3.14159);
          final snowA = 0.2 + ((math.sin(flicker) + 1) * 0.25);
          final snowB = 0.18 + ((math.sin(flicker + 1.2) + 1) * 0.25);
          return SizedBox(
            width: 62,
            height: 62,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Icon(
                  Icons.live_tv_rounded,
                  size: 54,
                  color: Color(0xFF7FE9E0),
                ),
                Positioned(
                  top: 17,
                  left: 12,
                  right: 12,
                  bottom: 15,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 120),
                    opacity: isHovered ? 1 : 0,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Colors.white.withValues(alpha: snowA),
                              Colors.white.withValues(alpha: 0.06),
                              Colors.white.withValues(alpha: snowB),
                            ],
                          ),
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
    }
    if (tileId == 'native:vlc') {
      return AnimatedRotation(
        duration: const Duration(milliseconds: 220),
        turns: isHovered ? 0.015 : -0.015,
        child: const Icon(
          Icons.traffic_rounded,
          size: 52,
          color: Color(0xFFFFA94A),
        ),
      );
    }
    if (tileId == 'native:music') {
      return AnimatedBuilder(
        animation: tileFxController,
        builder: (context, _) {
          final wobble = 1 + (math.sin(tileFx.value * 2 * 3.14159) * 0.03);
          final scale = isHovered ? 1.08 * wobble : 1.0 * wobble;
          return Transform.scale(
            scale: scale,
            child: Icon(
              Icons.library_music_rounded,
              size: 52,
              color: isHovered
                  ? const Color(0xFF9D9CFF)
                  : const Color(0xFF8D7BFF),
            ),
          );
        },
      );
    }
    if (tileId == 'native:vod') {
      return AnimatedBuilder(
        animation: tileFxController,
        builder: (context, _) {
          final pulse = 1 + (math.sin(tileFx.value * 2 * 3.14159) * 0.025);
          return Transform.scale(
            scale: isHovered ? 1.05 * pulse : pulse,
            child: Icon(
              Icons.movie_filter_rounded,
              size: 48,
              color: isHovered
                  ? const Color(0xFFFF7689)
                  : const Color(0xFFFF5D73),
            ),
          );
        },
      );
    }
    final titleLower = title.toLowerCase();
    if (titleLower.contains('emby') || titleLower.contains('jellyfin')) {
      return AnimatedSlide(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutBack,
        offset: isHovered ? const Offset(0.05, -0.04) : Offset.zero,
        child: Image.asset(
          'assets/native/$icon.png',
          width: 52,
          height: 52,
          errorBuilder: (_, __, ___) => const Icon(Icons.language, size: 48),
        ),
      );
    }
    if (iconData != null) {
      return Icon(iconData, size: 46, color: const Color(0xFF8D7BFF));
    }
    return Image.asset(
      'assets/native/$icon.png',
      width: 52,
      height: 52,
      errorBuilder: (_, __, ___) => const Icon(Icons.language, size: 48),
    );
  }

  Future<void> _move(String id, int target, List<String> visible) async {
    if (savingOrder) {
      return;
    }
    final order = List<String>.of(visible);
    final previous = order.indexOf(id);
    if (previous < 0 ||
        target < 0 ||
        target >= order.length ||
        previous == target) {
      return;
    }
    order.removeAt(previous);
    order.insert(target, id);
    setState(() => savingOrder = true);
    try {
      await HomePreferences().saveOrder(widget.profileId, order);
      await _syncProfileConfig();
      if (mounted) {
        setState(() {
          savedOrder = order;
          error = '';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              error = 'Could not save app order. Your previous order was kept.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => savingOrder = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _tvDestinations.clear();
    final screenWidth = MediaQuery.sizeOf(context).width;
    final compact = screenWidth < 700;
    final tiles = <String, Widget>{
      'native:iptvnator': _tile(
        'native:iptvnator',
        'Live TV',
        'iptvnator',
        () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => LiveTvScreen(profileId: widget.profileId),
          ),
        ),
      ),
      'native:vod': _tile(
        'native:vod',
        'Movies & Series',
        'movie',
        () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => LiveTvMediaScreen(profileId: widget.profileId),
          ),
        ),
        iconData: Icons.movie_filter_rounded,
      ),
      'native:music': _tile(
        'native:music',
        'Music',
        'music',
        () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => MusicScreen(profileId: widget.profileId),
          ),
        ),
        iconData: Icons.graphic_eq_rounded,
      ),
      'native:youtube': _tile(
        'native:youtube',
        'YouTube',
        'youtube',
        () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => YouTubeScreen(profileId: widget.profileId),
          ),
        ),
        iconData: Icons.smart_display_rounded,
      ),
      'native:podcasts': _tile(
        'native:podcasts',
        'Podcasts',
        'podcasts',
        () => unawaited(_openPodcasts()),
        iconData: Icons.podcasts_rounded,
      ),
      for (final app in apps)
        'web:${app.id}': _tile(
          'web:${app.id}',
          app.title,
          app.icon,
          () => _open(app),
          app: app,
        ),
    };
    tiles.removeWhere(
      (id, _) =>
          hiddenApps.contains(id) || !ServiceFeatures.instance.tileAllowed(id),
    );
    final order = mergeAppOrder(tiles.keys.toList(), savedOrder);
    if (AndroidTvPlatform.instance.isTv && !_tvShowExtras) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TvHomeDestinationGrid(
            key: ValueKey('tv-home-grid-${widget.profileId}'),
            storageId: 'tv-home-grid-${widget.profileId}',
            destinations: [for (final id in order) _tvDestinations[id]!],
          ),
          OutlinedButton.icon(
            onPressed: () => setState(() => _tvShowExtras = true),
            icon: const Icon(Icons.more_horiz),
            label: const Text('Recent activity & app management'),
          ),
          if (error.isNotEmpty)
            Text(error, style: const TextStyle(color: Colors.orangeAccent)),
          if (podcastError.isNotEmpty)
            Text(
              podcastError,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      );
    }
    final cardImageHeight = compact ? 92.0 : 112.0;
    final cardWidth = compact ? 168.0 : 204.0;
    final continueCards = <Widget>[
      if (recentLiveTv.isNotEmpty)
        HomeContinueCard(
          key: const ValueKey('home-continue-live'),
          width: cardWidth,
          imageHeight: cardImageHeight,
          badge: 'LIVE',
          badgeColor: const Color(0xFFDC2626),
          icon: Icons.live_tv_rounded,
          title: recentLiveTv.first.channelName,
          previewKey:
              'live:${recentLiveTv.first.sourceId}|${recentLiveTv.first.channelId}',
          preview: () => PreviewPlayback.forChannel(
            widget.profileId,
            recentLiveTv.first.sourceId,
            recentLiveTv.first.channelId,
          ),
          onRemove: () => unawaited(_removeRecentLiveTv(recentLiveTv.first)),
          subtitle: recentNowProgram != null
              ? 'On now: ${recentNowProgram!.title}'
              : recentNextProgram != null
              ? 'Next at ${_clockText(recentNextProgram!.start)}: ${recentNextProgram!.title}'
              : recentLiveTv.first.sourceName,
          onPressed: () => unawaited(_openRecentLiveTv()),
        ),
      for (final item in continueMedia.take(6))
        HomeContinueCard(
          key: ValueKey('home-continue-media-${item.key}'),
          width: cardWidth,
          imageHeight: cardImageHeight,
          badge: item.isSeries ? 'Show' : 'Movie',
          badgeColor: item.isSeries
              ? const Color(0xFF7C3AED)
              : const Color(0xFF2563EB),
          icon: Icons.movie_outlined,
          imageUrl: item.recent.posterUrl,
          title: item.recent.title,
          progress: item.progress,
          percentLabel: item.percent == null ? null : '${item.percent}%',
          completed: item.completed,
          onRemove: () => unawaited(_removeRecentMedia(item.recent)),
          onMarkPlayed: () => unawaited(_markPlayed(item)),
          onGoToSeries: item.isSeries
              ? () => unawaited(_openSeriesPage(item))
              : null,
          subtitle: item.detail.isNotEmpty
              ? item.detail
              : 'Pick up where you left off',
          onPressed: () => unawaited(_openRecentMedia(item)),
        ),
      if (ServiceFeatures.instance.musicOn &&
          recentMusicAvailable &&
          recentMusicTrack != null)
        HomeContinueCard(
          key: const ValueKey('home-continue-music'),
          width: cardWidth,
          imageHeight: cardImageHeight,
          badge: 'Music',
          badgeColor: const Color(0xFFDB2777),
          icon: Icons.graphic_eq_rounded,
          title: recentMusicTrack!.title,
          subtitle: recentMusicTrack!.artist,
          progress: recentMusicTrack!.durationSeconds > 0
              ? recentMusicPosition.inSeconds / recentMusicTrack!.durationSeconds
              : null,
          onPressed: () => unawaited(_openRecentMusic()),
        ),
      for (final entry
          in ServiceFeatures.instance.podcastsOn
              ? recentPodcasts.take(2)
              : const <PodcastResumeEntry>[])
        HomeContinueCard(
          key: ValueKey('home-continue-podcast-${entry.episode.key}'),
          width: cardWidth,
          imageHeight: cardImageHeight,
          badge: 'Podcast',
          badgeColor: const Color(0xFF4B5563),
          icon: Icons.podcasts_rounded,
          imageUrl: entry.episode.artwork.isNotEmpty
              ? entry.episode.artwork
              : entry.episode.show.artwork,
          title: entry.episode.title,
          subtitle: entry.episode.show.title,
          progress: entry.duration > Duration.zero
              ? entry.position.inMilliseconds / entry.duration.inMilliseconds
              : null,
          onPressed: () => unawaited(_openPodcasts(entry.episode)),
        ),
    ];
    Widget arrange(String id, int index) => DragTarget<String>(
      onWillAcceptWithDetails: (details) => !savingOrder && details.data != id,
      onAcceptWithDetails: (details) =>
          unawaited(_move(details.data, index, order)),
      builder: (context, candidates, rejected) => Container(
        decoration: BoxDecoration(
          border: Border.all(
            color: candidates.isNotEmpty
                ? const Color(0xFF63DFCB)
                : Colors.transparent,
            width: 2,
          ),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Draggable<String>(
              data: id,
              feedback: Material(
                color: Colors.transparent,
                child: Opacity(opacity: .8, child: tiles[id]!),
              ),
              childWhenDragging: Opacity(opacity: .3, child: tiles[id]!),
              child: AbsorbPointer(child: tiles[id]!),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Move left',
                  onPressed: savingOrder || index == 0
                      ? null
                      : () => _move(id, index - 1, order),
                  icon: const Icon(Icons.arrow_back),
                ),
                const Icon(Icons.drag_indicator),
                IconButton(
                  tooltip: 'Move right',
                  onPressed: savingOrder || index == order.length - 1
                      ? null
                      : () => _move(id, index + 1, order),
                  icon: const Icon(Icons.arrow_forward),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (AndroidTvPlatform.instance.isTv)
          OutlinedButton.icon(
            onPressed: () => setState(() => _tvShowExtras = false),
            icon: const Icon(Icons.apps),
            label: const Text('Back to TV apps'),
          ),
        if (continueCards.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Continue watching',
            style: TextStyle(
              fontSize: compact ? 18 : 22,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: HomeContinueCard.heightFor(cardImageHeight) + 20,
            child: ListView.separated(
              key: const ValueKey('home-continue-row'),
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              itemCount: continueCards.length,
              separatorBuilder: (_, _) => SizedBox(width: compact ? 12 : 22),
              itemBuilder: (_, index) => continueCards[index],
            ),
          ),
          SizedBox(height: compact ? 18 : 28),
        ],
        if (widget.afterContinue != null) widget.afterContinue!,
        Row(
          children: [
            Expanded(
              child: Text(
                'Your apps',
                style: TextStyle(
                  fontSize: compact ? 20 : 28,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            // Phones get icon buttons so the heading row never overflows.
            if (compact)
              IconButton(
                tooltip: arranging ? 'Done arranging' : 'Arrange apps',
                onPressed: savingOrder
                    ? null
                    : () => setState(() => arranging = !arranging),
                icon: Icon(arranging ? Icons.check : Icons.swap_horiz),
              )
            else
              TextButton.icon(
                onPressed: savingOrder
                    ? null
                    : () => setState(() => arranging = !arranging),
                icon: Icon(arranging ? Icons.check : Icons.swap_horiz),
                label: Text(arranging ? 'Done arranging' : 'Arrange apps'),
              ),
            if (!arranging && compact)
              IconButton(
                tooltip: 'Add URL app',
                onPressed: () => editWebApp(
                  context,
                  widget.profileId,
                  null,
                  catalog: catalog,
                ),
                icon: const Icon(Icons.add),
              )
            else if (!arranging)
              TextButton.icon(
                onPressed: () => editWebApp(
                  context,
                  widget.profileId,
                  null,
                  catalog: catalog,
                ),
                icon: const Icon(Icons.add),
                label: const Text('Add URL app'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: _touchTiles(context) ? 10 : 14,
          runSpacing: _touchTiles(context) ? 6 : 14,
          children: [
            for (var i = 0; i < order.length; i++)
              KeyedSubtree(
                key: ValueKey(order[i]),
                child: arranging ? arrange(order[i], i) : tiles[order[i]]!,
              ),
          ],
        ),
        if (arranging) ...[
          const SizedBox(height: 8),
          const Text(
            'Drag tiles into order, or use Move left / Move right. Changes are saved for this profile.',
          ),
        ],
        if (error.isNotEmpty)
          Text(error, style: const TextStyle(color: Colors.orangeAccent)),
        if (podcastError.isNotEmpty)
          Text(
            podcastError,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }
}
