import 'package:millitop_tv/widgets/net_image.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:millitop_tv/services/service_features.dart';
import 'package:millitop_tv/widgets/feature_off_screen.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../services/podcast_playback.dart';
import '../services/global_playlists.dart';
import '../services/podcast_service.dart';
import '../services/podcast_downloads.dart';
import '../services/pip_playback.dart';
import '../theme/millitop_visual_theme.dart';
import '../widgets/podcast_player_bar.dart';

enum _PodcastFilter { all, audio, video, following }

class PodcastsScreen extends StatefulWidget {
  final int profileId;
  final PodcastCatalog? catalog;
  final PodcastPlayback? playback;
  final PodcastDownloads? downloads;
  final PodcastEpisode? initialEpisode;
  const PodcastsScreen({
    super.key,
    required this.profileId,
    this.catalog,
    this.playback,
    this.downloads,
    this.initialEpisode,
  });
  @override
  State<PodcastsScreen> createState() => _PodcastsScreenState();
}

class _PodcastsScreenState extends State<PodcastsScreen> {
  late final playback = widget.playback ?? PodcastPlayback.instance;
  late final downloadService = widget.downloads ?? PodcastDownloads();
  final search = TextEditingController();
  late final PodcastCatalog catalog = widget.catalog ?? PodcastCatalog();
  List<PodcastShow> shows = [];
  List<PodcastEpisode> episodes = [];
  List<PodcastEpisode> downloads = [];
  _PodcastFilter filter = _PodcastFilter.all;
  bool loading = true;
  String error = '', query = '';
  int generation = 0;
  String? downloading;
  String downloadStatus = '';
  Set<String> favoriteEpisodeKeys = {};

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      await playback.initialize(widget.profileId);
      final favorites = await GlobalPlaylistStore().load(widget.profileId);
      final saved = await downloadService.list(widget.profileId);
      if (!mounted) return;
      setState(() {
        downloads = saved;
        favoriteEpisodeKeys = favorites.favorites.values
            .where((v) => !v.deleted)
            .map((v) => v.item.key)
            .toSet();
      });
      final initial = widget.initialEpisode;
      if (initial != null) {
        setState(() {
          shows = [initial.show];
          episodes = [initial];
          loading = false;
        });
        await playback.play(initial);
        return;
      }
      await _discover();
    } catch (e) {
      if (mounted) {
        setState(() {
          error = 'Could not load podcasts: $e';
          loading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    generation++;
    search.dispose();
    super.dispose();
  }

  Future<void> _discover() async {
    final request = ++generation;
    setState(() {
      loading = true;
      error = '';
    });
    try {
      final results = filter == _PodcastFilter.following
          ? playback.library.following
          : await catalog.search(query.isEmpty ? 'popular podcasts' : query);
      if (!mounted || request != generation) return;
      setState(() {
        shows = results;
        episodes = [];
      });
      // Keep discovery responsive: show directory cards before publisher feeds finish.
      final feeds = await Future.wait(
        results.take(6).map((show) async {
          try {
            return await catalog.episodes(show);
          } catch (e) {
            if (mounted && request == generation) {
              setState(() => error = 'Could not refresh "${show.title}": $e');
            }
            return <PodcastEpisode>[];
          }
        }),
      );
      if (!mounted || request != generation) return;
      final latest = feeds.expand((list) => list).toList()
        ..sort(
          (a, b) => (b.published ?? DateTime(1970)).compareTo(
            a.published ?? DateTime(1970),
          ),
        );
      setState(() {
        episodes = latest;
        loading = false;
      });
    } catch (e) {
      if (mounted && request == generation) {
        setState(() {
          error =
              'Podcast discovery failed. Check your connection and retry. $e';
          loading = false;
        });
      }
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Podcast action failed: $e')));
      }
    }
  }

  bool _matches(PodcastEpisode episode) => switch (filter) {
    _PodcastFilter.audio => !episode.video,
    _PodcastFilter.video => episode.video,
    _PodcastFilter.following => playback.library.following.any(
      (show) => show.id == episode.show.id,
    ),
    _PodcastFilter.all => true,
  };

  Future<void> _openShow(PodcastShow show) async {
    final feed = catalog.episodes(show);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.8,
          child: Column(
            children: [
              AnimatedBuilder(
                animation: playback,
                builder: (context, _) => Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                  child: Row(
                    children: [
                      _art(show.artwork, 88),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              show.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              show.author,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: context.millitopTheme.mutedColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      playback.library.following.any((e) => e.id == show.id)
                          ? OutlinedButton(
                              onPressed: () => unawaited(
                                _run(() => playback.follow(show)),
                              ),
                              child: const Text('Following'),
                            )
                          : FilledButton(
                              onPressed: () => unawaited(
                                _run(() => playback.follow(show)),
                              ),
                              child: const Text('Follow'),
                            ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: FutureBuilder<List<PodcastEpisode>>(
                  future: feed,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Center(
                        child: Text(
                          'Could not load this feed: ${snapshot.error}',
                        ),
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final values = snapshot.data!.where(_matches).toList();
                    if (values.isEmpty) {
                      return const Center(
                        child: Text(
                          'No matching audio/video episodes in this feed.',
                        ),
                      );
                    }
                    return ListView(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                      children: _groupedEpisodes(values),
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

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July',
    'August', 'September', 'October', 'November', 'December',
  ];

  String _monthLabel(DateTime? d) {
    if (d == null) return 'Earlier';
    final now = DateTime.now();
    if (d.year == now.year && d.month == now.month) return 'This month';
    return d.year == now.year
        ? _months[d.month - 1]
        : '${_months[d.month - 1]} ${d.year}';
  }

  /// Episodes grouped under month headings, newest first, with room
  /// between the cards so each one reads as its own item.
  List<Widget> _groupedEpisodes(List<PodcastEpisode> list) {
    final sorted = [...list]
      ..sort(
        (a, b) => (b.published ?? DateTime.fromMillisecondsSinceEpoch(0))
            .compareTo(a.published ?? DateTime.fromMillisecondsSinceEpoch(0)),
      );
    final out = <Widget>[];
    String? last;
    for (final episode in sorted) {
      final label = _monthLabel(episode.published);
      if (label != last) {
        last = label;
        out.add(
          Padding(
            padding: EdgeInsets.only(top: out.isEmpty ? 4 : 20, bottom: 10),
            child: Text(
              label.toUpperCase(),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
                color: context.millitopTheme.mutedColor,
              ),
            ),
          ),
        );
      }
      out.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: _episodeRow(episode),
        ),
      );
    }
    return out;
  }

  Widget _showCard(PodcastShow show) {
    final tokens = context.millitopTheme;
    final following = playback.library.following.any((e) => e.id == show.id);
    return _panel(
      InkWell(
        borderRadius: BorderRadius.circular(tokens.cardRadius),
        onTap: () => unawaited(_openShow(show)),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              _art(show.artwork, 96),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      show.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      show.author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: tokens.mutedColor),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 32,
                      child: following
                          ? OutlinedButton(
                              onPressed: () => unawaited(
                                _run(() => playback.follow(show)),
                              ),
                              child: const Text('Following'),
                            )
                          : FilledButton(
                              onPressed: () => unawaited(
                                _run(() => playback.follow(show)),
                              ),
                              child: const Text('Follow'),
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _showGrid(List<PodcastShow> list) => LayoutBuilder(
    builder: (context, c) {
      final columns = c.maxWidth >= 1100
          ? 3
          : c.maxWidth >= 700
          ? 2
          : 1;
      const gap = 16.0;
      final width = (c.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final show in list)
            SizedBox(width: width, child: _showCard(show)),
        ],
      );
    },
  );

  Widget _art(String url, double size) => ClipRRect(
    borderRadius: BorderRadius.circular(10),
    child: SizedBox(
      width: size,
      height: size,
      child: url.isEmpty
          ? const Icon(Icons.podcasts, size: 36)
          : NetImage(
              url,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) =>
                  const Icon(Icons.podcasts, size: 36),
            ),
    ),
  );

  Widget _badge(bool video) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(
        video ? Icons.videocam : Icons.headphones,
        size: 14,
        color: context.millitopTheme.accentColor,
      ),
      const SizedBox(width: 5),
      Text(
        video ? 'VIDEO' : 'AUDIO',
        style: TextStyle(
          fontSize: 11,
          color: context.millitopTheme.accentColor,
        ),
      ),
    ],
  );

  Widget _panel(Widget child) => Card(
    color: context.millitopTheme.panelColor,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(context.millitopTheme.cardRadius),
      side: BorderSide(color: context.millitopTheme.panelBorder),
    ),
    child: child,
  );

  Widget _episodeRow(PodcastEpisode episode) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 600;
      final actions = [
        IconButton(
          tooltip: favoriteEpisodeKeys.contains(HubItem.podcast(episode).key)
              ? 'Remove podcast favorite'
              : 'Favorite episode',
          icon: Icon(
            favoriteEpisodeKeys.contains(HubItem.podcast(episode).key)
                ? Icons.favorite
                : Icons.favorite_border,
          ),
          onPressed: () => unawaited(
            _run(() async {
              final key = HubItem.podcast(episode).key;
              final value = !favoriteEpisodeKeys.contains(key);
              await playback.setFavorite(episode, value);
              if (mounted) {
                setState(() {
                  if (value) {
                    favoriteEpisodeKeys.add(key);
                  } else {
                    favoriteEpisodeKeys.remove(key);
                  }
                });
              }
            }),
          ),
        ),
        IconButton(
          tooltip: 'Add episode to queue',
          icon: const Icon(Icons.playlist_add),
          onPressed: () => unawaited(_run(() => playback.enqueue(episode))),
        ),
        IconButton.filled(
          tooltip: episode.video ? 'Watch episode' : 'Listen to episode',
          icon: const Icon(Icons.play_arrow),
          onPressed: () => unawaited(_run(() => playback.play(episode))),
        ),
      ];
      return _panel(
        ListTile(
          leading: _art(episode.artwork, compact ? 36 : 52),
          title: Text(
            episode.show.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(episode.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _badge(episode.video),
                  Text(
                    podcastTime(episode.duration),
                    style: TextStyle(color: context.millitopTheme.mutedColor),
                  ),
                  if (episode.published != null)
                    Text(
                      '${episode.published!.toLocal()}'.split(' ').first,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
              if (compact) Wrap(children: actions),
            ],
          ),
          onTap: () => _episodeDetails(episode),
          trailing: compact
              ? null
              : Row(mainAxisSize: MainAxisSize.min, children: actions),
        ),
      );
    },
  );

  Future<void> _episodeDetails(PodcastEpisode episode) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(episode.title),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Text(
            episode.description.isEmpty
                ? 'No episode description provided.'
                : episode.description,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: downloading != null
              ? null
              : () {
                  Navigator.pop(context);
                  unawaited(_download(episode));
                },
          child: const Text('Download for offline'),
        ),
        TextButton(
          onPressed: () {
            Navigator.pop(context);
            unawaited(
              _run(() async {
                await downloadService.remove(widget.profileId, episode);
                if (mounted) {
                  setState(
                    () => downloads.removeWhere((e) => e.key == episode.key),
                  );
                }
              }),
            );
          },
          child: const Text('Remove download'),
        ),
        TextButton(
          onPressed: () {
            Navigator.pop(context);
            unawaited(_run(() => playback.enqueue(episode)));
          },
          child: const Text('Add to queue'),
        ),
        TextButton(
          onPressed: () {
            Navigator.pop(context);
            unawaited(_run(() => playback.play(episode, restart: true)));
          },
          child: const Text('Play from beginning'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.pop(context);
            unawaited(_run(() => playback.play(episode)));
          },
          child: Text(episode.video ? 'Watch / resume' : 'Listen / resume'),
        ),
      ],
    ),
  );

  Future<void> _download(PodcastEpisode episode) async {
    setState(() {
      downloading = episode.key;
      downloadStatus = 'Downloading ${episode.title}...';
    });
    try {
      await downloadService.download(widget.profileId, episode, (bytes, total) {
        if (mounted) {
          setState(
            () => downloadStatus = total != null && total > 0
                ? 'Downloading: ${(bytes / total * 100).round()}%'
                : 'Downloading: ${(bytes / 1024 / 1024).toStringAsFixed(1)} MB',
          );
        }
      });
      if (mounted) {
        setState(() {
          if (!downloads.any((e) => e.key == episode.key)) {
            downloads.add(episode);
          }
          downloadStatus = 'Download saved. This episode can now play offline.';
        });
      }
    } catch (e) {
      if (mounted) setState(() => downloadStatus = 'Download failed: $e');
    } finally {
      if (mounted) setState(() => downloading = null);
    }
  }

  Future<void> _fullscreenVideo() => showDialog<void>(
    context: context,
    builder: (context) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        children: [
          Positioned.fill(child: Video(controller: playback.videoController!)),
          Positioned(
            top: 12,
            right: 12,
            child: IconButton.filled(
              tooltip: 'Exit podcast full screen',
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.pop(context),
            ),
          ),
        ],
      ),
    ),
  );

  Future<void> _goHomeWithMiniPlayer() async {
    final current = playback.active;
    final currentPlayer = playback.player;
    final currentController = playback.videoController;
    if (current == null) {
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
      return;
    }
    if (current.video && currentPlayer != null && currentController != null) {
      await PipPlaybackController.instance.minimize(
        PipPlaybackSession(
          player: currentPlayer,
          video: currentController,
          title: current.title,
          subtitle: current.show.title,
          seekable: true,
          onClose: () => playback.stop(),
        ),
      );
    }
    if (mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) => !ServiceFeatures.instance.podcastsOn
      ? const FeatureOffScreen(name: 'Podcasts')
      : AnimatedBuilder(
    animation: playback,
    builder: (context, _) {
      final matching = episodes.where(_matches).take(40).toList();
      final resumed =
          playback.library.progress.values
              .whereType<Map>()
              .where(
                (e) =>
                    e['completed'] != true &&
                    (e['positionMs'] as int? ?? 0) > 0,
              )
              .toList()
            ..sort(
              (a, b) => b['updatedAtUtc'].toString().compareTo(
                a['updatedAtUtc'].toString(),
              ),
            );
      return Scaffold(
        appBar: AppBar(
          title: const Text('Podcasts'),
          actions: [
            IconButton(
              tooltip: 'Podcast queue',
              icon: const Icon(Icons.queue_music),
              onPressed: () =>
                  unawaited(showPodcastQueue(context, controller: playback)),
            ),
            IconButton(
              tooltip: 'Refresh podcasts',
              icon: const Icon(Icons.refresh),
              onPressed: _discover,
            ),
            IconButton(
              tooltip: 'Back to MILLITOPTV',
              icon: const Icon(Icons.close),
              onPressed: () => unawaited(_goHomeWithMiniPlayer()),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: PodcastPlayerBar(
            playback: playback,
            onOpenQueue: () =>
                unawaited(showPodcastQueue(context, controller: playback)),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 32),
          children: [
            const Text(
              'Listen. Watch. Pick up where you left off.',
              style: TextStyle(fontSize: 16),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: search,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Search Apple Podcasts',
                suffixIcon: IconButton(
                  tooltip: 'Search podcasts',
                  icon: const Icon(Icons.arrow_forward),
                  onPressed: () {
                    query = search.text.trim();
                    unawaited(_discover());
                  },
                ),
              ),
              onSubmitted: (value) {
                query = value.trim();
                unawaited(_discover());
              },
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              children: [
                for (final value in _PodcastFilter.values)
                  ChoiceChip(
                    label: Text(switch (value) {
                      _PodcastFilter.all => 'All',
                      _PodcastFilter.audio => 'Audio',
                      _PodcastFilter.video => 'Video',
                      _PodcastFilter.following => 'Following',
                    }),
                    selected: filter == value,
                    onSelected: (_) {
                      final previous = filter;
                      setState(() => filter = value);
                      if (value == _PodcastFilter.following ||
                          shows.isEmpty ||
                          previous == _PodcastFilter.following) {
                        unawaited(_discover());
                      }
                    },
                  ),
              ],
            ),
            if (loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: LinearProgressIndicator(),
              ),
            if (error.isNotEmpty)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (downloadStatus.isNotEmpty) Text(downloadStatus),
            if (downloads.where(_matches).isNotEmpty) ...[
              _heading('Downloaded episodes'),
              for (final episode in downloads.where(_matches))
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _episodeRow(episode),
                ),
            ],
            if (playback.active?.video == true &&
                playback.videoController != null) ...[
              const SizedBox(height: 16),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Video(
                    controller: playback.videoController!,
                    controls: NoVideoControls,
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _fullscreenVideo,
                  icon: const Icon(Icons.fullscreen),
                  label: const Text('Full screen'),
                ),
              ),
            ],
            if (resumed.isNotEmpty) ...[
              _heading('Continue listening & watching'),
              Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  for (final item in resumed.take(6))
                    if (_matches(
                      PodcastEpisode.fromJson(
                        Map<String, dynamic>.from(item['episode'] as Map),
                      ),
                    ))
                      SizedBox(
                        width: MediaQuery.sizeOf(context).width < 700
                            ? double.infinity
                            : 480,
                        child: _panel(
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _episodeRow(
                                  PodcastEpisode.fromJson(
                                    Map<String, dynamic>.from(
                                      item['episode'] as Map,
                                    ),
                                  ),
                                ),
                                LinearProgressIndicator(
                                  value: (item['durationMs'] as int? ?? 0) > 0
                                      ? ((item['positionMs'] as int) /
                                                (item['durationMs'] as int))
                                            .clamp(0.0, 1.0)
                                      : 0,
                                ),
                                Text(
                                  '${podcastTime(Duration(milliseconds: item['positionMs'] as int))} / '
                                  '${podcastTime(Duration(milliseconds: item['durationMs'] as int? ?? 0))}',
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                ],
              ),
            ],
            _heading(
              filter == _PodcastFilter.following
                  ? 'Following'
                  : query.isEmpty
                  ? 'Discover on Apple Podcasts'
                  : 'Search results',
            ),
            if (shows.isEmpty && !loading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text(
                    filter == _PodcastFilter.following
                        ? 'Follow a show to see it here.'
                        : 'No podcasts found.',
                  ),
                ),
              )
            else
              _showGrid(shows),
            _heading('Latest episodes'),
            if (matching.isEmpty && !loading)
              const Text(
                'No matching episodes. Open a show or search for another podcast.',
              ),
            ..._groupedEpisodes(matching),
          ],
        ),
      );
    },
  );

  Widget _heading(String title) => Padding(
    padding: const EdgeInsets.only(top: 32, bottom: 14),
    child: Text(
      title,
      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
    ),
  );
}
