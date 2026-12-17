import 'package:millitop_tv/widgets/net_image.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pstube_engine/pstube_engine.dart';

import '../services/device_connection.dart';
import '../services/global_playlists.dart';
import '../services/home_preferences.dart';
import '../services/live_tv_control.dart';
import '../services/live_tv_sync.dart';
import '../services/music_service.dart';
import '../services/playlist_hub.dart';
import '../services/playlist_playback.dart';
import '../services/podcast_service.dart';
import '../services/profile_sync.dart';
import '../services/sleep_mode.dart';
import '../theme/millitop_visual_theme.dart';
import 'live_tv_media_screen.dart';
import 'live_tv_screen.dart';
import 'music_screen.dart';
import 'podcasts_screen.dart';
import 'sleep_mode_panel.dart';
import 'youtube_screen.dart';

Widget hubDestination(
  int profile,
  HubItem item, {
  PlaylistPlaybackSession? mixedSession,
  String? mixedSessionEntryId,
}) => switch (item.type) {
  HubMediaType.channel => LiveTvScreen(
    profileId: profile,
    initialSourceId: item.sourceId,
    initialChannelId: item.id,
  ),
  HubMediaType.movie ||
  HubMediaType.series ||
  HubMediaType.episode => LiveTvMediaScreen(
    profileId: profile,
    initialSourceId: item.sourceId,
    initialLibraryItem: LiveTvLibraryItem.fromJson(item.payload),
    mixedSession: mixedSession,
    mixedSessionEntryId: mixedSessionEntryId,
  ),
  HubMediaType.song => MusicScreen(
    profileId: profile,
    initialTrack: MusicTrack.fromJson(item.payload),
  ),
  HubMediaType.podcast => PodcastsScreen(
    profileId: profile,
    initialEpisode: PodcastEpisode.fromJson(item.payload),
  ),
  HubMediaType.youtube => YouTubeScreen(
    profileId: profile,
    initialVideo: TubeVideo.fromJson(item.payload),
  ),
};

/// Opens one playlist step for the shared mixed-playlist session.
Future<PlaylistPlaybackExit?> openPlaylistSegment(
  BuildContext context,
  PlaylistPlaybackSession session,
  PlaylistSegment segment,
) async {
  final entry = segment.first;
  final item = entry.item;
  final Widget page = switch (item.type) {
    HubMediaType.song => MusicScreen(
      profileId: session.profileId,
      initialQueue: [
        for (final song in segment.items) MusicTrack.fromJson(song.payload),
      ],
    ),
    HubMediaType.youtube => YouTubeScreen(
      profileId: session.profileId,
      initialVideo: TubeVideo.fromJson(item.payload),
      mixedSession: session,
      mixedSessionEntryId: entry.entryId,
    ),
    _ => hubDestination(
      session.profileId,
      item,
      mixedSession: session,
      mixedSessionEntryId: entry.entryId,
    ),
  };
  final result = await Navigator.of(
    context,
  ).push<Object?>(MaterialPageRoute(builder: (_) => page));
  if (result is PlaylistPlaybackExit) {
    return result;
  }
  return const PlaylistPlaybackExit.explicitBack();
}

IconData _mediaIcon(HubMediaType type) => switch (type) {
  HubMediaType.channel => Icons.live_tv,
  HubMediaType.movie => Icons.movie_outlined,
  HubMediaType.series => Icons.video_library_outlined,
  HubMediaType.episode => Icons.smart_display_outlined,
  HubMediaType.song => Icons.music_note,
  HubMediaType.podcast => Icons.podcasts,
  HubMediaType.youtube => Icons.play_circle_outline,
};

enum PlaylistHubView { legacy, discover, playlists }

class PlaylistsScreen extends StatefulWidget {
  final int profileId;
  final bool embedded;
  final PlaylistHubView view;
  final PlaylistHubRepository? repository;
  final Future<void> Function(int profile, HubItem item)? onOpenItem;
  const PlaylistsScreen({
    super.key,
    required this.profileId,
    this.embedded = false,
    this.view = PlaylistHubView.legacy,
    this.repository,
    this.onOpenItem,
  });
  @override
  State<PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends State<PlaylistsScreen> {
  late final repository = widget.repository ?? PlaylistHubRepository();
  final search = TextEditingController();
  HubSnapshot data = const HubSnapshot();
  HubMediaType? type;
  String? sourceId;
  String error = '', syncWarning = '';
  bool loading = true, busy = false;
  int tab = 0, generation = 0;
  final pendingChannelSync = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_pullRemote());
  }

  /// Picks up playlists and favorites saved on the user's other devices.
  Future<void> _pullRemote() async {
    final profile = widget.profileId;
    final changed = await ProfileSync.pullCollections(profile);
    if (changed && mounted && widget.profileId == profile) await _load();
  }

  Future<void> _play(HubPlaylist list, {bool shuffle = false}) async {
    if (list.items.isEmpty) return;
    await PlaylistPlayback(
      profileId: widget.profileId,
      open: openPlaylistSegment,
    ).play(
      context,
      playlistId: list.id,
      name: list.name,
      items: list.items,
      shuffle: shuffle,
    );
    if (mounted) await _load();
  }

  KeyEventResult _handleDirectionalFocus(FocusNode node, KeyEvent event) {
    if (event.runtimeType.toString() == 'KeyUpEvent') {
      return KeyEventResult.ignored;
    }
    TraversalDirection? direction;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp) {
      direction = TraversalDirection.up;
    } else if (key == LogicalKeyboardKey.arrowDown) {
      direction = TraversalDirection.down;
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      direction = TraversalDirection.left;
    } else if (key == LogicalKeyboardKey.arrowRight) {
      direction = TraversalDirection.right;
    }
    if (direction == null) {
      return KeyEventResult.ignored;
    }
    final focusedWidget = FocusManager.instance.primaryFocus?.context?.widget;
    if (focusedWidget is EditableText) {
      return KeyEventResult.ignored;
    }
    node.focusInDirection(direction);
    return KeyEventResult.handled;
  }

  @override
  void didUpdateWidget(covariant PlaylistsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profileId != widget.profileId) {
      search.clear();
      type = null;
      sourceId = null;
      data = const HubSnapshot();
      error = '';
      syncWarning = '';
      pendingChannelSync.clear();
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    generation++;
    search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++generation;
    setState(() => loading = true);
    try {
      final next = await repository.load(widget.profileId);
      if (!mounted || request != generation) return;
      setState(() {
        data = next;
        loading = false;
        if (!next.available.any((v) => v.sourceId == sourceId)) sourceId = null;
      });
    } catch (e) {
      if (!mounted || request != generation) return;
      setState(() {
        loading = false;
        error = 'Could not load your playlists. $e';
      });
    }
  }

  Future<void> _sync(int profile) async {
    final connection = DeviceConnection.instance.connectionKey;
    if (connection.isEmpty || !DeviceConnection.instance.isConnected) {
      if (mounted && widget.profileId == profile) {
        setState(
          () => syncWarning =
              'Saved on this device. Connect and refresh to sync across your devices.',
        );
      }
      return;
    }
    final sourcesToSync = pendingChannelSync.toList();
    try {
      final prefs = repository.preferences;
      await LiveTvControlService().pushConfig(
        expectedConnection: connection,
        profileId: profile,
        sources: await prefs.liveTvSources(profile),
        tmdbApiKey: await prefs.tmdbApiKey(profile),
        profileState: await prefs.liveTvProfileSyncState(profile),
      );
      final channelKeys = await channelFavoriteKeys(profile);
      for (final source in sourcesToSync) {
        await LiveTvSyncService().syncFavorites(
          expectedConnection: connection,
          profileId: profile,
          sourceId: source,
          favorites: channelKeys
              .where((key) => key.startsWith('$source|'))
              .toSet(),
        );
        if (widget.profileId == profile) {
          pendingChannelSync.remove(source);
        }
      }
      if (mounted && widget.profileId == profile) {
        setState(() => syncWarning = '');
      }
    } catch (e) {
      debugPrint('Global playlists profile sync failed: $e');
      if (mounted && widget.profileId == profile) {
        setState(
          () => syncWarning =
              'Saved on this device. Profile sync failed; reconnect and refresh. $e',
        );
      }
    }
  }

  Future<void> _run(
    Future<void> Function(int profile) action, {
    HubItem? favoriteChange,
    int? ownerProfile,
  }) async {
    if (!mounted || busy) return;
    if (ownerProfile != null && ownerProfile != widget.profileId) {
      debugPrint('Playlist edit ignored because the active profile changed.');
      return;
    }
    final profile = widget.profileId;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await action(profile);
      if (favoriteChange?.type == HubMediaType.channel &&
          widget.profileId == profile) {
        pendingChannelSync.add(favoriteChange!.sourceId);
      }
      await _sync(profile);
      if (mounted && widget.profileId == profile) await _load();
    } catch (e) {
      debugPrint('Playlist action failed: $e');
      if (mounted && widget.profileId == profile) {
        setState(() => error = 'Could not update your library. $e');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _refresh() => _run((profile) async {
    final library = await repository.store.load(profile);
    if (!mounted || widget.profileId != profile) return;
    pendingChannelSync.addAll(
      library.favorites.values
          .where((v) => v.item.type == HubMediaType.channel)
          .map((v) => v.item.sourceId),
    );
  });

  bool _favorite(HubItem item) => data.favorites.any((v) => v.key == item.key);

  Future<void> _open(HubItem item, {int? ownerProfile}) async {
    if (!mounted) return;
    if (ownerProfile != null && ownerProfile != widget.profileId) {
      debugPrint('Saved media ignored because the active profile changed.');
      return;
    }
    final profile = widget.profileId;
    try {
      if (widget.onOpenItem != null) {
        await widget.onOpenItem!(profile, item);
      } else {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => hubDestination(profile, item)),
        );
      }
      if (mounted) await _load();
    } catch (e) {
      debugPrint('Saved media could not open: $e');
      if (mounted && widget.profileId == profile) {
        setState(() => error = 'Could not open "${item.title}". $e');
      }
    }
  }

  Future<String?> _name(String title, [String initial = '']) =>
      showDialog<String>(
        context: context,
        builder: (_) => _PlaylistNameDialog(title: title, initial: initial),
      );

  Future<void> _create([List<HubItem> items = const []]) async {
    final owner = widget.profileId;
    final name = await _name('New playlist');
    if (name == null || !mounted || widget.profileId != owner) return;
    await _run((profile) async {
      await repository.store.savePlaylist(profile, name: name, items: items);
    });
  }

  Future<void> _add(HubItem item, {int? ownerProfile}) async {
    if (!mounted) return;
    if (ownerProfile != null && ownerProfile != widget.profileId) {
      debugPrint(
        'Saved media selection ignored because the active profile changed.',
      );
      return;
    }
    final owner = widget.profileId;
    final lists = data.playlists.where((p) => p.editable).toList();
    final selected = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add to playlist'),
        content: SizedBox(
          width: math.min(480, MediaQuery.sizeOf(ctx).width - 48),
          height: math.min(300, MediaQuery.sizeOf(ctx).height * .5),
          child: ListView(
            children: [
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text('New playlist'),
                onTap: () => Navigator.pop(ctx, 'new'),
              ),
              for (final list in lists)
                ListTile(
                  title: Text(
                    list.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text('${list.items.length} items'),
                  onTap: () => Navigator.pop(ctx, list.id),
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
      ),
    );
    if (selected == null || !mounted || widget.profileId != owner) return;
    if (selected == 'new') {
      await _create([item]);
      return;
    }
    await _run((profile) async {
      final list = (await repository.store.load(profile)).playlists[selected];
      if (list == null || list.deleted) {
        throw StateError('That playlist no longer exists.');
      }
      await repository.store.savePlaylist(
        profile,
        id: list.id,
        name: list.name,
        items: [...list.items, item],
      );
    });
  }

  /// Global playlists, and the Movies & TV and Music playlists, can be edited
  /// here; Podcasts and YouTube lists stay read-only.
  bool _canEdit(HubPlaylist list) =>
      list.editable || list.origin == 'Movies & TV' || list.origin == 'Music';

  String _rawId(HubPlaylist list) {
    final colon = list.id.indexOf(':');
    return colon < 0 ? list.id : list.id.substring(colon + 1);
  }

  /// Saves [items] (and [name]) back to whichever app owns the playlist.
  Future<HubPlaylist?> _saveItems(
    int profile,
    HubPlaylist list,
    String name,
    List<HubItem> items,
  ) async {
    final now = DateTime.now().toUtc();
    if (list.editable) {
      return repository.store.savePlaylist(
        profile,
        id: list.id,
        name: name,
        items: items,
      );
    }
    if (list.origin == 'Movies & TV') {
      await repository.preferences.upsertLiveTvPlaylist(
        profile,
        LiveTvUserPlaylist(
          id: _rawId(list),
          name: name,
          items: [for (final i in items) LiveTvLibraryItem.fromJson(i.payload)],
          updatedAtUtc: now,
        ),
      );
    } else if (list.origin == 'Music') {
      await repository.music.upsertPlaylist(
        profile,
        MusicPlaylist(
          id: _rawId(list),
          name: name,
          createdAtUtc: list.updatedAtUtc,
          tracks: [for (final i in items) MusicTrack.fromJson(i.payload)],
        ),
      );
    } else {
      return null;
    }
    return HubPlaylist(
      id: list.id,
      name: name,
      items: items,
      updatedAtUtc: now,
      origin: list.origin,
    );
  }

  Future<void> _deleteList(int profile, HubPlaylist list) async {
    if (list.editable) {
      await repository.store.deletePlaylist(profile, list.id);
    } else if (list.origin == 'Movies & TV') {
      await repository.preferences.removeLiveTvPlaylist(profile, _rawId(list));
    } else if (list.origin == 'Music') {
      await repository.music.removePlaylist(profile, _rawId(list));
    }
  }

  Future<void> _collectionAction(HubPlaylist list, String action) async {
    final owner = widget.profileId;
    switch (action) {
      case 'play':
        await _play(list);
      case 'shuffle':
        await _play(list, shuffle: true);
      case 'copy':
        final name = await _name(
          'Copy to global playlist',
          '${list.name} copy',
        );
        if (name == null || !mounted || widget.profileId != owner) return;
        await _run((profile) async {
          await repository.store.savePlaylist(
            profile,
            name: name,
            items: list.items,
          );
        });
      case 'rename':
        final name = await _name('Rename playlist', list.name);
        if (name == null || !mounted || widget.profileId != owner) return;
        await _run((profile) async {
          await _saveItems(profile, list, name, list.items);
        });
      case 'delete':
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete playlist?'),
            content: Text(
              'Delete "${list.name}"? This will not remove your favorites.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted || widget.profileId != owner) return;
        await _run((profile) => _deleteList(profile, list));
    }
  }

  Future<void> _view(HubPlaylist list) async {
    final owner = widget.profileId;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final size = MediaQuery.sizeOf(dialogContext);
        return Dialog(
          insetPadding: const EdgeInsets.all(12),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: math.min(900, size.width - 24),
            height: size.height * .92,
            child: _PlaylistContents(
              playlist: list,
              available: data.available,
              isFavorite: _favorite,
              onOpen: (item) => _open(item, ownerProfile: owner),
              onFavorite: (item) => _run(
                (profile) =>
                    repository.setFavorite(profile, item, !_favorite(item)),
                favoriteChange: item,
                ownerProfile: owner,
              ),
              onAdd: (item) => _add(item, ownerProfile: owner),
              onPlay: (current, shuffle) => _play(current, shuffle: shuffle),
              onSave: _canEdit(list)
                  ? (items) async {
                      HubPlaylist? saved;
                      await _run((profile) async {
                        saved = await _saveItems(
                          profile,
                          list,
                          list.name,
                          items,
                        );
                      }, ownerProfile: owner);
                      return saved;
                    }
                  : null,
            ),
          ),
        );
      },
    );
    if (mounted) await _load();
  }

  bool _matches(HubItem item) {
    final query = search.text.trim().toLowerCase();
    return (type == null || item.type == type) &&
        (sourceId == null || item.sourceId == sourceId) &&
        (query.isEmpty ||
            '${item.title} ${item.subtitle} ${item.sourceName}'
                .toLowerCase()
                .contains(query));
  }

  static String _typeLabel(HubMediaType kind) => switch (kind) {
    HubMediaType.channel => 'Channels',
    HubMediaType.movie => 'Movies',
    HubMediaType.series => 'Series',
    HubMediaType.episode => 'Episodes',
    HubMediaType.song => 'Songs',
    HubMediaType.podcast => 'Podcasts',
    HubMediaType.youtube => 'YouTube',
  };

  Widget _shelfTitle(String title, {String? subtitle}) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        if (subtitle != null)
          Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );

  Widget _artShelf(List<HubItem> items) => SizedBox(
    height: 210,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(width: 12),
      itemBuilder: (context, index) => _HubArtCard(
        item: items[index],
        favorite: _favorite(items[index]),
        onOpen: () => unawaited(_open(items[index])),
      ),
    ),
  );

  /// Discover, laid out as shelves: a glance at what you watch and listen
  /// to, then jump-back-in, picks for you, and your collections.
  List<Widget> _discoverSections(
    List<HubItem> personal,
    List<HubPlaylist> collections,
  ) {
    final recent = data.recent.where(_matches).toList();
    final picks = personal.where(_matches).toList();
    final counts = <HubMediaType, int>{};
    for (final item in data.recent) {
      counts[item.type] = (counts[item.type] ?? 0) + 1;
    }
    final ranked = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final peak = ranked.isEmpty ? 1 : ranked.first.value;
    final empty = !loading && recent.isEmpty && picks.isEmpty;
    return [
      _shelfTitle(
        'Your trends',
        subtitle: ranked.isEmpty
            ? 'Watch and listen across the app and your trends show up here.'
            : 'What you have been enjoying lately. Tap one to filter.',
      ),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          _statTile(Icons.favorite_outline, '${data.favorites.length}', 'Favorites'),
          _statTile(Icons.queue_music, '${data.playlists.length}', 'Playlists'),
          _statTile(Icons.history, '${data.recent.length}', 'Recently enjoyed'),
        ],
      ),
      if (ranked.isNotEmpty) ...[
        const SizedBox(height: 12),
        for (final entry in ranked.take(5))
          InkWell(
            onTap: () => setState(() => type = entry.key),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  SizedBox(
                    width: 96,
                    child: Text(_typeLabel(entry.key)),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        minHeight: 10,
                        value: entry.value / peak,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 44,
                    child: Text('${entry.value}', textAlign: TextAlign.end),
                  ),
                ],
              ),
            ),
          ),
      ],
      if (recent.isNotEmpty) ...[
        _shelfTitle('Jump back in', subtitle: 'Pick up where you left off.'),
        _artShelf(recent.take(14).toList()),
      ],
      if (picks.isNotEmpty) ...[
        _shelfTitle('For you', subtitle: 'Picked from your favorites and history.'),
        _artShelf(picks.take(14).toList()),
      ],
      if (collections.isNotEmpty) ...[
        _shelfTitle('Your collections'),
        SizedBox(
          height: 210,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: collections.take(12).length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final list = collections[index];
              final cover = list.items
                  .map((item) => item.artwork)
                  .firstWhere((art) => art.isNotEmpty, orElse: () => '');
              return SizedBox(
                width: 150,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => unawaited(_view(list)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 150,
                        height: 150,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: cover.isEmpty
                              ? const ColoredBox(
                                  color: Colors.black26,
                                  child: Icon(Icons.playlist_play, size: 48),
                                )
                              : NetImage(
                                  cover,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => const ColoredBox(
                                    color: Colors.black26,
                                    child: Icon(Icons.playlist_play, size: 48),
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        list.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        '${list.items.length} items',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
      if (empty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Text(
            'Nothing here yet. Watch a show, play a song or save a favorite and Discover fills in.',
          ),
        ),
      const SizedBox(height: 24),
    ];
  }

  Widget _statTile(IconData icon, String value, String label) => Container(
    width: 150,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: context.millitopTheme.panelColor,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon),
        const SizedBox(height: 8),
        Text(
          value,
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
        ),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );

  Widget _row(HubItem item) => _HubItemTile(
    item: item,
    favorite: _favorite(item),
    onOpen: () => unawaited(_open(item)),
    onFavorite: busy
        ? null
        : () => unawaited(
            _run(
              (profile) =>
                  repository.setFavorite(profile, item, !_favorite(item)),
              favoriteChange: item,
            ),
          ),
    onAdd: busy ? null : () => unawaited(_add(item)),
  );

  @override
  Widget build(BuildContext context) {
    final showDiscovery = widget.view != PlaylistHubView.playlists;
    final showPlaylists = widget.view != PlaylistHubView.discover;
    final personal = data.forYou;
    final personalKeys = personal.map((v) => v.key).toSet();
    final remaining =
        data.favorites.where((v) => !personalKeys.contains(v.key)).toList()
          ..sort((a, b) => a.title.compareTo(b.title));
    final favorites = [...personal, ...remaining].where(_matches).toList();
    final collections = data.playlists
        .where(
          (p) =>
              (type == null &&
                  sourceId == null &&
                  p.name.toLowerCase().contains(
                    search.text.trim().toLowerCase(),
                  )) ||
              p.items.any(_matches),
        )
        .toList();
    final sources = {
      for (final item in data.available)
        item.sourceId: item.type == HubMediaType.podcast
            ? 'Podcasts · ${item.subtitle}'
            : item.sourceName,
    };
    final body = DefaultTabController(
      length: 2,
      child: SafeArea(
        child: Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height < 500
                    ? 100
                    : (widget.embedded ? 190 : 260),
              ),
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          Text(
                            widget.view == PlaylistHubView.discover
                                ? 'Discover'
                                : widget.view == PlaylistHubView.playlists
                                ? 'Playlist'
                                : 'Your Playlists',
                            style: Theme.of(context).textTheme.headlineSmall,
                          ),
                          if (showPlaylists)
                            FilledButton.icon(
                              onPressed: loading || busy
                                  ? null
                                  : () => unawaited(_create()),
                              icon: const Icon(Icons.playlist_add),
                              label: const Text('New playlist'),
                            ),
                          IconButton(
                            tooltip: 'Refresh collections',
                            onPressed: busy
                                ? null
                                : () => unawaited(_refresh()),
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        showDiscovery
                            ? 'Your saved media and recommendations across your connected apps.'
                            : 'Your playlists across connected apps. Play, create and manage them here.',
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: search,
                        decoration: InputDecoration(
                          labelText: widget.view == PlaylistHubView.discover
                              ? 'Search Discover and favorites'
                              : widget.view == PlaylistHubView.playlists
                              ? 'Search playlists'
                              : 'Search playlists and favorites',
                          prefixIcon: Icon(Icons.search),
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                      if (sources.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          key: ValueKey(sourceId),
                          isExpanded: true,
                          initialValue: sourceId,
                          hint: const Text('All sources'),
                          decoration: const InputDecoration(
                            labelText: 'Source',
                          ),
                          items: [
                            const DropdownMenuItem<String>(
                              value: null,
                              child: Text('All sources'),
                            ),
                            for (final entry in sources.entries)
                              DropdownMenuItem(
                                value: entry.key,
                                child: Text(
                                  entry.value,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (value) =>
                              setState(() => sourceId = value),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('All'),
                    selected: type == null,
                    onSelected: (_) => setState(() => type = null),
                  ),
                  for (final kind in HubMediaType.values)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: ChoiceChip(
                        label: Text(switch (kind) {
                          HubMediaType.channel => 'Channels',
                          HubMediaType.movie => 'Movies',
                          HubMediaType.series => 'Series',
                          HubMediaType.episode => 'Episodes',
                          HubMediaType.song => 'Songs',
                          HubMediaType.podcast => 'Podcasts',
                          HubMediaType.youtube => 'YouTube',
                        }),
                        selected: type == kind,
                        onSelected: (_) => setState(() => type = kind),
                      ),
                    ),
                ],
              ),
            ),
            if (showDiscovery)
              TabBar(
                onTap: (value) => setState(() => tab = value),
                tabs: [
                  Tab(
                    text: widget.view == PlaylistHubView.discover
                        ? 'Discover'
                        : 'Playlists (${data.playlists.length})',
                  ),
                  Tab(text: 'Favorites (${data.favorites.length})'),
                ],
              ),
            if (loading || busy) const LinearProgressIndicator(),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (error.isNotEmpty ||
                      syncWarning.isNotEmpty ||
                      data.warnings.isNotEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          [
                            error,
                            syncWarning,
                            ...data.warnings,
                          ].where((v) => v.isNotEmpty).join('\n'),
                        ),
                      ),
                    ),
                  if (showDiscovery && tab == 1) ...[
                    const Text(
                      'Favorites · sorted for you',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (!loading && favorites.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          'No matching favorites. Save channels, movies, series, episodes, songs, podcasts or YouTube videos in their apps to find them here.',
                        ),
                      ),
                    ...favorites.map(_row),
                  ] else ...[
                    if (widget.view == PlaylistHubView.discover)
                      ..._discoverSections(personal, collections)
                    else ...[
                    if (showDiscovery && personal.any(_matches)) ...[
                      const Text(
                        'For you',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      ...personal.where(_matches).take(4).map(_row),
                      const SizedBox(height: 16),
                    ],
                    if (showDiscovery && data.recent.any(_matches)) ...[
                      const Text(
                        'Recently enjoyed',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      ...data.recent.where(_matches).take(6).map(_row),
                      const SizedBox(height: 16),
                    ],
                    if (showPlaylists)
                      const Text(
                        'Saved playlists',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (showPlaylists && !loading && collections.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          'No matching playlists. Create a mixed-media playlist or save one in Music, Movies & TV, Podcasts or YouTube.',
                        ),
                      ),
                    if (showPlaylists && collections.isNotEmpty)
                      Wrap(
                        spacing: 16,
                        runSpacing: 20,
                        children: [
                          for (final list in collections)
                            _PlaylistCard(
                              list: list,
                              onOpen: () => unawaited(_view(list)),
                              menu: PopupMenuButton<String>(
                                tooltip: 'Playlist actions',
                                icon: const Icon(
                                  Icons.more_vert,
                                  color: Colors.white,
                                ),
                                onSelected: (value) => unawaited(
                                  _collectionAction(list, value),
                                ),
                                itemBuilder: (_) => [
                                  if (list.items.isNotEmpty) ...[
                                    const PopupMenuItem(
                                      value: 'play',
                                      child: Text('Play all'),
                                    ),
                                    const PopupMenuItem(
                                      value: 'shuffle',
                                      child: Text('Shuffle'),
                                    ),
                                  ],
                                  const PopupMenuItem(
                                    value: 'copy',
                                    child: Text('Copy to global playlist'),
                                  ),
                                  if (_canEdit(list)) ...[
                                    const PopupMenuItem(
                                      value: 'rename',
                                      child: Text('Rename'),
                                    ),
                                    const PopupMenuItem(
                                      value: 'delete',
                                      child: Text('Delete'),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final focusableBody = Focus(
      autofocus: true,
      onKeyEvent: _handleDirectionalFocus,
      child: body,
    );
    return widget.embedded
        ? focusableBody
        : Scaffold(
            appBar: AppBar(
              title: Text(
                widget.view == PlaylistHubView.discover
                    ? 'Discover'
                    : widget.view == PlaylistHubView.playlists
                    ? 'Playlist'
                    : 'Playlists',
              ),
              actions: [
                IconButton(
                  tooltip: 'Sleep timer',
                  onPressed: () => unawaited(
                    showSleepModeSheet(context, profileId: widget.profileId),
                  ),
                  icon: ListenableBuilder(
                    listenable: SleepMode.instance,
                    builder: (context, _) => Icon(
                      SleepMode.instance.deadline == null
                          ? Icons.nightlight_round_outlined
                          : Icons.timer_outlined,
                    ),
                  ),
                ),
              ],
            ),
            body: focusableBody,
          );
  }
}

/// A playlist as a poster card: a collage of its first titles' artwork, like
/// Jellyfin's collections. Tapping it opens the playlist in a window.
class _PlaylistCard extends StatelessWidget {
  final HubPlaylist list;
  final VoidCallback onOpen;
  final Widget menu;
  const _PlaylistCard({
    required this.list,
    required this.onOpen,
    required this.menu,
  });

  Widget _art(HubItem item) => item.artwork.isEmpty
      ? ColoredBox(
          color: Colors.black26,
          child: Center(child: Icon(_mediaIcon(item.type), size: 32)),
        )
      : NetImage(
          item.artwork,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => ColoredBox(
            color: Colors.black26,
            child: Center(child: Icon(_mediaIcon(item.type), size: 32)),
          ),
        );

  Widget _collage() {
    final seen = <String>{};
    final covers = <HubItem>[];
    for (final item in list.items) {
      if (item.artwork.isNotEmpty && seen.add(item.artwork)) covers.add(item);
      if (covers.length == 4) break;
    }
    if (covers.isEmpty) {
      return const ColoredBox(
        color: Colors.black26,
        child: Center(child: Icon(Icons.playlist_play, size: 56)),
      );
    }
    if (covers.length < 4) return _art(covers.first);
    return Column(
      children: [
        Expanded(
          child: Row(
            children: [
              Expanded(child: _art(covers[0])),
              const SizedBox(width: 2),
              Expanded(child: _art(covers[1])),
            ],
          ),
        ),
        const SizedBox(height: 2),
        Expanded(
          child: Row(
            children: [
              Expanded(child: _art(covers[2])),
              const SizedBox(width: 2),
              Expanded(child: _art(covers[3])),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 176,
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 176,
            height: 176,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _collage(),
                  Positioned(
                    top: 0,
                    right: 0,
                    child: DecoratedBox(
                      decoration: const BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.only(
                          bottomLeft: Radius.circular(12),
                        ),
                      ),
                      child: menu,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            list.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          Text(
            '${list.items.length} items · ${list.editable ? 'Your playlist' : list.origin}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ),
  );
}

class _PlaylistNameDialog extends StatefulWidget {
  final String title, initial;
  const _PlaylistNameDialog({required this.title, required this.initial});
  @override
  State<_PlaylistNameDialog> createState() => _PlaylistNameDialogState();
}

class _PlaylistNameDialogState extends State<_PlaylistNameDialog> {
  late final input = TextEditingController(text: widget.initial);
  final form = GlobalKey<FormState>();
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void _save() {
    if (form.currentState!.validate()) {
      Navigator.pop(context, input.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Form(
      key: form,
      child: TextFormField(
        controller: input,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Playlist name'),
        validator: (value) =>
            value?.trim().isNotEmpty == true ? null : 'Enter a playlist name.',
        onFieldSubmitted: (_) => _save(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Save')),
    ],
  );
}

class _HubArtCard extends StatelessWidget {
  final HubItem item;
  final bool favorite;
  final VoidCallback onOpen;
  const _HubArtCard({
    required this.item,
    required this.favorite,
    required this.onOpen,
  });
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 140,
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
            height: 140,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  item.artwork.isEmpty
                      ? ColoredBox(
                          color: Colors.black26,
                          child: Icon(_mediaIcon(item.type), size: 44),
                        )
                      : NetImage(
                          item.artwork,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => ColoredBox(
                            color: Colors.black26,
                            child: Icon(_mediaIcon(item.type), size: 44),
                          ),
                        ),
                  if (favorite)
                    const Positioned(
                      top: 6,
                      right: 6,
                      child: Icon(Icons.favorite, size: 18, color: Colors.white),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          Text(
            '${item.label} · ${item.subtitle.isEmpty ? item.sourceName : item.subtitle}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ),
  );
}

class _HubItemTile extends StatelessWidget {
  final HubItem item;
  final bool favorite;
  final VoidCallback onOpen;
  final VoidCallback? onFavorite, onAdd;
  const _HubItemTile({
    required this.item,
    required this.favorite,
    required this.onOpen,
    required this.onFavorite,
    required this.onAdd,
  });
  @override
  Widget build(BuildContext context) => Card(
    color: context.millitopTheme.panelColor,
    child: ListTile(
      leading: SizedBox(
        width: 40,
        height: 40,
        child: item.artwork.isEmpty
            ? Icon(_mediaIcon(item.type))
            : ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: NetImage(
                  item.artwork,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Icon(_mediaIcon(item.type)),
                ),
              ),
      ),
      title: Text(item.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${item.label} · ${item.sourceName}${item.subtitle.isEmpty ? '' : ' · ${item.subtitle}'}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: onOpen,
      trailing: PopupMenuButton<String>(
        tooltip: 'Actions for ${item.title}',
        onSelected: (value) {
          if (value == 'favorite') onFavorite?.call();
          if (value == 'add') onAdd?.call();
        },
        itemBuilder: (_) => [
          PopupMenuItem(
            value: 'favorite',
            enabled: onFavorite != null,
            child: Text(favorite ? 'Remove favorite' : 'Add favorite'),
          ),
          PopupMenuItem(
            value: 'add',
            enabled: onAdd != null,
            child: const Text('Add to playlist'),
          ),
        ],
      ),
    ),
  );
}

class _SeriesPlaylistGroup {
  final String id;
  final String title;
  const _SeriesPlaylistGroup({required this.id, required this.title});
}

class _PlaylistDisplayRow {
  final _SeriesPlaylistGroup? group;
  final int startIndex;
  final List<HubItem> items;
  const _PlaylistDisplayRow({
    required this.group,
    required this.startIndex,
    required this.items,
  });
}

class _PlaylistContents extends StatefulWidget {
  final HubPlaylist playlist;
  final List<HubItem> available;
  final bool Function(HubItem) isFavorite;
  final Future<void> Function(HubItem) onOpen, onFavorite, onAdd;
  final Future<HubPlaylist?> Function(List<HubItem>)? onSave;
  final Future<void> Function(HubPlaylist playlist, bool shuffle)? onPlay;
  const _PlaylistContents({
    this.onPlay,
    required this.playlist,
    required this.available,
    required this.isFavorite,
    required this.onOpen,
    required this.onFavorite,
    required this.onAdd,
    this.onSave,
  });
  @override
  State<_PlaylistContents> createState() => _PlaylistContentsState();
}

class _PlaylistContentsState extends State<_PlaylistContents> {
  late HubPlaylist playlist = widget.playlist;
  bool busy = false;
  bool selecting = false;
  String error = '';
  final expandedSeriesGroups = <String>{};
  final selected = <String>{};

  bool get _editable => widget.onSave != null;

  Future<void> _change(List<HubItem> items) async {
    if (busy || widget.onSave == null) return;
    setState(() => busy = true);
    final saved = await widget.onSave!(items);
    if (!mounted) return;
    setState(() {
      busy = false;
      if (saved != null) {
        playlist = saved;
        selected.removeWhere(
          (key) => !saved.items.any((item) => item.key == key),
        );
      }
      error = saved == null
          ? 'The playlist could not be saved. Close this window to review the error and retry.'
          : '';
    });
  }

  Future<void> _pick() async {
    final inList = playlist.items.map((v) => v.key).toSet();
    final choices = widget.available
        .where((v) => !inList.contains(v.key))
        .toList();
    final item = await showDialog<HubItem>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add saved media'),
        content: SizedBox(
          width: math.min(520, MediaQuery.sizeOf(ctx).width - 48),
          height: math.min(360, MediaQuery.sizeOf(ctx).height * .55),
          child: choices.isEmpty
              ? const Text(
                  'Favorite media in your apps first, then add it to this playlist.',
                )
              : ListView(
                  children: [
                    for (final item in choices)
                      ListTile(
                        title: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text('${item.label} · ${item.sourceName}'),
                        onTap: () => Navigator.pop(ctx, item),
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
      ),
    );
    if (item != null && mounted) await _change([...playlist.items, item]);
  }

  _SeriesPlaylistGroup? _seriesGroup(HubItem item) {
    final raw = item.payload['playlistGroup'];
    if (raw is! Map) {
      return null;
    }
    final value = Map<String, dynamic>.from(raw);
    if (value['type']?.toString() != 'series') {
      return null;
    }
    final id = value['id']?.toString().trim() ?? '';
    final title = value['title']?.toString().trim() ?? '';
    if (id.isEmpty || title.isEmpty) {
      return null;
    }
    return _SeriesPlaylistGroup(id: id, title: title);
  }

  /// Identifies the show an item belongs to, so every episode of it can be
  /// removed in one go (null for movies, songs and the like).
  String? _showKey(HubItem item) {
    final group = _seriesGroup(item);
    if (group != null) return 'group:${group.id}';
    final seriesId = item.payload['seriesId']?.toString().trim() ?? '';
    if (item.type == HubMediaType.episode && seriesId.isNotEmpty) {
      return 'series:${item.sourceId}|$seriesId';
    }
    return null;
  }

  List<_PlaylistDisplayRow> _rows() {
    final rows = <_PlaylistDisplayRow>[];
    var index = 0;
    while (index < playlist.items.length) {
      final item = playlist.items[index];
      final group = _seriesGroup(item);
      if (group == null) {
        rows.add(
          _PlaylistDisplayRow(group: null, startIndex: index, items: [item]),
        );
        index += 1;
        continue;
      }
      final grouped = <HubItem>[item];
      var cursor = index + 1;
      while (cursor < playlist.items.length) {
        final current = _seriesGroup(playlist.items[cursor]);
        if (current == null || current.id != group.id) {
          break;
        }
        grouped.add(playlist.items[cursor]);
        cursor += 1;
      }
      rows.add(
        _PlaylistDisplayRow(group: group, startIndex: index, items: grouped),
      );
      index = cursor;
    }
    return rows;
  }

  Future<void> _removeSeriesGroup(String groupId) async {
    await _change(
      playlist.items
          .where((item) => _seriesGroup(item)?.id != groupId)
          .toList(),
    );
  }

  Future<void> _removeWholeShow(HubItem item) async {
    final key = _showKey(item);
    if (key == null) return;
    final matching = playlist.items.where((v) => _showKey(v) == key).toList();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove the whole show?'),
        content: Text(
          'Remove all ${matching.length} episode${matching.length == 1 ? '' : 's'} of this show from "${playlist.name}"? Your favorites are not touched.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove all'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _change(playlist.items.where((v) => _showKey(v) != key).toList());
  }

  Future<void> _removeSelected() async {
    if (selected.isEmpty) return;
    final keep = playlist.items.where((v) => !selected.contains(v.key));
    selected.clear();
    selecting = false;
    await _change(keep.toList());
  }

  void _toggle(HubItem item) {
    setState(() {
      if (!selected.remove(item.key)) selected.add(item.key);
    });
  }

  void _toggleMany(List<HubItem> items) {
    final all = items.every((v) => selected.contains(v.key));
    setState(() {
      for (final item in items) {
        if (all) {
          selected.remove(item.key);
        } else {
          selected.add(item.key);
        }
      }
    });
  }

  Widget _editableRowActions(int index, HubItem item) => Row(
    mainAxisAlignment: MainAxisAlignment.end,
    children: [
      IconButton(
        tooltip: 'Move up',
        onPressed: busy || index == 0
            ? null
            : () {
                final items = List<HubItem>.from(playlist.items);
                items.insert(index - 1, items.removeAt(index));
                unawaited(_change(items));
              },
        icon: const Icon(Icons.arrow_upward),
      ),
      IconButton(
        tooltip: 'Move down',
        onPressed: busy || index == playlist.items.length - 1
            ? null
            : () {
                final items = List<HubItem>.from(playlist.items);
                items.insert(index + 1, items.removeAt(index));
                unawaited(_change(items));
              },
        icon: const Icon(Icons.arrow_downward),
      ),
      if (_showKey(item) != null)
        IconButton(
          tooltip: 'Remove every episode of this show',
          onPressed: busy ? null : () => unawaited(_removeWholeShow(item)),
          icon: const Icon(Icons.delete_sweep_outlined),
        ),
      IconButton(
        tooltip: 'Remove from playlist',
        onPressed: busy
            ? null
            : () => unawaited(
                _change(
                  playlist.items.where((v) => v.key != item.key).toList(),
                ),
              ),
        icon: const Icon(Icons.remove_circle_outline),
      ),
    ],
  );

  Widget _itemRow(HubItem item, {int? index}) {
    final tile = _HubItemTile(
      item: item,
      favorite: widget.isFavorite(item),
      onOpen: selecting ? () => _toggle(item) : () => unawaited(widget.onOpen(item)),
      onFavorite: () => unawaited(
        widget.onFavorite(item).then((_) {
          if (mounted) setState(() {});
        }),
      ),
      onAdd: () => unawaited(widget.onAdd(item)),
    );
    return Column(
      children: [
        if (selecting)
          Row(
            children: [
              Checkbox(
                value: selected.contains(item.key),
                onChanged: (_) => _toggle(item),
              ),
              Expanded(child: tile),
            ],
          )
        else
          tile,
        if (_editable && !selecting && index != null)
          _editableRowActions(index, item),
      ],
    );
  }

  Widget _selectionBar() => Material(
    elevation: 8,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Text('${selected.length} selected'),
          const SizedBox(width: 8),
          TextButton(
            onPressed: busy
                ? null
                : () => setState(() {
                    if (selected.length == playlist.items.length) {
                      selected.clear();
                    } else {
                      selected
                        ..clear()
                        ..addAll(playlist.items.map((v) => v.key));
                    }
                  }),
            child: Text(
              selected.length == playlist.items.length
                  ? 'Clear'
                  : 'Select all',
            ),
          ),
          const Spacer(),
          FilledButton.icon(
            key: const ValueKey('playlist-remove-selected'),
            onPressed: busy || selected.isEmpty
                ? null
                : () => unawaited(_removeSelected()),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Remove selected'),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: false,
      leading: CloseButton(onPressed: () => Navigator.of(context).maybePop()),
      title: Text(playlist.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      actions: [
        if (_editable && playlist.items.isNotEmpty)
          TextButton.icon(
            onPressed: busy
                ? null
                : () => setState(() {
                    selecting = !selecting;
                    selected.clear();
                  }),
            icon: Icon(selecting ? Icons.close : Icons.checklist),
            label: Text(selecting ? 'Done' : 'Select'),
          ),
        if (_editable)
          IconButton(
            tooltip: 'Add saved media',
            onPressed: busy ? null : () => unawaited(_pick()),
            icon: const Icon(Icons.playlist_add),
          ),
      ],
    ),
    bottomNavigationBar: selecting ? _selectionBar() : null,
    body: Column(
      children: [
        if (busy) const LinearProgressIndicator(),
        if (widget.onPlay != null && playlist.items.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  key: const ValueKey('playlist-play'),
                  autofocus: true,
                  onPressed: busy
                      ? null
                      : () => unawaited(widget.onPlay!(playlist, false)),
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Play all'),
                ),
                OutlinedButton.icon(
                  key: const ValueKey('playlist-shuffle'),
                  onPressed: busy
                      ? null
                      : () => unawaited(widget.onPlay!(playlist, true)),
                  icon: const Icon(Icons.shuffle),
                  label: const Text('Shuffle'),
                ),
                Text(
                  '${playlist.items.length} items · '
                  '${{for (final item in playlist.items) item.label}.join(', ')}',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        if (error.isNotEmpty)
          Padding(padding: const EdgeInsets.all(12), child: Text(error)),
        if (!_editable)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Saved in ${playlist.origin}. Copy it to a global playlist to edit a mixed-media version here.',
            ),
          ),
        Expanded(
          child: Builder(
            builder: (context) {
              final rows = _rows();
              return ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: playlist.items.isEmpty ? 1 : rows.length,
                itemBuilder: (context, index) {
                  if (playlist.items.isEmpty) {
                    return const Text(
                      'This playlist is empty. Add saved media using the button above.',
                    );
                  }
                  final row = rows[index];
                  final group = row.group;
                  if (group == null) {
                    return _itemRow(row.items.first, index: row.startIndex);
                  }
                  final expanded = expandedSeriesGroups.contains(group.id);
                  void toggleExpanded() => setState(() {
                    if (expanded) {
                      expandedSeriesGroups.remove(group.id);
                    } else {
                      expandedSeriesGroups.add(group.id);
                    }
                  });
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        children: [
                          ListTile(
                            leading: selecting
                                ? Checkbox(
                                    value: row.items.every(
                                      (v) => selected.contains(v.key),
                                    ),
                                    onChanged: (_) => _toggleMany(row.items),
                                  )
                                : const Icon(Icons.video_library_outlined),
                            title: Text(group.title),
                            subtitle: Text(
                              '${row.items.length} episodes${expanded ? ' · expanded' : ''}',
                            ),
                            onTap: selecting
                                ? () => _toggleMany(row.items)
                                : toggleExpanded,
                            trailing: Wrap(
                              spacing: 4,
                              children: [
                                if (_editable && !selecting)
                                  IconButton(
                                    tooltip:
                                        'Remove entire series from playlist',
                                    onPressed: busy
                                        ? null
                                        : () => unawaited(
                                            _removeSeriesGroup(group.id),
                                          ),
                                    icon: const Icon(Icons.delete_outline),
                                  ),
                                IconButton(
                                  tooltip: expanded
                                      ? 'Collapse series episodes'
                                      : 'Expand series episodes',
                                  onPressed: toggleExpanded,
                                  icon: Icon(
                                    expanded
                                        ? Icons.expand_less
                                        : Icons.expand_more,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (expanded)
                            for (
                              var localIndex = 0;
                              localIndex < row.items.length;
                              localIndex++
                            )
                              Padding(
                                padding: const EdgeInsets.only(left: 16),
                                child: _itemRow(
                                  row.items[localIndex],
                                  index: row.startIndex + localIndex,
                                ),
                              ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}
