import 'watch_party_panel.dart';
import 'package:millitop_tv/services/web_proxy.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../services/watch_party/watch_party_service.dart';
import '../services/web_play_errors.dart';
import '../services/native_play_errors.dart';
import '../services/app_log.dart';
import '../services/device_connection.dart';
import '../services/home_preferences.dart';
import '../services/global_playlists.dart';
import '../services/playlist_hub.dart';
import '../services/live_tv_epg.dart';
import '../services/live_tv_channel_cache.dart';
import '../services/live_tv_playlist.dart';
import '../services/live_tv_source.dart';
import '../services/live_tv_provider_reconcile.dart';
import '../services/live_tv_sync.dart';
import '../services/live_tv_control.dart';
import '../services/startup_guards.dart';
import '../services/playback_diagnostics.dart';
import '../services/playback_performance.dart';
import '../services/android_tv_platform.dart';
import '../widgets/live_tv_viewport_layout.dart';
import '../widgets/live_tv_remote_view.dart';
import '../services/pip_playback.dart';
import '../services/sleep_mode.dart';
import '../features/millitop_ai/mavae_access.dart';
import '../widgets/mavae_mark.dart';
import '../services/viewing_sessions.dart';
import '../theme/millitop_visual_theme.dart';
import '../widgets/live_tv_osd.dart';
import '../widgets/cast_button.dart';
import '../services/cast/cast_service.dart';
import '../widgets/redesign/live_tv_browse.dart';
import 'sleep_mode_panel.dart';
import 'sports_schedule_screen.dart';
import '../services/sports_service.dart';

enum _ChannelFilterMode { all, us, favorites, recent }

Map<ShortcutActivator, VoidCallback> liveTvPlaybackShortcutBindings({
  required bool shortcutsSuppressed,
  required VoidCallback onTogglePlayPause,
}) {
  if (shortcutsSuppressed) {
    return const {};
  }
  return {
    const SingleActivator(LogicalKeyboardKey.mediaPlayPause): onTogglePlayPause,
    const SingleActivator(LogicalKeyboardKey.space): onTogglePlayPause,
  };
}

class LiveTvScreen extends StatefulWidget {
  final int profileId;
  final String? initialSourceId;
  final String? initialChannelId;
  final bool openGuideOnStart;
  // From a link (e.g. Mavae's "your morning channel"): if the channel is gone,
  // just open the last channel instead of showing an error.
  final bool initialChannelOptional;
  // From the home screen's Game Day scoreboards: find this game's channel once
  // the channels load and offer the matches.
  final SportsGame? sportsGame;

  /// Set when the channel is known from the last time it played: it starts
  /// playing straight away while the full channel list loads behind it.
  final LiveTvRecentChannel? quickStart;
  const LiveTvScreen({
    super.key,
    required this.profileId,
    this.quickStart,
    this.initialSourceId,
    this.initialChannelId,
    this.openGuideOnStart = false,
    this.initialChannelOptional = false,
    this.sportsGame,
  });

  @override
  State<LiveTvScreen> createState() => _LiveTvScreenState();
}

class _LiveTvScreenState extends State<LiveTvScreen> {
  final service = const LiveTvPlaylistService();
  final epgService = const LiveTvEpgService();
  final channelCache = LiveTvChannelCache();
  final syncService = LiveTvSyncService();
  final controlService = LiveTvControlService();
  final subscriptions = <StreamSubscription<dynamic>>[];
  final sessionKey = 'live-tv';
  final timerSessionKey = 'native-live-tv';
  final secondaryTimerSessionKey = 'native-live-tv-secondary';
  final search = TextEditingController();
  final FocusNode searchFocusNode = FocusNode();

  /// The search text whose result panel was closed. The channel list stays
  /// filtered by it; typing something new brings the panel back.
  String dismissedSearch = '';
  final FocusNode screenFocusNode = FocusNode();
  final FocusNode fullScreenFocusNode = FocusNode();
  final ScrollController channelScrollController = ScrollController();
  Player? player;
  VideoController? video;
  Player? secondaryPlayer;
  VideoController? secondaryVideo;
  Player? tertiaryPlayer;
  VideoController? tertiaryVideo;
  Player? quaternaryPlayer;
  VideoController? quaternaryVideo;
  List<LiveTvSource> sources = [];
  List<LiveTvChannel> channels = [];
  List<String> groupOptions = const ['All'];
  List<LiveTvChannel> visibleChannels = const [];
  Set<String> duplicateChannelTitles = const {};
  final Map<String, List<String>> categoryRecencyBySource = {};
  final Map<String, String> selectedGroupByScope = {};
  LiveTvSource? source;
  bool allSourcesSelected = true;
  LiveTvChannel? selected;
  LiveTvChannel? selectedSecondary;
  LiveTvChannel? selectedTertiary;
  LiveTvChannel? selectedQuaternary;
  String selectedGroup = 'All';
  _ChannelFilterMode filterMode = _ChannelFilterMode.all;
  bool loading = true;
  bool opening = false;
  bool openingSecondary = false;
  bool openingTertiary = false;
  bool openingQuaternary = false;
  bool reconnecting = false;
  bool syncing = false;

  /// Cloud DVR recordings running in this household, keyed by channel key.
  Map<String, Map<String, dynamic>> activeRecordings = {};
  bool dvrBusy = false;
  Timer? dvrStatusTimer;
  bool osdVisible = false;
  bool mediaActive = false;
  int screenCount = 1;
  bool fullScreenVideo = false;
  bool fullScreenControlsVisible = true;
  int focusedPane = 0;
  String status = '';
  String error = '';
  String syncStatus = '';
  Timer? watchdog;
  Timer? reconnectMessageClear;
  Timer? osdHide;
  Timer? fullScreenControlsHide;
  DateTime? lastProgressAt;
  DateTime? lastReconnectAt;
  DateTime? becameNotPlayingAt;
  DateTime? bufferingStartedAtUtc;
  Duration lastPosition = Duration.zero;
  Duration lastDuration = Duration.zero;
  bool isPlaying = false;
  int reconnectAttempts = 0;
  PlaybackDiagnostics? diagnostics;
  bool userPaused = false;
  Timer? healthyReset;
  DateTime? lastOpenAt;
  int bufferingEpisodes = 0;
  int bufferingSessionMs = 0;
  Set<String> favorites = {};
  List<String> history = [];
  LiveTvEpg? epg;
  final Map<String, LiveTvEpg> epgBySource = {};
  final Map<String, String> epgErrorBySource = {};
  final Map<String, List<LiveTvProgram>> xtreamEpgFallback = {};
  final Set<String> xtreamEpgRequests = {};
  final Set<String> epgLoadingSourceIds = {};
  final Set<String> scopedSourceIds = {};
  final Map<String, Set<String>> scopedGroupsBySource = {};
  Timer? profileSyncDebounce;
  Timer? searchRecomputeDebounce;
  Timer? playbackStatusTimer;
  final Map<int, String> playbackEngineStatusByPane = {};
  bool _shortcutTypingSuppressed = false;
  PlaybackPerformanceSettings playbackPerformance =
      const PlaybackPerformanceSettings();
  bool playbackTuningWarningShown = false;
  int focusedChannelIndex = 0;
  int _channelLoadGeneration = 0;
  int _epgLoadGeneration = 0;
  int _openRequestCounter = 0;
  final Map<int, int> _openRequestByPane = {};
  final Map<int, LiveTvChannel> _pendingOpenByPane = {};
  final Map<String, List<LiveTvProgram>> _programsForChannelCache = {};
  final Map<String, String?> _resolvedChannelIdCache = {};
  final Map<String, List<LiveTvProgram>> _searchProgramsCache = {};
  bool preferUsChannelView = true;

  void _invalidateProgramCaches() {
    _programsForChannelCache.clear();
    _resolvedChannelIdCache.clear();
    _searchProgramsCache.clear();
  }

  /// Re-filters the channel list shortly after the user stops typing, instead
  /// of on every keystroke, so typing in the search box stays responsive.
  void _scheduleSearchRecompute() {
    searchRecomputeDebounce?.cancel();
    searchRecomputeDebounce = Timer(const Duration(milliseconds: 200), () {
      if (mounted) {
        _recomputeChannelViews();
      }
    });
  }

  /// Program lookup used only for search matching. Reuses the full guide
  /// resolution when it is already cached, otherwise falls back to the cheap
  /// exact lookup so filtering thousands of channels never scans the guide.
  List<LiveTvProgram> _programsForSearch(LiveTvChannel channel) {
    final sourceId = channel.sourceId ?? source?.id;
    final cacheKey = '${sourceId ?? 'none'}|${_channelKey(channel)}';
    final resolved = _programsForChannelCache[cacheKey];
    if (resolved != null) {
      return resolved;
    }
    final cachedSearch = _searchProgramsCache[cacheKey];
    if (cachedSearch != null) {
      return cachedSearch;
    }
    List<LiveTvProgram> values = const [];
    final selectedEpg = sourceId == null ? epg : epgBySource[sourceId] ?? epg;
    if (selectedEpg != null) {
      final id = selectedEpg.resolveChannelIdExact(
        tvgId: channel.tvgId,
        channelTitle: channel.title,
      );
      if (id != null && id.isNotEmpty) {
        values = selectedEpg.byChannelId[id] ?? const [];
      }
    }
    if (values.isEmpty) {
      values = xtreamEpgFallback[_channelKey(channel)] ?? const [];
    }
    _searchProgramsCache[cacheKey] = values;
    return values;
  }

  void _recomputeChannelViews() {
    final availableGroups = channels
        .map((channel) => channel.group?.trim() ?? '')
        .where((group) => group.isNotEmpty)
        .toSet();
    final sourceRecency = categoryRecencyBySource[_sourceId()] ?? const [];
    final recencyRank = <String, int>{};
    for (var i = 0; i < sourceRecency.length; i++) {
      recencyRank[sourceRecency[i]] = i;
    }
    final sortedGroups = availableGroups.toList()
      ..sort((a, b) {
        final ar = recencyRank[a];
        final br = recencyRank[b];
        if (ar != null && br != null) {
          return ar.compareTo(br);
        }
        if (ar != null) {
          return -1;
        }
        if (br != null) {
          return 1;
        }
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
    final nextGroups = ['All', ...sortedGroups];
    final effectiveGroup = nextGroups.contains(selectedGroup)
        ? selectedGroup
        : 'All';
    final query = search.text.trim().toLowerCase();
    final recentKeys = history.toSet();
    final rankedHistory = <String, int>{};
    for (var i = 0; i < history.length; i++) {
      rankedHistory[history[i]] = i;
    }
    final filtered = channels.where((channel) {
      final key = _channelKey(channel);
      if (filterMode == _ChannelFilterMode.us &&
          !_isConfidentUsChannel(channel)) {
        return false;
      }
      if (filterMode == _ChannelFilterMode.favorites && !_favorite(channel)) {
        return false;
      }
      if (filterMode == _ChannelFilterMode.recent &&
          !recentKeys.contains(key)) {
        return false;
      }
      if (effectiveGroup != 'All' && (channel.group ?? '') != effectiveGroup) {
        return false;
      }
      if (query.isEmpty) {
        return true;
      }
      final title = channel.title.toLowerCase();
      final group = (channel.group ?? '').toLowerCase();
      if (title.contains(query) || group.contains(query)) {
        return true;
      }
      final programText = _programsForSearch(
        channel,
      ).take(6).map((item) => item.title.toLowerCase()).join(' ');
      return programText.contains(query);
    }).toList();
    if (filterMode == _ChannelFilterMode.recent) {
      filtered.sort((a, b) {
        final ar = rankedHistory[_channelKey(a)] ?? 100000;
        final br = rankedHistory[_channelKey(b)] ?? 100000;
        return ar.compareTo(br);
      });
    } else if (filterMode == _ChannelFilterMode.us) {
      filtered.sort((a, b) {
        final af = _favorite(a) ? 0 : 1;
        final bf = _favorite(b) ? 0 : 1;
        if (af != bf) {
          return af.compareTo(bf);
        }
        final ar = rankedHistory[_channelKey(a)] ?? 100000;
        final br = rankedHistory[_channelKey(b)] ?? 100000;
        if (ar != br) {
          return ar.compareTo(br);
        }
        return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      });
    }
    final titleCounts = <String, int>{};
    for (final channel in channels) {
      final normalized = channel.title.trim().toLowerCase();
      if (normalized.isEmpty) {
        continue;
      }
      titleCounts[normalized] = (titleCounts[normalized] ?? 0) + 1;
    }
    final duplicates = titleCounts.entries
        .where((entry) => entry.value > 1)
        .map((entry) => entry.key)
        .toSet();
    _setState(() {
      selectedGroup = effectiveGroup;
      groupOptions = nextGroups;
      visibleChannels = filtered;
      duplicateChannelTitles = duplicates;
      if (visibleChannels.isEmpty) {
        focusedChannelIndex = 0;
      } else if (focusedChannelIndex >= visibleChannels.length) {
        focusedChannelIndex = visibleChannels.length - 1;
      } else if (focusedChannelIndex < 0) {
        focusedChannelIndex = 0;
      }
    });
  }

  LiveTvChannel? get _focusedChannel =>
      visibleChannels.isEmpty ? null : visibleChannels[focusedChannelIndex];

  bool _isConfidentUsChannel(LiveTvChannel channel) {
    final group = (channel.group ?? '').toLowerCase();
    final tvgId = (channel.tvgId ?? '').toLowerCase();
    final title = channel.title.toLowerCase();
    var score = 0;
    if (RegExp(
      r'(^|[|/\-:\s])(us|usa|united states|u\.s\.a?)([|/\-:\s]|$)',
    ).hasMatch(group)) {
      score += 2;
    }
    if (RegExp(r'(\.|_|-)(us|usa)(\.|_|-|$)').hasMatch(tvgId) ||
        RegExp(r'\.us($|[^\w])').hasMatch(tvgId)) {
      score += 2;
    }
    if (RegExp(r'(^|[|/\-:\s])(us|usa)([|/\-:\s]|$)').hasMatch(title)) {
      score += 1;
    }
    return score >= 2;
  }

  List<LiveTvChannel> _guideScopeChannels() {
    final recentKeys = history.toSet();
    final effectiveGroup = groupOptions.contains(selectedGroup)
        ? selectedGroup
        : 'All';
    return channels
        .where((channel) {
          final key = _channelKey(channel);
          if (filterMode == _ChannelFilterMode.us &&
              !_isConfidentUsChannel(channel)) {
            return false;
          }
          if (filterMode == _ChannelFilterMode.favorites &&
              !_favorite(channel)) {
            return false;
          }
          if (filterMode == _ChannelFilterMode.recent &&
              !recentKeys.contains(key)) {
            return false;
          }
          if (effectiveGroup != 'All' &&
              (channel.group ?? '') != effectiveGroup) {
            return false;
          }
          return true;
        })
        .toList(growable: false);
  }

  String _guideScopeLabel() {
    final sourceLabel = allSourcesSelected
        ? 'All sources'
        : (source?.name ?? 'Selected source');
    final modeLabel = switch (filterMode) {
      _ChannelFilterMode.all => 'All channels',
      _ChannelFilterMode.us => 'US channels',
      _ChannelFilterMode.favorites => 'Favorites',
      _ChannelFilterMode.recent => 'Recent',
    };
    final categoryLabel = selectedGroup == 'All'
        ? 'All categories'
        : 'Category: $selectedGroup';
    return '$sourceLabel · $modeLabel · $categoryLabel';
  }

  void _focusChannelByOffset(int delta) {
    if (visibleChannels.isEmpty) {
      return;
    }
    final next = (focusedChannelIndex + delta).clamp(
      0,
      visibleChannels.length - 1,
    );
    if (next == focusedChannelIndex) {
      return;
    }
    _setState(() => focusedChannelIndex = next);
    final targetOffset = (74.0 * next) - 148.0;
    if (!channelScrollController.hasClients) {
      return;
    }
    channelScrollController.animateTo(
      targetOffset.clamp(0, channelScrollController.position.maxScrollExtent),
      duration: const Duration(milliseconds: 130),
      curve: Curves.easeOut,
    );
  }

  void _focusChannelByPage(int pages) {
    if (visibleChannels.isEmpty) {
      return;
    }
    _focusChannelByOffset(8 * pages);
  }

  /// All / Favourites / Continue watching / US, then the most used categories.
  Widget _buildQuickFilters() {
    final categories = groupOptions.where((item) => item != 'All').toList();
    return LiveTvQuickFilters(
      modes: const [
        ('all', 'All'),
        ('favorites', 'Favourites'),
        ('recent', 'Continue watching'),
        ('us', 'US focus'),
      ],
      selectedMode: filterMode.name,
      categories: categories.take(8).toList(),
      selectedCategory: groupOptions.contains(selectedGroup)
          ? selectedGroup
          : 'All',
      onMode: (id) {
        final mode = _ChannelFilterMode.values.byName(id);
        _setState(() {
          filterMode = mode;
          selectedGroup = 'All';
          selectedGroupByScope[_sourceId()] = 'All';
          if (mode == _ChannelFilterMode.us) {
            preferUsChannelView = true;
          }
        });
        _recomputeChannelViews();
        unawaited(_scheduleProfileSync());
      },
      onCategory: _selectCategory,
      onAllCategories: () async {
        final picked = await showLiveTvCategoryPicker(
          context,
          categories: groupOptions,
          selected: selectedGroup,
        );
        if (picked != null && mounted) {
          _selectCategory(picked);
        }
      },
    );
  }

  void _selectCategory(String group) {
    _setState(() {
      selectedGroup = group;
      selectedGroupByScope[_sourceId()] = group;
    });
    _pinCategorySelection(group);
    _recomputeChannelViews();
    unawaited(_scheduleProfileSync());
  }

  /// Grouped results for the search box: matching categories, the first
  /// matching channels, and programmes on now whose title matches.
  Widget _buildSearchResults() {
    final query = search.text.trim().toLowerCase();
    final categories = groupOptions
        .where((item) => item != 'All' && item.toLowerCase().contains(query))
        .take(6)
        .toList();
    final channelHits = visibleChannels.take(60).toList();
    final programmeChannels = <LiveTvChannel>[];
    final programmes = <LiveTvSearchHit>[];
    String clock(DateTime value) =>
        TimeOfDay.fromDateTime(value.toLocal()).format(context);
    for (final channel in visibleChannels) {
      if (programmes.length >= 5) {
        break;
      }
      final now = _currentProgram(channel);
      if (now != null && now.title.toLowerCase().contains(query)) {
        programmeChannels.add(channel);
        programmes.add(
          LiveTvSearchHit(
            title: now.title,
            detail: '${channel.title} · until ${clock(now.end)}',
          ),
        );
      }
    }
    return LiveTvSearchResults(
      categories: categories,
      channelCount: visibleChannels.length,
      channels: [
        for (final channel in channelHits)
          LiveTvSearchHit(
            title: channel.title,
            detail: _currentProgram(channel)?.title ?? channel.group,
            live: true,
          ),
      ],
      onNow: programmes,
      onCategory: (index) {
        search.clear();
        _selectCategory(categories[index]);
      },
      onChannel: (index) => unawaited(_open(channelHits[index])),
      onProgramme: (index) => unawaited(_open(programmeChannels[index])),
    );
  }

  void _pinCategorySelection(String group) {
    if (group == 'All') {
      return;
    }
    final key = _sourceId();
    final current = categoryRecencyBySource[key] ?? const [];
    categoryRecencyBySource[key] = [
      group,
      ...current.where((item) => item != group),
    ].take(40).toList();
  }

  String _channelToken(LiveTvChannel channel) =>
      channel.tvgId?.trim().isNotEmpty == true
      ? 'tvg:${channel.tvgId!.trim()}'
      : 'name:${channel.title.toLowerCase()}';

  bool _sportsGameHandled = false;

  /// Sports schedule button: pick a game, then its channel.
  Future<void> _openSportsSchedule() async {
    final game = await Navigator.of(context).push<SportsGame>(
      MaterialPageRoute<SportsGame>(builder: (_) => SportsScheduleScreen(profileId: widget.profileId)),
    );
    if (game == null || !mounted) return;
    final channel = await _channelForGame(game, autoOpenSingle: true);
    if (channel != null && mounted) await _open(channel);
  }

  /// The channels carrying [game] (Cleveland, OH stations for over-the-air
  /// networks). One match opens directly when [autoOpenSingle]; several are
  /// listed so you can pick and come back to switch.
  Future<LiveTvChannel?> _channelForGame(SportsGame game, {required bool autoOpenSingle}) async {
    final matches = matchBroadcasts(channels, game.tv);
    final title = game.teams.map((t) => t.abbr.isNotEmpty ? t.abbr : t.name).join(' at ');
    if (matches.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(game.tv.isEmpty
            ? '$title: no channel is listed for this game yet.'
            : '$title is on ${game.tv.join(', ')}, which isn\'t in your channel list.')));
      }
      return null;
    }
    if (matches.length == 1 && autoOpenSingle) return matches.first.channel;
    if (!mounted) return null;
    return showDialog<LiveTvChannel>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Watch $title'),
        content: SizedBox(
          width: 480,
          child: ListView(shrinkWrap: true, children: [
            for (var i = 0; i < matches.length; i++)
              ListTile(
                autofocus: i == 0,
                leading: const Icon(Icons.live_tv),
                title: Text(matches[i].channel.title),
                subtitle: Text([matches[i].network, if (matches[i].channel.sourceName != null) matches[i].channel.sourceName!].join(' · ')),
                onTap: () => Navigator.of(context).pop(matches[i].channel),
              ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel'))],
      ),
    );
  }

  String _channelKey(LiveTvChannel channel) {
    final sourceId = channel.sourceId ?? source?.id ?? 'unknown';
    return '$sourceId|${_channelToken(channel)}';
  }

  String _sourceId() {
    if (allSourcesSelected) {
      return 'all';
    }
    return source?.id ?? 'default';
  }

  bool get splitScreen => screenCount > 1;

  LiveTvChannel? get _dvrChannel =>
      _channelForPane(splitScreen ? focusedPane : 0);

  /// True while the focused channel is being recorded (by any paired device).
  bool get recording {
    final channel = _dvrChannel;
    return channel != null &&
        activeRecordings.containsKey(_channelKey(channel));
  }

  /// Lets the viewer choose the live channel's audio track (language, 5.1).
  Future<void> _pickAudioTrack() async {
    final current = player;
    if (current == null) {
      return;
    }
    final tracks = current.state.tracks.audio
        .where((track) => track.id != 'auto' && track.id != 'no')
        .toList();
    if (tracks.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This channel has one audio track.')),
      );
      return;
    }
    final selectedTrack = current.state.track.audio;
    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Audio')),
            for (final (index, track) in tracks.indexed)
              ListTile(
                leading: Icon(
                  track == selectedTrack
                      ? Icons.check_circle
                      : Icons.audiotrack_outlined,
                ),
                title: Text(() {
                  final label = [track.title, track.language]
                      .whereType<String>()
                      .where((part) => part.trim().isNotEmpty)
                      .join(' · ');
                  return label.isEmpty ? 'Audio ${index + 1}' : label;
                }()),
                onTap: () async {
                  await current.setAudioTrack(track);
                  if (sheetContext.mounted) {
                    Navigator.pop(sheetContext);
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  Player? _playerForPane(int pane) {
    switch (pane) {
      case 1:
        return secondaryPlayer;
      case 2:
        return tertiaryPlayer;
      case 3:
        return quaternaryPlayer;
      default:
        return player;
    }
  }

  VideoController? _videoForPane(int pane) {
    switch (pane) {
      case 1:
        return secondaryVideo;
      case 2:
        return tertiaryVideo;
      case 3:
        return quaternaryVideo;
      default:
        return video;
    }
  }

  LiveTvChannel? _channelForPane(int pane) {
    switch (pane) {
      case 1:
        return selectedSecondary;
      case 2:
        return selectedTertiary;
      case 3:
        return selectedQuaternary;
      default:
        return selected;
    }
  }

  bool _openingForPane(int pane) {
    switch (pane) {
      case 1:
        return openingSecondary;
      case 2:
        return openingTertiary;
      case 3:
        return openingQuaternary;
      default:
        return opening;
    }
  }

  String _sourceTag(LiveTvChannel? channel) =>
      channel?.sourceName?.trim().isNotEmpty == true
      ? channel!.sourceName!.trim()
      : 'Unknown Source';

  String _paneLabel(int pane) {
    switch (pane) {
      case 1:
        return 'Top Right';
      case 2:
        return 'Bottom Left';
      case 3:
        return 'Bottom Right';
      default:
        return 'Top Left';
    }
  }

  LiveTvChannel? _channelByKey(String key) {
    final normalized = key.trim();
    for (final channel in channels) {
      if (_channelKey(channel) == normalized ||
          _channelToken(channel) == normalized ||
          _channelKey(channel).endsWith('|$normalized')) {
        return channel;
      }
    }
    return null;
  }

  bool _favorite(LiveTvChannel channel) =>
      favorites.contains(_channelKey(channel));

  String _displayTitle(LiveTvChannel channel) {
    if (!duplicateChannelTitles.contains(channel.title.trim().toLowerCase())) {
      return channel.title;
    }
    final group = channel.group?.trim();
    if (group != null && group.isNotEmpty) {
      return '${channel.title} ($group)';
    }
    if (channel.tvgId?.trim().isNotEmpty == true) {
      return '${channel.title} (${channel.tvgId!.trim()})';
    }
    return channel.title;
  }

  LiveTvProgram? _currentProgram(LiveTvChannel channel) {
    final values = _programsForChannel(channel);
    if (values.isEmpty) {
      return null;
    }
    final now = DateTime.now().toUtc();
    for (final item in values) {
      if (item.contains(now)) {
        return item;
      }
    }
    return null;
  }

  LiveTvProgram? _nextProgram(LiveTvChannel channel) {
    final values = _programsForChannel(channel);
    if (values.isEmpty) {
      return null;
    }
    final now = DateTime.now().toUtc();
    LiveTvProgram? current;
    for (final item in values) {
      if (item.contains(now)) {
        current = item;
        break;
      }
    }
    if (current != null) {
      final index = values.indexOf(current);
      if (index >= 0 && index + 1 < values.length) {
        return values[index + 1];
      }
    }
    for (final item in values) {
      if (!item.start.isBefore(now)) {
        return item;
      }
    }
    return null;
  }

  List<LiveTvProgram> _programsForChannel(LiveTvChannel channel) {
    final sourceId = channel.sourceId ?? source?.id;
    final cacheKey = '${sourceId ?? 'none'}|${_channelKey(channel)}';
    final cached = _programsForChannelCache[cacheKey];
    if (cached != null) {
      return cached;
    }
    final selectedEpg = sourceId == null ? epg : epgBySource[sourceId] ?? epg;
    if (selectedEpg != null) {
      final resolveKey =
          '${sourceId ?? 'none'}|${channel.tvgId ?? ''}|${channel.title.toLowerCase()}';
      final id = _resolvedChannelIdCache.containsKey(resolveKey)
          ? _resolvedChannelIdCache[resolveKey]
          : (_resolvedChannelIdCache[resolveKey] = selectedEpg.resolveChannelId(
              tvgId: channel.tvgId,
              channelTitle: channel.title,
            ));
      if (id != null && id.isNotEmpty) {
        final values = selectedEpg.byChannelId[id];
        if (values != null && values.isNotEmpty) {
          _programsForChannelCache[cacheKey] = values;
          return values;
        }
      }
    }
    final fallback = xtreamEpgFallback[_channelKey(channel)] ?? const [];
    _programsForChannelCache[cacheKey] = fallback;
    return fallback;
  }

  /// Quick "what's on" for the channels on screen, from the provider's
  /// per-channel guide, while (or instead of) the full XMLTV guide loads.
  Future<void> _prefetchVisibleXtreamGuide(int generation) async {
    final pending = visibleChannels
        .where((channel) {
          final sourceId = channel.sourceId ?? source?.id;
          if (sourceId == null || epgBySource[sourceId] != null) return false;
          if ((channel.streamId ?? '').trim().isEmpty) return false;
          return (xtreamEpgFallback[_channelKey(channel)] ?? const []).isEmpty;
        })
        .take(40)
        .toList();
    for (var i = 0; i < pending.length; i += 4) {
      if (!mounted ||
          !liveTvGenerationMatches(generation, _epgLoadGeneration)) {
        return;
      }
      await Future.wait(pending.skip(i).take(4).map(_loadXtreamFallbackEpg));
    }
  }

  Future<void> _loadXtreamFallbackEpg(LiveTvChannel channel) async {
    final selectedSource = sources.firstWhere(
      (item) => item.id == channel.sourceId,
      orElse: () => source ?? sources.first,
    );
    if (!selectedSource.isXtream) {
      return;
    }
    final streamId = channel.streamId?.trim() ?? '';
    if (streamId.isEmpty) {
      return;
    }
    final key = '${selectedSource.id}|$streamId';
    if (xtreamEpgRequests.contains(key)) {
      return;
    }
    xtreamEpgRequests.add(key);
    try {
      final values = await service.loadXtreamShortEpg(selectedSource, streamId);
      if (!mounted || selectedSource.id != source?.id) {
        return;
      }
      if (values.isNotEmpty) {
        _setState(() {
          upsertLiveTvGuideFallback(
            cache: xtreamEpgFallback,
            key: _channelKey(channel),
            programs: values,
          );
          _invalidateProgramCaches();
        });
      }
    } catch (_) {
    } finally {
      xtreamEpgRequests.remove(key);
    }
  }

  @override
  void initState() {
    super.initState();
    search.addListener(_scheduleSearchRecompute);
    searchFocusNode.addListener(_handleGlobalFocusChanged);
    FocusManager.instance.addListener(_handleGlobalFocusChanged);
    _handleGlobalFocusChanged();
    unawaited(_initialize());
    unawaited(_refreshActiveRecordings());
    dvrStatusTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_refreshActiveRecordings()),
    );
  }

  @override
  void dispose() {
    _finishBufferingTelemetry(aborted: true);
    dvrStatusTimer?.cancel();
    watchdog?.cancel();
    reconnectMessageClear?.cancel();
    osdHide?.cancel();
    fullScreenControlsHide?.cancel();
    profileSyncDebounce?.cancel();
    searchRecomputeDebounce?.cancel();
    playbackStatusTimer?.cancel();
    search.removeListener(_scheduleSearchRecompute);
    searchFocusNode.removeListener(_handleGlobalFocusChanged);
    FocusManager.instance.removeListener(_handleGlobalFocusChanged);
    searchFocusNode.dispose();
    screenFocusNode.dispose();
    fullScreenFocusNode.dispose();
    channelScrollController.dispose();
    search.dispose();
    ViewingSessions.instance.remove(timerSessionKey);
    ViewingSessions.instance.remove(secondaryTimerSessionKey);
    ViewingSessions.instance.remove('native-live-tv-tertiary');
    ViewingSessions.instance.remove('native-live-tv-quaternary');
    unawaited(_disposePlayer());
    unawaited(_disposeSecondaryPlayer());
    unawaited(_disposeTertiaryPlayer());
    unawaited(_disposeQuaternaryPlayer());
    unawaited(_applyPlatformFullscreen(false));
    super.dispose();
  }

  void _setState(VoidCallback update) {
    if (mounted) {
      setState(update);
    }
  }

  bool get _isTextInputFocused {
    if (searchFocusNode.hasFocus) {
      return true;
    }
    final focused = FocusManager.instance.primaryFocus;
    final context = focused?.context;
    if (context == null) {
      return false;
    }
    return context.widget is EditableText ||
        context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  void _handleGlobalFocusChanged() {
    final next = _isTextInputFocused;
    if (!mounted || next == _shortcutTypingSuppressed) {
      return;
    }
    setState(() => _shortcutTypingSuppressed = next);
  }

  Future<Player> _createConfiguredPlayer() async {
    final created = Player(
      configuration: playerConfigurationFor(playbackPerformance),
    );
    try {
      await applyNetworkResilience(created, live: true);
    } catch (_) {}
    try {
      await applyNativePlaybackPerformance(created, playbackPerformance);
    } catch (error) {
      if (!playbackTuningWarningShown) {
        playbackTuningWarningShown = true;
        _setState(
          () => status =
              'Playback tuning is partially unavailable on this device: $error',
        );
      }
    }
    return created;
  }

  void _ensurePlaybackStatusPolling() {
    playbackStatusTimer ??= Timer.periodic(const Duration(seconds: 4), (_) {
      unawaited(_refreshPlaybackEngineStatuses());
    });
    unawaited(_refreshPlaybackEngineStatuses());
  }

  Future<void> _refreshPlaybackEngineStatuses() async {
    final entries = <MapEntry<int, Player>>[];
    for (var pane = 0; pane < 4; pane++) {
      final current = _playerForPane(pane);
      if (current != null) {
        entries.add(MapEntry(pane, current));
      }
    }
    if (entries.isEmpty) {
      if (playbackEngineStatusByPane.isNotEmpty && mounted) {
        _setState(() => playbackEngineStatusByPane.clear());
      }
      return;
    }
    final labels = await Future.wait(
      entries.map(
        (entry) => playbackEngineStatusLabel(entry.value, playbackPerformance),
      ),
    );
    if (!mounted) {
      return;
    }
    _setState(() {
      for (var index = 0; index < entries.length; index++) {
        playbackEngineStatusByPane[entries[index].key] = labels[index];
      }
      playbackEngineStatusByPane.removeWhere(
        (pane, _) => entries.every((entry) => entry.key != pane),
      );
    });
  }

  String _sourcesSignature() =>
      sources.map((item) => item.toJson().toString()).join('|');

  /// Dashboard refresh that used to gate channel loading. If it changes the
  /// source list, channels reload; otherwise nothing visible happens.
  Future<void> _refreshDashboardData(
    Future<void> remotePull,
    String before,
  ) async {
    try {
      await remotePull;
      if (!mounted) {
        return;
      }
      await _loadSources();
      if (!mounted) {
        return;
      }
      if (_sourcesSignature() != before && source != null) {
        await _loadChannels();
      }
    } catch (error, stack) {
      AppLog.warn(
        LogCategory.sync,
        'Background dashboard refresh failed',
        error: error,
        stackTrace: stack,
      );
    }
  }

  Future<void> _initialize() async {
    // Local data first: dashboard calls must not delay channel loading.
    final remotePull = _pullRemoteProfileSnapshot();
    playbackPerformance = await HomePreferences().playbackPerformance(
      widget.profileId,
    );
    await _loadLocalRecent();
    await _loadUiState();
    await _loadSources(refreshProviders: false);
    final quick = _quickStartChannel();
    if (quick != null) {
      // The channel was watched before, so its address is known: start it now
      // and let the full channel list and guide load behind the picture.
      unawaited(_quickOpen(quick));
    }
    unawaited(_refreshDashboardData(remotePull, _sourcesSignature()));
    if (source != null) {
      await _loadChannels();
      await _retryQuickStartWithFreshAddress();
      if (widget.openGuideOnStart && mounted && selected != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _showEpgGuide();
          }
        });
      }
    } else {
      _setState(() {
        loading = false;
        status = '';
        error =
            'Add a Live TV source (M3U or Xtream API) to begin. Select Manage Sources.';
      });
    }
  }

  LiveTvChannel? _quickChannel;
  bool _quickFailed = false;
  bool _quickRetried = false;

  /// The remembered channel as something playable, or null when the entry has
  /// no saved address or its source was removed.
  LiveTvChannel? _quickStartChannel() {
    final recent = widget.quickStart;
    if (recent == null || selected != null) {
      return null;
    }
    final url = recent.streamUrl?.trim() ?? '';
    if (url.isEmpty || !sources.any((item) => item.id == recent.sourceId)) {
      return null;
    }
    final id = recent.channelId.trim();
    return LiveTvChannel(
      title: recent.channelName,
      streamUrl: url,
      group: recent.group,
      logo: recent.logo,
      tvgId: id.startsWith('tvg:') ? id.substring(4) : null,
      sourceId: recent.sourceId,
      sourceName: recent.sourceName,
    );
  }

  Future<void> _quickOpen(LiveTvChannel channel) async {
    _quickChannel = channel;
    await _open(channel);
    _quickFailed = error.startsWith('Could not open');
    await _retryQuickStartWithFreshAddress();
  }

  /// Providers sometimes rotate a channel's address. If the remembered one
  /// failed and the loaded list has a different one for the same channel, use it.
  Future<void> _retryQuickStartWithFreshAddress() async {
    final quick = _quickChannel;
    if (quick == null || !_quickFailed || _quickRetried || !mounted) {
      return;
    }
    final fresh = _channelByKey(_channelKey(quick));
    if (fresh == null || fresh.streamUrl == quick.streamUrl) {
      return;
    }
    _quickRetried = true;
    await _open(fresh);
  }

  Future<void> _minimizeToPipAndGoHome() async {
    // A TV remote cannot reach the corner window, so on Android TV leaving the
    // player stops playback instead of leaving it running out of reach.
    if (AndroidTvPlatform.instance.isTv) {
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
      return;
    }
    final current = player;
    final currentVideo = video;
    final channel = selected;
    if (current == null || currentVideo == null || channel == null) {
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
      return;
    }
    watchdog?.cancel();
    watchdog = null;
    reconnectMessageClear?.cancel();
    reconnectMessageClear = null;
    osdHide?.cancel();
    osdHide = null;
    fullScreenControlsHide?.cancel();
    fullScreenControlsHide = null;
    playbackStatusTimer?.cancel();
    playbackStatusTimer = null;
    for (final subscription in subscriptions) {
      unawaited(subscription.cancel());
    }
    subscriptions.clear();
    player = null;
    video = null;
    reconnecting = false;
    reconnectAttempts = 0;
    lastReconnectAt = null;
    becameNotPlayingAt = null;
    lastProgressAt = null;
    lastPosition = Duration.zero;
    lastDuration = Duration.zero;
    isPlaying = false;
    await _disposeSecondaryPlayer();
    await _disposeTertiaryPlayer();
    await _disposeQuaternaryPlayer();
    await PipPlaybackController.instance.minimize(
      PipPlaybackSession(
        player: current,
        video: currentVideo,
        title: channel.title,
        subtitle: channel.sourceName,
        seekable: false,
        restoreReopens: true,
        restore: () => LiveTvScreen(
          profileId: widget.profileId,
          initialSourceId: channel.sourceId,
          initialChannelId: _channelKey(channel),
          initialChannelOptional: true,
        ),
        onClose: () async {
          WatchPartyService.instance.unregisterLocalPlayback(current);
          try {
            await current.dispose().timeout(const Duration(seconds: 8));
          } catch (_) {}
          if (mediaActive) {
            DeviceConnection.instance.setMediaActive(sessionKey, false);
            mediaActive = false;
          }
          ViewingSessions.instance.remove(timerSessionKey);
          ViewingSessions.instance.remove(secondaryTimerSessionKey);
          ViewingSessions.instance.remove('native-live-tv-tertiary');
          ViewingSessions.instance.remove('native-live-tv-quaternary');
          await _reportPlaybackState(channel, active: false);
        },
      ),
    );
    if (mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  List<String> _readStringList(dynamic raw) {
    if (raw is! List) {
      return const [];
    }
    return raw
        .map((item) => item.toString().trim())
        .where((item) => item.isNotEmpty)
        .toList();
  }

  Map<String, Set<String>> _readStringSetMap(dynamic raw) {
    if (raw is! Map) {
      return const {};
    }
    final values = <String, Set<String>>{};
    for (final entry in raw.entries) {
      final key = entry.key.toString().trim();
      if (key.isEmpty) {
        continue;
      }
      final items = _readStringList(entry.value).toSet();
      if (items.isNotEmpty) {
        values[key] = items;
      }
    }
    return values;
  }

  Future<void> _loadUiState() async {
    try {
      final uiState = await HomePreferences().liveTvUiState(widget.profileId);
      if (!mounted || uiState.isEmpty) {
        return;
      }
      final scopedSources = _readStringList(uiState['scopedSourceIds']);
      final selectedGroupsByScope = <String, String>{};
      final selectedRaw = uiState['selectedGroupByScope'];
      if (selectedRaw is Map) {
        for (final entry in selectedRaw.entries) {
          final key = entry.key.toString().trim();
          final value = entry.value.toString().trim();
          if (key.isNotEmpty && value.isNotEmpty) {
            selectedGroupsByScope[key] = value;
          }
        }
      }
      final recencyRaw = uiState['categoryRecencyBySource'];
      final recency = <String, List<String>>{};
      if (recencyRaw is Map) {
        for (final entry in recencyRaw.entries) {
          final key = entry.key.toString().trim();
          final values = _readStringList(entry.value);
          if (key.isNotEmpty && values.isNotEmpty) {
            recency[key] = values;
          }
        }
      }
      final scopedGroups = _readStringSetMap(uiState['scopedGroupsBySource']);
      final preferUs = uiState['preferUsChannelView'];
      final savedFilterMode = uiState['channelFilterMode']?.toString().trim();
      _setState(() {
        scopedSourceIds
          ..clear()
          ..addAll(scopedSources);
        scopedGroupsBySource
          ..clear()
          ..addAll(scopedGroups);
        categoryRecencyBySource
          ..clear()
          ..addAll(recency);
        selectedGroupByScope
          ..clear()
          ..addAll(selectedGroupsByScope);
        preferUsChannelView = preferUs is bool ? preferUs : preferUsChannelView;
        if (savedFilterMode == 'us') {
          filterMode = _ChannelFilterMode.us;
        } else if (savedFilterMode == 'favorites') {
          filterMode = _ChannelFilterMode.favorites;
        } else if (savedFilterMode == 'recent') {
          filterMode = _ChannelFilterMode.recent;
        } else {
          filterMode = _ChannelFilterMode.all;
        }
      });
    } catch (_) {}
  }

  Future<void> _saveUiState() async {
    final uiState = {
      'scopedSourceIds': scopedSourceIds.toList(),
      'scopedGroupsBySource': {
        for (final entry in scopedGroupsBySource.entries)
          entry.key: entry.value.toList(),
      },
      'categoryRecencyBySource': categoryRecencyBySource,
      'selectedGroupByScope': selectedGroupByScope,
      'preferUsChannelView': preferUsChannelView,
      'channelFilterMode': filterMode.name,
    };
    try {
      await HomePreferences().saveLiveTvUiState(widget.profileId, uiState);
    } catch (_) {}
  }

  Future<void> _pullRemoteProfileSnapshot() async {
    final connection = DeviceConnection.instance.connectionKey;
    if (connection.isEmpty || !DeviceConnection.instance.isConnected) {
      return;
    }
    try {
      final remote = await controlService.pullConfig(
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
    } catch (_) {}
  }

  Future<void> _loadLocalRecent() async {
    try {
      final recents = await HomePreferences().liveTvRecentChannels(
        widget.profileId,
      );
      if (!mounted) {
        return;
      }
      _setState(() {
        history = recents
            .map((item) => '${item.sourceId}|${item.channelId}')
            .toList();
      });
      _recomputeChannelViews();
    } catch (_) {}
  }

  Future<void> _loadSources({bool refreshProviders = true}) async {
    var next = await HomePreferences().liveTvSources(widget.profileId);
    next = await _reconcileManagedSources(
      next,
      refreshProviders: refreshProviders,
    );
    Set<String>? savedFavorites;
    try {
      savedFavorites = await channelFavoriteKeys(widget.profileId);
    } catch (e) {
      debugPrint('Saved channel favorites could not load: $e');
      _setState(
        () => syncStatus = 'Saved channel favorites could not load. $e',
      );
    }

    final sourceIds = next.map((item) => item.id).toSet();
    scopedSourceIds.removeWhere((id) => !sourceIds.contains(id));
    final obsoleteGroupKeys = scopedGroupsBySource.keys
        .where((id) => !sourceIds.contains(id))
        .toList();
    for (final key in obsoleteGroupKeys) {
      scopedGroupsBySource.remove(key);
    }
    if (!mounted) {
      return;
    }
    _setState(() {
      sources = next;
      if (savedFavorites != null) {
        favorites = savedFavorites;
      }
      if (sources.isEmpty) {
        source = null;
        allSourcesSelected = false;
      } else {
        final requested = widget.initialSourceId;
        source = next.firstWhere(
          (item) => item.id == requested || item.id == source?.id,
          orElse: () => next.first,
        );
        allSourcesSelected = requested == null || requested.trim().isEmpty;
      }
      selectedGroup = selectedGroupByScope[_sourceId()] ?? 'All';
    });
  }

  Future<List<LiveTvSource>> _reconcileManagedSources(
    List<LiveTvSource> current, {
    bool refreshProviders = true,
  }) async {
    if (current.isEmpty) {
      return current;
    }
    final prefs = HomePreferences();
    LiveTvProviderCatalog? catalog;
    LiveTvProviderCatalog? previousCatalog;
    try {
      final cached = await prefs.liveTvProviderCatalog(widget.profileId);
      if (cached != null) {
        catalog = LiveTvProviderCatalog.fromJson(cached);
        previousCatalog = catalog;
      }
    } catch (_) {}
    final connection = DeviceConnection.instance.connectionKey;
    if (refreshProviders &&
        connection.isNotEmpty &&
        DeviceConnection.instance.isConnected) {
      try {
        final remote = await controlService.pullProviderCatalog(
          expectedConnection: connection,
        );
        catalog = remote;
        await prefs.saveLiveTvProviderCatalog(widget.profileId, {
          'revision': remote.revision,
          'providers': remote.providers
              .map(
                (item) => {
                  'id': item.id,
                  'name': item.name,
                  'type': item.type,
                  'enabled': item.enabled,
                  'order': item.order,
                  'hosts': item.hosts,
                  'templates': item.templates,
                  'defaults': item.defaults,
                },
              )
              .toList(),
        });
      } catch (_) {}
    }
    if (catalog == null || catalog.providers.isEmpty) {
      return current;
    }
    final providerById = {
      for (final provider in catalog.providers) provider.id: provider,
    };
    var changed = false;
    final updated = <LiveTvSource>[];
    for (final source in current) {
      if (!source.managed || source.providerId == null) {
        updated.add(source);
        continue;
      }
      final provider = providerById[source.providerId!];
      if (provider == null) {
        updated.add(source);
        continue;
      }
      try {
        LiveTvProviderDefinition? previousProvider;
        if (previousCatalog?.revision == source.providerRevision) {
          for (final candidate in previousCatalog!.providers) {
            if (candidate.id == source.providerId) {
              previousProvider = candidate;
              break;
            }
          }
        }

        final next = reconcileManagedProviderSource(
          source: source,
          provider: provider,
          providerRevision: catalog.revision,
          previousProvider: previousProvider,
        );
        if (next.toJson().toString() != source.toJson().toString()) {
          changed = true;
        }
        updated.add(next);
      } catch (_) {
        updated.add(source);
      }
    }
    if (changed) {
      await prefs.saveLiveTvSources(widget.profileId, updated);
    }
    return updated;
  }

  Future<void> _saveSources(List<LiveTvSource> values) async {
    await HomePreferences().saveLiveTvSources(widget.profileId, values);
    await _loadSources();
    await _pushRemoteConfig();
  }

  Future<void> _pushRemoteConfig() async {
    final connection = DeviceConnection.instance.connectionKey;
    if (connection.isEmpty || !DeviceConnection.instance.isConnected) {
      return;
    }
    try {
      await controlService.pushConfig(
        expectedConnection: connection,
        profileId: widget.profileId,
        sources: sources,
        tmdbApiKey: await HomePreferences().tmdbApiKey(widget.profileId),
        profileState: await HomePreferences().liveTvProfileSyncState(
          widget.profileId,
        ),
      );
    } catch (_) {}
  }

  Future<void> _scheduleProfileSync() async {
    await _saveUiState();
    profileSyncDebounce?.cancel();
    profileSyncDebounce = Timer(const Duration(milliseconds: 900), () {
      unawaited(_pushRemoteConfig());
    });
  }

  LiveTvSource? _sourceForChannel(LiveTvChannel channel) {
    if (sources.isEmpty) {
      return null;
    }
    return sources.firstWhere(
      (item) => item.id == channel.sourceId,
      orElse: () => source ?? sources.first,
    );
  }

  Future<void> _reportPlaybackState(
    LiveTvChannel channel, {
    required bool active,
  }) async {
    final connection = DeviceConnection.instance.connectionKey;
    if (connection.isEmpty || !DeviceConnection.instance.isConnected) {
      return;
    }
    final selectedSource = _sourceForChannel(channel);
    if (selectedSource == null) {
      return;
    }
    try {
      await controlService.reportPlayback(
        expectedConnection: connection,
        profileId: widget.profileId,
        sourceId: selectedSource.id,
        sourceName: selectedSource.name,
        mediaType: 'channel',
        mediaId: _channelToken(channel),
        title: channel.title,
        active: active,
      );
    } catch (_) {}
  }

  Future<void> _loadChannels() async {
    if (sources.isEmpty) {
      return;
    }
    final generation = ++_channelLoadGeneration;
    final selectedSource = source ?? sources.first;
    final activeSources = allSourcesSelected
        ? List<LiveTvSource>.from(
            scopedSourceIds.isEmpty
                ? sources
                : sources.where((item) => scopedSourceIds.contains(item.id)),
          )
        : <LiveTvSource>[selectedSource];
    if (activeSources.isEmpty) {
      if (!mounted ||
          !liveTvGenerationMatches(generation, _channelLoadGeneration)) {
        return;
      }
      _setState(() {
        channels = [];
        visibleChannels = const [];
        groupOptions = const ['All'];
        loading = false;
        status = 'No sources selected in Channel Scope.';
        error = '';
      });
      return;
    }
    // The last list for each source, if there is one: shown at once while the
    // providers are asked for fresh ones.
    List<LiveTvChannel> mapChannels(
      LiveTvSource activeSource,
      List<LiveTvChannel> raw,
    ) {
      final allowedGroups = scopedGroupsBySource[activeSource.id];
      return [
        for (final channel in raw)
          if (allowedGroups == null ||
              allowedGroups.isEmpty ||
              ((channel.group?.trim() ?? '').isNotEmpty &&
                  allowedGroups.contains(channel.group!.trim())))
            LiveTvChannel(
              title: channel.title,
              streamUrl: channel.streamUrl,
              group: channel.group,
              logo: channel.logo,
              tvgId: channel.tvgId,
              streamId: channel.streamId,
              sourceId: activeSource.id,
              sourceName: activeSource.name,
            ),
      ];
    }

    final savedLists = List<List<LiveTvChannel>>.filled(
      activeSources.length,
      const <LiveTvChannel>[],
    );
    try {
      final reads = await Future.wait([
        for (final item in activeSources) channelCache.read(item),
      ]);
      for (var i = 0; i < reads.length; i++) {
        final entry = reads[i];
        if (entry != null) {
          savedLists[i] = mapChannels(activeSources[i], entry.channels);
        }
      }
    } catch (_) {}
    if (!mounted || !liveTvGenerationMatches(generation, _channelLoadGeneration)) {
      return;
    }
    final savedMerged = [for (final part in savedLists) ...part];
    final showingSaved = savedMerged.isNotEmpty;
    _setState(() {
      loading = !showingSaved;
      error = '';
      status = showingSaved
          ? 'Showing saved channels · checking for updates...'
          : allSourcesSelected
          ? 'Loading ${activeSources.length} source(s): ${activeSources.take(3).map((item) => item.name).join(', ')}${activeSources.length > 3 ? '…' : ''}'
          : 'Loading channels from ${selectedSource.name}...';
      channels = savedMerged;
      if (!showingSaved) {
        visibleChannels = const [];
        groupOptions = const ['All'];
        duplicateChannelTitles = const {};
      }
      epgErrorBySource.clear();
      _invalidateProgramCaches();
      xtreamEpgFallback.clear();
      xtreamEpgRequests.clear();
      final validSourceIds = sources.map((item) => item.id).toSet();
      final staleIds = epgBySource.keys
          .where((id) => !validSourceIds.contains(id))
          .toList();
      for (final id in staleIds) {
        epgBySource.remove(id);
      }
      epg = source == null ? null : epgBySource[source!.id];
      selectedGroup = selectedGroupByScope[_sourceId()] ?? 'All';
    });
    if (showingSaved) {
      _recomputeChannelViews();
      unawaited(_loadEpg());
    }
    try {
      var completed = 0;
      var mergedCount = 0;
      var failed = 0;
      final total = activeSources.length;
      final bySource = List<List<LiveTvChannel>>.of(savedLists);
      List<LiveTvChannel> mergeInSourceOrder() => [
        for (final part in bySource) ...part,
      ];
      Future<void> loadOne(int index) async {
        final activeSource = activeSources[index];
        try {
          final loaded = await service
              .loadFromSource(activeSource)
              .timeout(const Duration(seconds: 25));
          if (!mounted ||
              !liveTvGenerationMatches(generation, _channelLoadGeneration)) {
            return;
          }
          final mapped = mapChannels(activeSource, loaded.channels);
          unawaited(channelCache.save(activeSource, loaded.channels));
          completed++;
          bySource[index] = mapped;
          mergedCount += mapped.length;
          _setState(() {
            channels = mergeInSourceOrder();
            loading = !showingSaved && completed < total;
            status =
                'Loaded $completed/$total sources · $mergedCount channels so far';
          });
          _recomputeChannelViews();
        } catch (error, stack) {
          completed++;
          failed++;
          AppLog.error(
            LogCategory.playback,
            'Failed to load source ${activeSource.name}',
            error: error,
            stackTrace: stack,
          );
          if (!mounted ||
              !liveTvGenerationMatches(generation, _channelLoadGeneration)) {
            return;
          }
          _setState(() {
            status =
                'Loaded $completed/$total sources · $mergedCount channels so far';
          });
        }
      }

      // Up to three providers at once: one slow source no longer holds the
      // others back, and the device is not flooded with every playlist.
      await runBounded(total, 3, loadOne);
      if (!mounted ||
          !liveTvGenerationMatches(generation, _channelLoadGeneration)) {
        return;
      }
      final merged = mergeInSourceOrder();
      _setState(() {
        channels = List<LiveTvChannel>.from(merged);
        loading = false;
        status = failed == 0
            ? 'Loaded ${merged.length} channels'
            : 'Loaded ${merged.length} channels ($failed source${failed == 1 ? '' : 's'} failed)';
      });
      _recomputeChannelViews();
      unawaited(_loadEpg());
      unawaited(_loadSyncState());
      LiveTvChannel? toOpen;
      final requested = widget.initialChannelId;
      if (requested != null &&
          requested.trim().isNotEmpty &&
          widget.initialChannelOptional) {
        toOpen = _channelByKey(requested.trim());
      } else if (requested != null && requested.trim().isNotEmpty) {
        final requestedSource = widget.initialSourceId;
        if (requestedSource != null &&
            !sources.any((s) => s.id == requestedSource)) {
          throw StateError(
            'The saved channel source is unavailable. Reconnect it in Manage Sources.',
          );
        }
        toOpen = _channelByKey(requested.trim());
        if (toOpen == null ||
            (requestedSource != null && toOpen.sourceId != requestedSource)) {
          throw StateError(
            'This saved channel is no longer available from its source.',
          );
        }
      }
      final game = widget.sportsGame;
      if (game != null && !_sportsGameHandled) {
        _sportsGameHandled = true;
        final picked = await _channelForGame(game, autoOpenSingle: false);
        if (picked != null) toOpen = picked;
      }
      toOpen ??= history.isNotEmpty ? _channelByKey(history.first) : null;
      toOpen ??= visibleChannels.isNotEmpty ? visibleChannels.first : null;
      if (toOpen != null && selected == null && !splitScreen) {
        await _open(toOpen);
      }
    } catch (e) {
      if (!mounted || generation != _channelLoadGeneration) {
        return;
      }
      _setState(() {
        loading = false;
        epg = null;
        epgBySource.clear();
        error = e
            .toString()
            .replaceFirst('Bad state: ', '')
            .replaceFirst('FormatException: ', '');
      });
    }
  }

  Future<void> _loadEpg() async {
    final generation = ++_epgLoadGeneration;
    final selectedSource =
        source ?? (sources.isNotEmpty ? sources.first : null);
    if (selectedSource == null || sources.isEmpty) {
      if (mounted && liveTvGenerationMatches(generation, _epgLoadGeneration)) {
        _setState(() => epg = null);
      }
      return;
    }
    final currentSource = selectedSource;
    unawaited(_prefetchVisibleXtreamGuide(generation));
    final sourceIds = <String>[currentSource.id];
    if (allSourcesSelected) {
      for (final id in visibleChannels.map((item) => item.sourceId)) {
        if (id == null || id.isEmpty) {
          continue;
        }
        if (!sourceIds.contains(id)) {
          sourceIds.add(id);
        }
        if (sourceIds.length >= 4) {
          break;
        }
      }
    }
    for (final sourceId in sourceIds) {
      await _ensureEpgForSource(sourceId);
      if (!mounted ||
          !liveTvGenerationMatches(generation, _epgLoadGeneration)) {
        return;
      }
      _recomputeChannelViews();
    }
    if (!mounted || !liveTvGenerationMatches(generation, _epgLoadGeneration)) {
      return;
    }
    _setState(() {
      epg = epgBySource[currentSource.id];
    });
  }

  String? _epgUrlForSource(LiveTvSource item) {
    String? epgUrl = item.epgUrl?.trim();
    if ((epgUrl == null || epgUrl.isEmpty) && item.isXtream) {
      final server = item.serverUrl?.trim() ?? '';
      final username = item.username?.trim() ?? '';
      final password = item.password?.trim() ?? '';
      if (server.isNotEmpty && username.isNotEmpty && password.isNotEmpty) {
        final parsed = Uri.tryParse(server);
        if (parsed != null && parsed.isAbsolute) {
          epgUrl = parsed
              .replace(
                path: '/xmltv.php',
                queryParameters: {'username': username, 'password': password},
              )
              .toString();
        }
      }
    }
    return epgUrl == null || epgUrl.isEmpty ? null : epgUrl;
  }

  Future<LiveTvEpg?> _ensureEpgForSource(String sourceId) async {
    final cached = epgBySource[sourceId];
    if (cached != null) {
      return cached;
    }
    if (epgLoadingSourceIds.contains(sourceId)) {
      return null;
    }
    final sourceItem = sources.where((item) => item.id == sourceId).toList();
    if (sourceItem.isEmpty) {
      return null;
    }
    final epgUrl = _epgUrlForSource(sourceItem.first);
    if (epgUrl == null) {
      return null;
    }
    final remembered = LiveTvEpgMemory.get(sourceItem.first);
    if (remembered != null) {
      epgBySource[sourceId] = remembered;
      epgErrorBySource.remove(sourceId);
      _invalidateProgramCaches();
      if (mounted && source?.id == sourceId) {
        _setState(() => epg = remembered);
      }
      return remembered;
    }
    epgLoadingSourceIds.add(sourceId);
    try {
      // Full Xtream guides are large and slow to generate; the per-channel
      // guide covers the screen meanwhile, so allow time for the full one.
      final loaded = await epgService
          .loadFromUrl(epgUrl)
          .timeout(const Duration(seconds: 90));
      epgBySource[sourceId] = loaded;
      LiveTvEpgMemory.put(sourceItem.first, loaded);
      epgErrorBySource.remove(sourceId);
      _invalidateProgramCaches();
      if (mounted && source?.id == sourceId) {
        _setState(() => epg = loaded);
      }
      return loaded;
    } catch (error) {
      epgErrorBySource[sourceId] = error.toString().replaceFirst(
        'Bad state: ',
        '',
      );
      return null;
    } finally {
      epgLoadingSourceIds.remove(sourceId);
    }
  }

  Future<void> _loadSyncState() async {
    if (allSourcesSelected) {
      return;
    }
    final connection = DeviceConnection.instance.connectionKey;
    if (connection.isEmpty ||
        !DeviceConnection.instance.isConnected ||
        source == null) {
      return;
    }
    syncing = true;
    _setState(() => syncStatus = 'Syncing favorites...');
    try {
      final activeSources = allSourcesSelected
          ? sources
          : <LiveTvSource>[source!];
      final historyKeys = <String>[];
      var unavailable = 0;
      for (final activeSource in activeSources) {
        final snapshot = await syncService.load(
          expectedConnection: connection,
          profileId: widget.profileId,
          sourceId: activeSource.id,
        );
        if (!mounted) return;
        historyKeys.addAll(snapshot.history);
        final library = await GlobalPlaylistStore().load(widget.profileId);
        for (final key in snapshot.favorites) {
          final matches = channels.where(
            (channel) =>
                channel.sourceId == activeSource.id &&
                (_channelKey(channel) == key || _channelToken(channel) == key),
          );
          if (matches.isEmpty) {
            unavailable++;
            continue;
          }
          final saved = vodHubItem(_channelLibraryItem(matches.first));
          if (!library.favorites.containsKey(saved.key)) {
            await PlaylistHubRepository().setFavorite(
              widget.profileId,
              saved,
              true,
            );
          }
        }
      }
      final savedFavorites = await channelFavoriteKeys(widget.profileId);
      if (!mounted || source == null) {
        return;
      }
      _setState(() {
        favorites = savedFavorites;
        history = [
          ...historyKeys,
          ...history.where((value) => !historyKeys.contains(value)),
        ].take(50).toList();
        syncStatus = unavailable == 0
            ? ''
            : '$unavailable saved channels are unavailable from their sources.';
      });
      _recomputeChannelViews();
    } catch (_) {
      if (mounted) {
        _setState(() => syncStatus = 'Favorites sync unavailable (offline).');
      }
    } finally {
      syncing = false;
    }
  }

  Future<void> _ensurePlayer() async {
    if (player != null && video != null) {
      return;
    }
    MediaKit.ensureInitialized();
    final created = await _createConfiguredPlayer();
    _ensurePlaybackStatusPolling();
    final controller = VideoController(
        created,
        configuration: videoControllerConfigurationFor(playbackPerformance),
      );
    subscriptions.add(
      created.stream.duration.listen((value) {
        lastDuration = value;
      }),
    );
    subscriptions.add(
      created.stream.position.listen((value) {
        if (value != lastPosition) {
          lastPosition = value;
          lastProgressAt = DateTime.now();
        }
      }),
    );
    subscriptions.add(
      created.stream.playing.listen((value) {
        isPlaying = value;
        if (value) {
          becameNotPlayingAt = null;
          lastProgressAt = DateTime.now();
        } else {
          becameNotPlayingAt ??= DateTime.now();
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
      }),
    );
    subscriptions.add(
      created.stream.error.listen((message) {
        // Same rules as the movie player: only a real failure reconnects.
        // Reconnecting on the browser's "play() was interrupted" notice (which
        // our own reload causes) made every reconnect trigger the next one.
        if (kIsWeb) {
          switch (classifyWebPlayError(message)) {
            case WebPlayError.interrupted:
              return;
            case WebPlayError.needsUserGesture:
              _setState(() {
                status = 'Press play to start.';
                error = '';
              });
              return;
            case WebPlayError.failure:
              break;
          }
        } else {
          switch (classifyNativePlayError(message)) {
            case NativePlayError.harmless:
            // The stall watchdog reconnects if playback really stops.
            case NativePlayError.transient:
              return;
            case NativePlayError.fatal:
              break;
          }
        }
        _setState(() {
          status = 'Stream interrupted. Recovering...';
          error = '';
        });
        unawaited(_reconnect('The stream reported an error.'));
      }),
    );
    // A live stream never ends on its own: "completed" means the connection
    // dropped (common on cellular). Reconnect right away instead of waiting
    // for the watchdog.
    subscriptions.add(
      created.stream.completed.listen((done) {
        final openedAt = lastOpenAt;
        if (!done ||
            opening ||
            reconnecting ||
            (openedAt != null &&
                DateTime.now().difference(openedAt) <
                    const Duration(seconds: 2))) {
          return;
        }
        _setState(() {
          status = 'Connection dropped. Reconnecting...';
          error = '';
        });
        unawaited(_reconnect('The stream connection ended.'));
      }),
    );
    player = created;
    video = controller;
    if (!mediaActive) {
      DeviceConnection.instance.setMediaActive(sessionKey, true);
      mediaActive = true;
    }
    ViewingSessions.instance.register(timerSessionKey, () async {
      await _disposePlayer();
    });
    watchdog ??= Timer.periodic(const Duration(seconds: 3), (_) {
      unawaited(_verifyPlaybackHealth());
    });
  }

  Future<void> _emitBufferingStartTelemetry() async {
    if (bufferingStartedAtUtc != null) {
      return;
    }
    final channel = selected;
    bufferingStartedAtUtc = DateTime.now().toUtc();
    bufferingEpisodes += 1;
    AppLog.event(
      'live_tv.buffer.start',
      props: {
        'title': channel?.title ?? 'Unknown channel',
        'sourceId': source?.id ?? '',
        'channelId': channel == null ? '' : _channelKey(channel),
        'positionMs': lastPosition.inMilliseconds,
        'reconnectAttempts': reconnectAttempts,
      },
    );
  }

  void _finishBufferingTelemetry({bool aborted = false}) {
    final started = bufferingStartedAtUtc;
    if (started == null) {
      return;
    }
    bufferingStartedAtUtc = null;
    final channel = selected;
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
        'title': channel?.title ?? 'Unknown channel',
        'sourceId': source?.id ?? '',
        'channelId': channel == null ? '' : _channelKey(channel),
        'positionMs': lastPosition.inMilliseconds,
        'bufferedMs': bufferedMs,
        'aborted': aborted,
        'reconnectAttempts': reconnectAttempts,
      },
    );
    if (bufferedMs >= 4000) {
      AppLog.warn(
        LogCategory.playback,
        'Live TV buffering spike',
        details: {
          'title': channel?.title ?? 'Unknown channel',
          'bufferedMs': bufferedMs,
          'sourceId': source?.id ?? '',
          'channelId': channel == null ? '' : _channelKey(channel),
          'positionMs': lastPosition.inMilliseconds,
        },
      );
    }
  }

  Future<void> _disposePlayer() async {
    _finishBufferingTelemetry(aborted: true);
    diagnostics?.close('closed');
    diagnostics = null;
    healthyReset?.cancel();
    healthyReset = null;
    watchdog?.cancel();
    watchdog = null;
    reconnectMessageClear?.cancel();
    reconnectMessageClear = null;
    for (final subscription in subscriptions) {
      try {
        await subscription.cancel().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    subscriptions.clear();
    final current = player;
    if (current != null) {
      WatchPartyService.instance.unregisterLocalPlayback(current);
    }
    player = null;
    video = null;
    reconnecting = false;
    reconnectAttempts = 0;
    lastReconnectAt = null;
    becameNotPlayingAt = null;
    lastProgressAt = null;
    lastPosition = Duration.zero;
    lastDuration = Duration.zero;
    isPlaying = false;
    if (current != null) {
      try {
        await current.dispose().timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
    if (mediaActive) {
      DeviceConnection.instance.setMediaActive(sessionKey, false);
      mediaActive = false;
    }
  }

  Future<void> _ensureSecondaryPlayer() async {
    if (secondaryPlayer != null && secondaryVideo != null) {
      return;
    }
    MediaKit.ensureInitialized();
    final created = await _createConfiguredPlayer();
    _ensurePlaybackStatusPolling();
    final controller = VideoController(
        created,
        configuration: videoControllerConfigurationFor(playbackPerformance),
      );
    secondaryPlayer = created;
    secondaryVideo = controller;
    try {
      await created.setVolume(0);
    } catch (_) {}
    ViewingSessions.instance.register(secondaryTimerSessionKey, () async {
      await _disposeSecondaryPlayer();
    });
  }

  Future<void> _ensureTertiaryPlayer() async {
    if (tertiaryPlayer != null && tertiaryVideo != null) {
      return;
    }
    MediaKit.ensureInitialized();
    final created = await _createConfiguredPlayer();
    _ensurePlaybackStatusPolling();
    final controller = VideoController(
        created,
        configuration: videoControllerConfigurationFor(playbackPerformance),
      );
    tertiaryPlayer = created;
    tertiaryVideo = controller;
    try {
      await created.setVolume(0);
    } catch (_) {}
    ViewingSessions.instance.register('native-live-tv-tertiary', () async {
      await _disposeTertiaryPlayer();
    });
  }

  Future<void> _ensureQuaternaryPlayer() async {
    if (quaternaryPlayer != null && quaternaryVideo != null) {
      return;
    }
    MediaKit.ensureInitialized();
    final created = await _createConfiguredPlayer();
    _ensurePlaybackStatusPolling();
    final controller = VideoController(
        created,
        configuration: videoControllerConfigurationFor(playbackPerformance),
      );
    quaternaryPlayer = created;
    quaternaryVideo = controller;
    try {
      await created.setVolume(0);
    } catch (_) {}
    ViewingSessions.instance.register('native-live-tv-quaternary', () async {
      await _disposeQuaternaryPlayer();
    });
  }

  Future<void> _disposeSecondaryPlayer() async {
    final current = secondaryPlayer;
    secondaryPlayer = null;
    secondaryVideo = null;
    selectedSecondary = null;
    openingSecondary = false;
    if (current != null) {
      try {
        await current.dispose().timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
  }

  Future<void> _disposeTertiaryPlayer() async {
    final current = tertiaryPlayer;
    tertiaryPlayer = null;
    tertiaryVideo = null;
    selectedTertiary = null;
    openingTertiary = false;
    if (current != null) {
      try {
        await current.dispose().timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
  }

  Future<void> _disposeQuaternaryPlayer() async {
    final current = quaternaryPlayer;
    quaternaryPlayer = null;
    quaternaryVideo = null;
    selectedQuaternary = null;
    openingQuaternary = false;
    if (current != null) {
      try {
        await current.dispose().timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
  }

  Future<void> _setFocusedPane(int pane) async {
    focusedPane = pane.clamp(0, screenCount - 1);
    try {
      await player?.setVolume(focusedPane == 0 ? 100 : 0);
    } catch (_) {}
    try {
      await secondaryPlayer?.setVolume(focusedPane == 1 ? 100 : 0);
    } catch (_) {}
    try {
      await tertiaryPlayer?.setVolume(focusedPane == 2 ? 100 : 0);
    } catch (_) {}
    try {
      await quaternaryPlayer?.setVolume(focusedPane == 3 ? 100 : 0);
    } catch (_) {}
    final focusedChannel = _channelForPane(focusedPane);
    if (focusedChannel != null) {
      status =
          'Focused ${_paneLabel(focusedPane)} · ${focusedChannel.title} · ${_sourceTag(focusedChannel)}';
    }
    _setState(() {});
  }

  Future<void> _open(LiveTvChannel channel) async {
    await _openOnPane(0, channel);
  }

  bool _isLatestOpenRequest(int pane, int requestId) =>
      _openRequestByPane[pane] == requestId;

  Future<void> _openOnPane(int pane, LiveTvChannel channel) async {
    final requestId = ++_openRequestCounter;
    _openRequestByPane[pane] = requestId;
    if (_openingForPane(pane)) {
      _pendingOpenByPane[pane] = channel;
      _setState(() {
        if (pane == 0) {
          selected = channel;
        } else if (pane == 1) {
          selectedSecondary = channel;
        } else if (pane == 2) {
          selectedTertiary = channel;
        } else {
          selectedQuaternary = channel;
        }
        status =
            'Queued ${channel.title} on ${_paneLabel(pane)} while current switch finishes.';
      });
      return;
    }
    _pendingOpenByPane.remove(pane);
    final paneName = _paneLabel(pane);
    final startedAt = DateTime.now();
    _setState(() {
      if (pane == 0) {
        opening = true;
        selected = channel;
      } else if (pane == 1) {
        openingSecondary = true;
        selectedSecondary = channel;
      } else if (pane == 2) {
        openingTertiary = true;
        selectedTertiary = channel;
      } else {
        openingQuaternary = true;
        selectedQuaternary = channel;
      }
      error = '';
      status = 'Opening ${channel.title} on $paneName...';
    });
    try {
      if (pane == 0) {
        await _ensurePlayer();
      } else if (pane == 1) {
        await _ensureSecondaryPlayer();
      } else if (pane == 2) {
        await _ensureTertiaryPlayer();
      } else {
        await _ensureQuaternaryPlayer();
      }
      final current = _playerForPane(pane);
      if (current == null) {
        throw StateError('Live TV pane player is unavailable.');
      }
      final mediaUrl = WebProxy.instance.media(channel.streamUrl);
      if (pane == 0) {
        userPaused = false;
        diagnostics?.close('switched channel');
        diagnostics = PlaybackDiagnostics.attach(
          current,
          kind: 'live',
          title: channel.title,
          url: mediaUrl,
          sourceId: channel.sourceId ?? '',
        );
        lastOpenAt = DateTime.now();
      }
      await current
          .open(Media(mediaUrl), play: true)
          .timeout(const Duration(seconds: 20));
      if (!_isLatestOpenRequest(pane, requestId)) {
        return;
      }
      if (pane == 0) {
        lastProgressAt = DateTime.now();
        becameNotPlayingAt = null;
        lastPosition = Duration.zero;
        reconnectAttempts = 0;
        WatchPartyService.instance.registerLocalPlayback(
          current,
          WatchPartyMedia(
            kind: 'live',
            title: channel.title,
            subtitle: channel.sourceName ?? channel.group,
            posterUrl: channel.logo,
            live: true,
            upstreamUrl: channel.streamUrl,
          ),
        );
      }
      await _setFocusedPane(pane);
      _setState(
        () => status =
            'Now playing ${channel.title} · ${_sourceTag(channel)} on $paneName',
      );
      AppLog.event(
        'live_tv.open.success',
        props: {
          'pane': paneName,
          'title': channel.title,
          'sourceId': channel.sourceId ?? '',
          'elapsedMs': DateTime.now().difference(startedAt).inMilliseconds,
          'queuedSwitchReplaced': _pendingOpenByPane.containsKey(pane),
        },
      );
      if (channel.sourceId != null) {
        unawaited(_ensureEpgForSource(channel.sourceId!));
      }
      unawaited(_loadXtreamFallbackEpg(channel));
      _showOsd();
      unawaited(_appendHistory(channel));
      unawaited(_reportPlaybackState(channel, active: true));
    } catch (e) {
      if (!_isLatestOpenRequest(pane, requestId)) {
        return;
      }
      _setState(() {
        error =
            'Could not open ${channel.title} on $paneName. ${e.toString().replaceFirst('Bad state: ', '')}';
      });
      AppLog.warn(
        LogCategory.playback,
        'Live TV channel switch failed',
        details: {
          'pane': paneName,
          'title': channel.title,
          'sourceId': channel.sourceId ?? '',
          'elapsedMs': DateTime.now().difference(startedAt).inMilliseconds,
          'error': e.toString(),
        },
      );
    } finally {
      if (_isLatestOpenRequest(pane, requestId)) {
        _openRequestByPane.remove(pane);
      }
      _setState(() {
        if (pane == 0) {
          opening = false;
        } else if (pane == 1) {
          openingSecondary = false;
        } else if (pane == 2) {
          openingTertiary = false;
        } else {
          openingQuaternary = false;
        }
      });
      final queued = _pendingOpenByPane.remove(pane);
      if (queued != null && _channelKey(queued) != _channelKey(channel)) {
        await _openOnPane(pane, queued);
      }
    }
  }

  Future<void> _openFocusedPane(LiveTvChannel channel) async {
    await _openOnPane(splitScreen ? focusedPane : 0, channel);
  }

  Future<void> _zapChannel(int direction, {bool secondary = false}) async {
    if (visibleChannels.isEmpty) {
      return;
    }
    final current = secondary ? _channelForPane(focusedPane) : selected;
    var index = visibleChannels.indexOf(current ?? visibleChannels.first);
    if (index < 0) {
      index = 0;
    }
    final nextIndex = (index + direction).clamp(0, visibleChannels.length - 1);
    if (nextIndex == index) {
      return;
    }
    if (secondary) {
      await _openOnPane(focusedPane, visibleChannels[nextIndex]);
    } else {
      await _open(visibleChannels[nextIndex]);
    }
  }

  Future<void> _appendHistory(LiveTvChannel channel) async {
    final key = _channelKey(channel);
    final selectedSource = sources.firstWhere(
      (item) => item.id == channel.sourceId,
      orElse: () => source ?? sources.first,
    );
    history = [
      key,
      ...history.where((value) => value != key),
    ].take(50).toList();
    _recomputeChannelViews();
    try {
      await HomePreferences().upsertLiveTvRecentChannel(
        widget.profileId,
        LiveTvRecentChannel(
          sourceId: selectedSource.id,
          sourceName: selectedSource.name,
          channelId: _channelToken(channel),
          channelName: channel.title,
          watchedAtUtc: DateTime.now().toUtc(),
          streamUrl: channel.streamUrl,
          logo: channel.logo,
          group: channel.group,
        ),
      );
    } catch (_) {}
    unawaited(_scheduleProfileSync());
    final connection = DeviceConnection.instance.connectionKey;
    if (connection.isEmpty ||
        !DeviceConnection.instance.isConnected ||
        allSourcesSelected) {
      return;
    }
    try {
      await syncService.appendHistory(
        expectedConnection: connection,
        profileId: widget.profileId,
        sourceId: selectedSource.id,
        channelId: _channelToken(channel),
        channelName: channel.title,
      );
    } catch (_) {}
  }

  LiveTvLibraryItem _channelLibraryItem(LiveTvChannel channel) =>
      LiveTvLibraryItem(
        sourceId: channel.sourceId ?? source!.id,
        sourceName: channel.sourceName ?? source?.name ?? 'Live TV',
        mediaType: 'channel',
        mediaId: _channelToken(channel),
        title: channel.title,
        posterUrl: channel.logo,
        streamUrl: channel.streamUrl,
      );

  Future<void> _toggleFavorite(LiveTvChannel channel) async {
    final key = _channelKey(channel);
    final next = Set<String>.from(favorites);
    if (!next.remove(key)) {
      next.add(key);
    }
    try {
      await PlaylistHubRepository().setFavorite(
        widget.profileId,
        vodHubItem(_channelLibraryItem(channel)),
        next.contains(key),
      );
    } catch (e) {
      _setState(() => error = 'Could not save your channel favorite. $e');
      return;
    }
    if (!mounted) return;
    favorites = next;
    _recomputeChannelViews();
    final connection = DeviceConnection.instance.connectionKey;
    if (connection.isEmpty || !DeviceConnection.instance.isConnected) {
      return;
    }
    final selectedSource = sources.firstWhere(
      (item) => item.id == channel.sourceId,
      orElse: () => source ?? sources.first,
    );
    try {
      await syncService.syncFavorites(
        expectedConnection: connection,
        profileId: widget.profileId,
        sourceId: selectedSource.id,
        favorites: next
            .where((key) => key.startsWith('${selectedSource.id}|'))
            .toSet(),
      );
      await controlService.pushConfig(
        expectedConnection: connection,
        profileId: widget.profileId,
        sources: await HomePreferences().liveTvSources(widget.profileId),
        tmdbApiKey: await HomePreferences().tmdbApiKey(widget.profileId),
        profileState: await HomePreferences().liveTvProfileSyncState(
          widget.profileId,
        ),
      );
      if (mounted) {
        _setState(() => syncStatus = '');
      }
    } catch (_) {
      if (mounted) {
        _setState(() => syncStatus = 'Favorites will sync when connected.');
      }
    }
  }

  Future<void> _reconnect(String reason) async {
    final channel = selected;
    if (channel == null ||
        opening ||
        reconnecting ||
        _pendingOpenByPane.containsKey(0) ||
        !mounted) {
      return;
    }
    if (reconnectAttempts >= 6) {
      diagnostics?.note('reconnect gave up', {'attempts': reconnectAttempts});
      _setState(() {
        error =
            'The connection keeps dropping. Check your signal, then open the channel again.';
        status = 'Reconnect paused';
      });
      return;
    }
    reconnecting = true;
    reconnectAttempts++;
    lastReconnectAt = DateTime.now();
    healthyReset?.cancel();
    diagnostics?.noteReconnect(reason, reconnectAttempts);
    // Quick first retry, then back off a little: a 1-stream provider needs
    // a moment to notice the old connection is gone.
    const backoff = [0, 1, 2, 4, 8, 8];
    final wait = backoff[(reconnectAttempts - 1).clamp(0, backoff.length - 1)];
    if (wait > 0) {
      await Future<void>.delayed(Duration(seconds: wait));
      if (!mounted || selected != channel) {
        reconnecting = false;
        return;
      }
    }
    _setState(() {
      status = 'Reconnecting ${channel.title} ($reconnectAttempts)... $reason';
      error = '';
    });
    try {
      final current = player;
      if (current == null) {
        return;
      }
      lastOpenAt = DateTime.now();
      await current
          .open(Media(WebProxy.instance.media(channel.streamUrl)), play: true)
          .timeout(const Duration(seconds: 20));
      if (!mounted ||
          selected != channel ||
          _pendingOpenByPane.containsKey(0)) {
        return;
      }
      lastProgressAt = DateTime.now();
      becameNotPlayingAt = null;
      lastPosition = Duration.zero;
      isPlaying = true;
      _setState(() {
        status = 'Live stream recovered';
      });
      // After a minute of smooth playback, forget earlier drops.
      healthyReset = Timer(const Duration(seconds: 60), () {
        if (mounted && isPlaying && !reconnecting) {
          reconnectAttempts = 0;
        }
      });
      reconnectMessageClear?.cancel();
      reconnectMessageClear = Timer(const Duration(seconds: 2), () {
        if (!mounted || reconnecting) {
          return;
        }
        _setState(() {
          if (status == 'Live stream recovered') {
            status = 'Now playing ${channel.title}';
          }
        });
      });
      _showOsd();
    } catch (e) {
      _setState(() {
        error =
            'Reconnect failed for ${channel.title}. ${e.toString().replaceFirst('Bad state: ', '')}';
      });
    } finally {
      reconnecting = false;
    }
  }

  void _showOsd() {
    osdHide?.cancel();
    _setState(() => osdVisible = true);
    osdHide = Timer(const Duration(seconds: 4), () {
      if (!mounted) {
        return;
      }
      _setState(() => osdVisible = false);
    });
  }

  Future<void> _togglePlayPause() async {
    final current = _playerForPane(splitScreen ? focusedPane : 0);
    if (current == null) {
      return;
    }
    try {
      if (isPlaying) {
        if (identical(current, player)) userPaused = true;
        await current.pause().timeout(const Duration(seconds: 4));
      } else {
        if (identical(current, player)) userPaused = false;
        await current.play().timeout(const Duration(seconds: 4));
      }
      _showOsd();
    } catch (_) {}
  }

  Future<void> _seekRelative(Duration offset, {bool secondary = false}) async {
    final targetPane = secondary ? focusedPane : 0;
    final current = _playerForPane(targetPane);
    if (current == null) {
      return;
    }
    if (lastDuration <= Duration.zero) {
      await _zapChannel(offset.isNegative ? -1 : 1, secondary: secondary);
      return;
    }
    final target = (lastPosition + offset).inMilliseconds.clamp(
      0,
      lastDuration.inMilliseconds,
    );
    try {
      await current
          .seek(Duration(milliseconds: target))
          .timeout(const Duration(seconds: 4));
      _showOsd();
    } catch (_) {}
  }

  void _dvrNotice(String message, {bool error = false}) {
    if (!mounted) {
      return;
    }
    _setState(() => syncStatus = message);
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? const Color(0xFF8B1E1E) : null,
        duration: Duration(seconds: error ? 6 : 3),
      ),
    );
  }

  String _dvrErrorText(Object error, String fallback) {
    if (error is DeviceRequestFailure) {
      if (error.message.isNotEmpty) {
        return error.message;
      }
      if (error.statusCode == 404) {
        return 'This Millitop server does not support DVR yet. Update the dashboard server to enable recording.';
      }
    }
    if (error is TimeoutException) {
      return 'The Millitop server did not respond in time. Try again.';
    }
    return fallback;
  }

  /// Loads recordings running anywhere in the household so the record button
  /// shows the correct state after reopening Live TV or switching devices.
  Future<void> _refreshActiveRecordings() async {
    final connection = DeviceConnection.instance.connectionKey;
    if (dvrBusy ||
        connection.isEmpty ||
        !DeviceConnection.instance.isConnected) {
      return;
    }
    try {
      final rows = await syncService.dvrActive(expectedConnection: connection);
      if (!mounted || dvrBusy) {
        return;
      }
      _setState(() {
        activeRecordings = {
          for (final row in rows)
            if ((row['channelId'] ?? '').toString().isNotEmpty)
              row['channelId'].toString(): row,
        };
      });
    } catch (_) {
      // Older servers without DVR support; leave the button idle.
    }
  }

  Future<void> _toggleDvr() async {
    if (dvrBusy) {
      return;
    }
    final channel = _dvrChannel;
    final selectedSource = channel == null ? null : _sourceForChannel(channel);
    if (channel == null || selectedSource == null) {
      _dvrNotice('Choose a channel before recording.', error: true);
      return;
    }
    final connection = DeviceConnection.instance.connectionKey;
    if (connection.isEmpty || !DeviceConnection.instance.isConnected) {
      _dvrNotice(
        'Pair this device with your Millitop server to record. Recordings are saved to your DVR on the server.',
        error: true,
      );
      return;
    }
    final channelKey = _channelKey(channel);
    final active = activeRecordings[channelKey];
    final start = active == null;
    _setState(() => dvrBusy = true);
    if (start) {
      _dvrNotice('Starting recording on ${channel.title}...');
    }
    try {
      final program = _currentProgram(channel);
      final now = DateTime.now();
      final fallbackTitle =
          '${channel.title} · ${now.month}/${now.day} ${_clockText(now.toUtc())}';
      final response = await syncService.dvr(
        expectedConnection: connection,
        profileId: widget.profileId,
        sourceId: selectedSource.id,
        channelId: channelKey,
        channelName: channel.title,
        start: start,
        streamUrl: channel.streamUrl,
        title: program?.title.trim().isNotEmpty == true
            ? program!.title
            : fallbackTitle,
        recordingId: active?['id']?.toString(),
      );
      final record = response['recording'] is Map
          ? Map<String, dynamic>.from(response['recording'] as Map)
          : <String, dynamic>{};
      if (!mounted) {
        return;
      }
      _setState(() {
        final next = Map<String, Map<String, dynamic>>.from(activeRecordings);
        if (start) {
          next[channelKey] = record;
        } else {
          next.remove(channelKey);
        }
        activeRecordings = next;
      });
      if (start) {
        _dvrNotice(
          response['alreadyRecording'] == true
              ? '${channel.title} is already recording.'
              : 'Recording ${channel.title}. Press the red button to stop.',
        );
      } else if (record['status'] == 'failed') {
        _dvrNotice(
          record['note']?.toString() ?? 'The recording could not be saved.',
          error: true,
        );
      } else {
        _dvrNotice('Recording saved to DVR.');
      }
      _showOsd();
    } catch (e) {
      if (!start && e is DeviceRequestFailure && e.statusCode == 404) {
        // Already stopped elsewhere (another device or a schedule ending).
        _setState(() {
          activeRecordings = Map.of(activeRecordings)..remove(channelKey);
        });
        _dvrNotice('Recording already stopped. Find it in DVR.');
      } else {
        _dvrNotice(
          _dvrErrorText(
            e,
            start ? 'Recording could not start.' : 'Recording could not stop.',
          ),
          error: true,
        );
      }
    } finally {
      if (mounted) {
        _setState(() => dvrBusy = false);
      }
    }
  }

  Future<void> _scheduleDvrFromGuide() async {
    final channel = _channelForPane(splitScreen ? focusedPane : 0);
    final selectedSource = channel == null ? null : _sourceForChannel(channel);
    if (channel == null || selectedSource == null) {
      return;
    }
    final connection = DeviceConnection.instance.connectionKey;
    if (connection.isEmpty || !DeviceConnection.instance.isConnected) {
      _setState(() => syncStatus = 'Connect device to schedule DVR.');
      return;
    }
    final programs = _programsForChannel(channel)
        .where((item) => item.end.isAfter(DateTime.now().toUtc()))
        .take(6)
        .toList();
    if (programs.isEmpty) {
      _setState(() => syncStatus = 'No upcoming EPG program available.');
      return;
    }
    final selectedProgram = await showModalBottomSheet<LiveTvProgram>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          children: [
            ListTile(
              title: Text(
                'Schedule recording · ${channel.title}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            for (final program in programs)
              ListTile(
                leading: const Icon(Icons.schedule),
                title: Text(program.title),
                subtitle: Text(
                  '${_clockText(program.start)} - ${_clockText(program.end)}',
                ),
                onTap: () => Navigator.pop(ctx, program),
              ),
          ],
        ),
      ),
    );
    if (selectedProgram == null) {
      return;
    }
    try {
      await controlService.scheduleDvr(
        expectedConnection: connection,
        profileId: widget.profileId,
        sourceId: selectedSource.id,
        channelId: _channelToken(channel),
        channelName: channel.title,
        startUtc: selectedProgram.start,
        endUtc: selectedProgram.end,
        title: selectedProgram.title,
        streamUrl: channel.streamUrl,
      );
      _dvrNotice(
        'Scheduled "${selectedProgram.title}". It will appear in DVR.',
      );
      unawaited(_refreshActiveRecordings());
    } catch (e) {
      _dvrNotice(_dvrErrorText(e, 'DVR scheduling failed.'), error: true);
    }
  }

  Future<void> _verifyPlaybackHealth() async {
    if (!mounted || opening || reconnecting) {
      return;
    }
    final current = player;
    final channel = selected;
    if (current == null || channel == null) {
      return;
    }
    final now = DateTime.now();
    if (lastReconnectAt != null &&
        now.difference(lastReconnectAt!) < const Duration(seconds: 15)) {
      return;
    }
    final progressAge = lastProgressAt == null
        ? const Duration(days: 1)
        : now.difference(lastProgressAt!);
    final isLikelyLiveStream = lastDuration <= Duration.zero;
    final stalled =
        !isLikelyLiveStream && progressAge > const Duration(seconds: 50);
    final notPlaying =
        !userPaused &&
        !isPlaying &&
        becameNotPlayingAt != null &&
        now.difference(becameNotPlayingAt!) > const Duration(seconds: 6);
    if (stalled || notPlaying) {
      final channelId = _channelKey(channel);
      AppLog.event(
        'live_tv.buffer.stall',
        props: {
          'title': channel.title,
          'sourceId': source?.id ?? '',
          'channelId': channelId,
          'progressAgeMs': progressAge.inMilliseconds,
          'isPlaying': isPlaying,
          'durationMs': lastDuration.inMilliseconds,
          'positionMs': lastPosition.inMilliseconds,
          'reconnectAttempts': reconnectAttempts,
        },
      );
      await _reconnect(
        stalled
            ? 'Playback stalled for ${progressAge.inSeconds}s.'
            : 'Playback did not resume automatically.',
      );
    }
  }

  Future<void> _manageSources() async {
    final result = await showDialog<List<LiveTvSource>>(
      context: context,
      builder: (ctx) =>
          _LiveTvSourcesDialog(sources: sources, profileId: widget.profileId),
    );
    if (result == null) {
      return;
    }
    await _saveSources(result);
    if (source == null && sources.isNotEmpty) {
      _setState(() => source = sources.first);
    }
    if (source != null) {
      await _loadChannels();
    }
  }

  Future<void> _manageChannelScope() async {
    final sourceList = List<LiveTvSource>.from(sources);
    final sourceCategories = <String, List<String>>{};
    for (final item in sourceList) {
      final groups =
          channels
              .where((channel) => channel.sourceId == item.id)
              .map((channel) => channel.group?.trim() ?? '')
              .where((group) => group.isNotEmpty)
              .toSet()
              .toList()
            ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      sourceCategories[item.id] = groups;
    }
    final selectedSources = scopedSourceIds.isEmpty
        ? sourceList.map((item) => item.id).toSet()
        : Set<String>.from(scopedSourceIds);
    final selectedGroups = <String, Set<String>>{
      for (final entry in scopedGroupsBySource.entries)
        entry.key: Set<String>.from(entry.value),
    };
    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Channel Scope'),
          content: SizedBox(
            width: 700,
            child: ListView(
              shrinkWrap: true,
              children: [
                const Text(
                  'Select which sources and categories should be loaded in All Sources mode.',
                ),
                const SizedBox(height: 10),
                for (final src in sourceList)
                  Card(
                    child: ExpansionTile(
                      title: Row(
                        children: [
                          Checkbox(
                            value: selectedSources.contains(src.id),
                            onChanged: (checked) {
                              setLocal(() {
                                if (checked == true) {
                                  selectedSources.add(src.id);
                                } else {
                                  selectedSources.remove(src.id);
                                }
                              });
                            },
                          ),
                          Expanded(
                            child: Text(
                              src.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      subtitle: Text(
                        sourceCategories[src.id]!.isEmpty
                            ? 'Load all categories (no category map yet)'
                            : selectedGroups[src.id]?.isNotEmpty == true
                            ? '${selectedGroups[src.id]!.length} categories selected'
                            : 'All categories selected',
                      ),
                      children: [
                        if (sourceCategories[src.id]!.isEmpty)
                          const ListTile(
                            title: Text(
                              'Categories appear here after first channel load.',
                            ),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilterChip(
                                label: const Text('All Categories'),
                                selected:
                                    !(selectedGroups[src.id]?.isNotEmpty ??
                                        false),
                                onSelected: (_) => setLocal(
                                  () => selectedGroups.remove(src.id),
                                ),
                              ),
                              for (final group in sourceCategories[src.id]!)
                                FilterChip(
                                  label: Text(group),
                                  selected:
                                      selectedGroups[src.id]?.contains(group) ??
                                      false,
                                  onSelected: (enabled) {
                                    setLocal(() {
                                      final set =
                                          selectedGroups[src.id] ?? <String>{};
                                      if (enabled) {
                                        set.add(group);
                                      } else {
                                        set.remove(group);
                                      }
                                      if (set.isEmpty) {
                                        selectedGroups.remove(src.id);
                                      } else {
                                        selectedGroups[src.id] = set;
                                      }
                                    });
                                  },
                                ),
                            ],
                          ),
                        const SizedBox(height: 10),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (apply != true) {
      return;
    }
    _setState(() {
      scopedSourceIds
        ..clear()
        ..addAll(selectedSources);
      scopedGroupsBySource
        ..clear()
        ..addAll({
          for (final entry in selectedGroups.entries)
            entry.key: Set<String>.from(entry.value),
        });
    });
    await _scheduleProfileSync();
    if (allSourcesSelected) {
      await _loadChannels();
    } else {
      _recomputeChannelViews();
    }
  }

  Future<void> _toggleSplitScreen() async {
    final nextCount = screenCount == 1
        ? 2
        : screenCount == 2
        ? 3
        : screenCount == 3
        ? 4
        : 1;
    if (nextCount >= 2) {
      await _ensureSecondaryPlayer();
    }
    if (nextCount == 3) {
      await _ensureTertiaryPlayer();
    } else if (nextCount == 4) {
      await _ensureTertiaryPlayer();
      await _ensureQuaternaryPlayer();
    }
    if (screenCount == 4 && nextCount < 4) {
      await _disposeTertiaryPlayer();
      await _disposeQuaternaryPlayer();
    } else if (screenCount == 3 && nextCount < 3) {
      await _disposeTertiaryPlayer();
    }
    if (nextCount == 1) {
      await _disposeSecondaryPlayer();
      focusedPane = 0;
    } else if (focusedPane >= nextCount) {
      focusedPane = 0;
    }
    _setState(() => screenCount = nextCount);
    await _setFocusedPane(focusedPane);
  }

  void _toggleFullScreenVideo() {
    final next = !fullScreenVideo;
    _setState(() {
      fullScreenVideo = next;
      fullScreenControlsVisible = true;
    });
    unawaited(_applyPlatformFullscreen(next));
    if (next) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        fullScreenFocusNode.requestFocus();
        _showFullScreenControlsTemporarily();
      });
    } else {
      fullScreenControlsHide?.cancel();
      fullScreenControlsHide = null;
    }
  }

  Future<void> _applyPlatformFullscreen(bool value) async {
    if (!mounted) {
      return;
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        if (value) {
          await SystemChrome.setEnabledSystemUIMode(
            SystemUiMode.immersiveSticky,
          );
          await SystemChrome.setPreferredOrientations([
            DeviceOrientation.landscapeLeft,
            DeviceOrientation.landscapeRight,
          ]);
        } else {
          await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
          await SystemChrome.setPreferredOrientations(const []);
        }
      } catch (_) {}
    }
  }

  void _showFullScreenControlsTemporarily() {
    if (!fullScreenVideo) {
      return;
    }
    fullScreenControlsHide?.cancel();
    _setState(() => fullScreenControlsVisible = true);
    fullScreenControlsHide = Timer(const Duration(seconds: 3), () {
      if (!mounted || !fullScreenVideo) {
        return;
      }
      _setState(() => fullScreenControlsVisible = false);
    });
  }

  void _onFullScreenKey(KeyEvent event) {
    if (event is! KeyDownEvent) {
      return;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _showFullScreenControlsTemporarily();
    }
  }

  Future<void> _stopPaneStream(int pane) async {
    final current = _playerForPane(pane);
    if (current == null) {
      return;
    }
    final channel = _channelForPane(pane);
    try {
      await current.stop().timeout(const Duration(seconds: 4));
    } catch (_) {}
    _setState(() {
      if (pane == 0) {
        selected = null;
      } else if (pane == 1) {
        selectedSecondary = null;
      } else if (pane == 2) {
        selectedTertiary = null;
      } else if (pane == 3) {
        selectedQuaternary = null;
      }
    });
    if (channel != null) {
      unawaited(_reportPlaybackState(channel, active: false));
    }
  }

  Future<void> _stopCurrentChannel() async {
    await _stopPaneStream(splitScreen ? focusedPane : 0);
    _showOsd();
  }

  double? _epgProgress(LiveTvProgram? now) {
    if (now == null) {
      return null;
    }
    final total = now.end.difference(now.start).inSeconds;
    if (total <= 0) {
      return null;
    }
    final elapsed = DateTime.now().toUtc().difference(now.start).inSeconds;
    final clamped = elapsed.clamp(0, total);
    return clamped / total;
  }

  Widget _buildPaneContent(int pane) {
    final controller = _videoForPane(pane);
    final focused = focusedPane == pane;
    final channel = _channelForPane(pane);
    final nowProgram = channel == null ? null : _currentProgram(channel);
    return Stack(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            unawaited(_setFocusedPane(pane));
            _showOsd();
          },
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black,
              border: Border.all(
                color: focused ? const Color(0xFF6DF1EC) : Colors.transparent,
                width: focused ? 3 : 2,
              ),
              borderRadius: BorderRadius.circular(4),
              boxShadow: focused
                  ? const [
                      BoxShadow(
                        color: Color(0x5548D1CC),
                        blurRadius: 16,
                        spreadRadius: 1,
                      ),
                    ]
                  : null,
            ),
            child: controller == null
                ? Center(child: Text(_paneLabel(pane)))
                : Video(controller: controller, controls: NoVideoControls),
          ),
        ),
        if (!fullScreenVideo || fullScreenControlsVisible)
          Positioned(
            top: 8,
            left: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xAA000000),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Text(
                  channel == null
                      ? '${_paneLabel(pane)} · No channel'
                      : '${_paneLabel(pane)} · ${channel.title}\n${_sourceTag(channel)}${nowProgram == null ? '' : ' · ${nowProgram.title}'}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        if (!fullScreenVideo || fullScreenControlsVisible)
          Positioned(
            top: 8,
            right: 56,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xAA000000),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Text(
                  playbackEngineStatusByPane[pane] ?? 'GPU decode: checking...',
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        if (!fullScreenVideo || fullScreenControlsVisible)
          Positioned(
            top: 8,
            right: 8,
            child: IconButton.filledTonal(
              tooltip: 'Stop stream',
              onPressed: () => unawaited(_stopPaneStream(pane)),
              icon: const Icon(Icons.close),
            ),
          ),
      ],
    );
  }

  Widget _buildSplitLayout() {
    if (screenCount == 2) {
      return Stack(
        children: [
          Row(
            children: [
              Expanded(child: _buildPaneContent(0)),
              const VerticalDivider(width: 1),
              Expanded(child: _buildPaneContent(1)),
            ],
          ),
          if (fullScreenVideo && !AndroidTvPlatform.instance.isTv)
            Positioned(
              top: 12,
              right: 12,
              child: AnimatedOpacity(
                opacity: fullScreenControlsVisible ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: IgnorePointer(
                  ignoring: !fullScreenControlsVisible,
                  child: IconButton.filledTonal(
                    tooltip: 'Exit full screen',
                    onPressed: _toggleFullScreenVideo,
                    icon: const Icon(Icons.fullscreen_exit),
                  ),
                ),
              ),
            ),
        ],
      );
    }
    if (screenCount == 3) {
      return Stack(
        children: [
          Row(
            children: [
              Expanded(child: _buildPaneContent(0)),
              const VerticalDivider(width: 1),
              Expanded(child: _buildPaneContent(1)),
              const VerticalDivider(width: 1),
              Expanded(child: _buildPaneContent(2)),
            ],
          ),
          if (fullScreenVideo && !AndroidTvPlatform.instance.isTv)
            Positioned(
              top: 12,
              right: 12,
              child: AnimatedOpacity(
                opacity: fullScreenControlsVisible ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: IgnorePointer(
                  ignoring: !fullScreenControlsVisible,
                  child: IconButton.filledTonal(
                    tooltip: 'Exit full screen',
                    onPressed: _toggleFullScreenVideo,
                    icon: const Icon(Icons.fullscreen_exit),
                  ),
                ),
              ),
            ),
        ],
      );
    }
    return Stack(
      children: [
        Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  Expanded(child: _buildPaneContent(0)),
                  const VerticalDivider(width: 1),
                  Expanded(child: _buildPaneContent(1)),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Row(
                children: [
                  Expanded(child: _buildPaneContent(2)),
                  const VerticalDivider(width: 1),
                  Expanded(child: _buildPaneContent(3)),
                ],
              ),
            ),
          ],
        ),
        if (fullScreenVideo && !AndroidTvPlatform.instance.isTv)
          Positioned(
            top: 12,
            right: 12,
            child: AnimatedOpacity(
              opacity: fullScreenControlsVisible ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: IgnorePointer(
                ignoring: !fullScreenControlsVisible,
                child: IconButton.filledTonal(
                  tooltip: 'Exit full screen',
                  onPressed: _toggleFullScreenVideo,
                  icon: const Icon(Icons.fullscreen_exit),
                ),
              ),
            ),
          ),
      ],
    );
  }

  void _showEpgGuide() {
    final channel =
        _channelForPane(splitScreen ? focusedPane : 0) ??
        (defaultTargetPlatform == TargetPlatform.android &&
                AndroidTvPlatform.instance.isTv
            ? _focusedChannel
            : null);
    if (channel == null) {
      return;
    }
    final guideChannels = _guideScopeChannels();
    if (guideChannels.isEmpty) {
      _setState(() {
        syncStatus = 'No channels match the current scope for guide search.';
      });
      return;
    }
    unawaited(_loadXtreamFallbackEpg(channel));
    unawaited(() async {
      final chosen = await showDialog<LiveTvChannel>(
        context: context,
        builder: (ctx) => LiveTvGuideDialog(
          channels: guideChannels,
          selected: channel,
          scopeLabel: _guideScopeLabel(),
          programsForChannel: _programsForChannel,
          isEpgLoadingForChannel: (item) {
            final sourceId = item.sourceId;
            return sourceId != null && epgLoadingSourceIds.contains(sourceId);
          },
          epgErrorForChannel: (item) {
            final sourceId = item.sourceId;
            if (sourceId == null) {
              return null;
            }
            return epgErrorBySource[sourceId];
          },
        ),
      );
      if (chosen == null || !mounted) {
        return;
      }
      await _openFocusedPane(chosen);
    }());
  }

  Future<void> _openFocusedChannelMenu() async {
    final channel = _focusedChannel;
    if (channel == null) {
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(channel.title),
        content: const Text('Remote actions'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'favorite'),
            child: Text(
              _favorite(channel) ? 'Remove favorite' : 'Add favorite',
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'open'),
            child: const Text('Play on focused pane'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'guide'),
            child: const Text('Open guide'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'schedule'),
            child: const Text('Schedule DVR'),
          ),
        ],
      ),
    );
    switch (action) {
      case 'favorite':
        await _toggleFavorite(channel);
        break;
      case 'open':
        await _openFocusedPane(channel);
        break;
      case 'guide':
        _showEpgGuide();
        break;
      case 'schedule':
        await _scheduleDvrFromGuide();
        break;
    }
  }

  Future<void> _openSearchKeyboard() async {
    if (!mounted) {
      return;
    }
    // Edit the existing field. Never open a second search dialog.
    searchFocusNode.requestFocus();
    await SystemChannels.textInput.invokeMethod<void>('TextInput.show');
  }

  Future<void> _openVoiceSearch() async {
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
              'Use your system keyboard microphone button to dictate a search query where supported by this device.',
            ),
            const SizedBox(height: 10),
            TextField(
              controller: controller,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                labelText: 'Voice query',
                hintText: 'Dictate or type',
              ),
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
    _recomputeChannelViews();
  }

  Future<void> _handleBackIntent() => _minimizeToPipAndGoHome();

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform == TargetPlatform.android &&
        AndroidTvPlatform.instance.isTv) {
      final tvChannels = visibleChannels;
      final active = _channelForPane(splitScreen ? focusedPane : 0);
      final selectedIndex = active == null
          ? -1
          : tvChannels.indexWhere(
              (item) => _channelKey(item) == _channelKey(active),
            );
      return LiveTvRemoteView(
        channelCount: tvChannels.length,
        initialIndex: selectedIndex < 0 ? focusedChannelIndex : selectedIndex,
        channelRevision: tvChannels,
        channelAt: (index) {
          final channel = tvChannels[index];
          return TvRemoteChannel(
            channel.title,
            _sourceTag(channel),
            playing:
                active != null && _channelKey(channel) == _channelKey(active),
            favorite: _favorite(channel),
          );
        },
        onChannelFocused: (index) => focusedChannelIndex = index,
        onChannelSelected: (index) =>
            unawaited(_openFocusedPane(tvChannels[index])),
        query: search.text,
        onSearch: (value) {
          // A stale Recent/Favorites/category filter must not hide the requested channel.
          _setState(() {
            filterMode = _ChannelFilterMode.all;
            selectedGroup = 'All';
            selectedGroupByScope[_sourceId()] = 'All';
          });
          search.text = value;
          _recomputeChannelViews();
          unawaited(_scheduleProfileSync());
        },
        filters: [
          TvRemoteFilter(
            title: 'Show',
            value: filterMode.name,
            options: const [
              (id: 'all', label: 'All channels'),
              (id: 'us', label: 'US channels'),
              (id: 'favorites', label: 'Favorites'),
              (id: 'recent', label: 'Recent'),
            ],
            apply: (value) {
              _setState(() {
                filterMode = _ChannelFilterMode.values.firstWhere(
                  (item) => item.name == value,
                );
                if (filterMode == _ChannelFilterMode.us) {
                  preferUsChannelView = true;
                }
              });
              _recomputeChannelViews();
              unawaited(_scheduleProfileSync());
            },
          ),
          TvRemoteFilter(
            title: 'Category',
            value: selectedGroup,
            options: [
              for (final group in groupOptions) (id: group, label: group),
            ],
            apply: (value) {
              _setState(() {
                selectedGroup = value;
                selectedGroupByScope[_sourceId()] = value;
              });
              _pinCategorySelection(value);
              _recomputeChannelViews();
              unawaited(_scheduleProfileSync());
            },
          ),
          TvRemoteFilter(
            title: 'Source',
            value: allSourcesSelected ? 'all' : source?.id ?? 'all',
            options: [
              (id: 'all', label: 'All sources'),
              for (final item in sources) (id: item.id, label: item.name),
            ],
            apply: (value) async {
              if (loading || opening) return;
              if (value == 'all') {
                _setState(() {
                  allSourcesSelected = true;
                  selectedGroup = selectedGroupByScope[_sourceId()] ?? 'All';
                });
              } else {
                if (!sources.any((item) => item.id == value)) return;
                final next = sources.firstWhere((item) => item.id == value);
                _setState(() {
                  source = next;
                  allSourcesSelected = false;
                  selectedGroup = selectedGroupByScope[_sourceId()] ?? 'All';
                });
              }
              await _scheduleProfileSync();
              await _loadChannels();
            },
          ),
        ],
        moreActions: [
          TvRemoteAction('Toggle favorite for highlighted channel', () async {
            final channel = _focusedChannel;
            if (channel != null) await _toggleFavorite(channel);
          }),
          TvRemoteAction('Clear search and filters', () {
            _setState(() {
              filterMode = _ChannelFilterMode.all;
              selectedGroup = 'All';
              selectedGroupByScope[_sourceId()] = 'All';
            });
            search.clear();
            _recomputeChannelViews();
            unawaited(_scheduleProfileSync());
          }),
          TvRemoteAction('Manage sources', () async {
            if (!opening) await _manageSources();
          }),
          TvRemoteAction('Channel scope', _manageChannelScope),
          TvRemoteAction('Reload channels', () async {
            if (!loading && !opening && sources.isNotEmpty) {
              await _loadChannels();
            }
          }),
          TvRemoteAction(
            screenCount == 4
                ? 'Return to single screen'
                : 'Enable ${screenCount + 1}-screen layout',
            () async {
              if (!loading && !opening) await _toggleSplitScreen();
            },
          ),
          if (screenCount > 1)
            TvRemoteAction(
              'Choose next playback pane',
              () => _setFocusedPane((focusedPane + 1) % screenCount),
            ),
          TvRemoteAction('Record / stop recording', _toggleDvr),
          TvRemoteAction('Schedule DVR from guide', _scheduleDvrFromGuide),
          TvRemoteAction('Stop current channel', _stopCurrentChannel),
          TvRemoteAction('Sleep timer', () async {
            await showSleepModeSheet(context, profileId: widget.profileId);
          }),
          if (CastService.instance.supported)
            TvRemoteAction(
              CastService.instance.connected
                  ? 'Casting to ${CastService.instance.deviceName ?? 'device'}'
                  : 'Cast to a device',
              () => handleCastPress(context, null),
            ),
          if (MavaeAccess.available)
            TvRemoteAction('Ask Mavae', MavaeAccess.show),
        ],
        onGuide: _showEpgGuide,
        onBack: () => unawaited(_minimizeToPipAndGoHome()),
        onPlayPause: () => unawaited(_togglePlayPause()),
        onFullscreen: (value) {
          _setState(() {
            fullScreenVideo = value;
            fullScreenControlsVisible = false;
          });
          unawaited(_applyPlatformFullscreen(value));
        },
        onChromeVisibility: (value) =>
            _setState(() => fullScreenControlsVisible = value),
        video: splitScreen ? _buildSplitLayout() : _buildPaneContent(0),
        trailing: const WatchPartyIconButton(),
        nowPlaying: active == null
            ? ''
            : '${active.title} · ${_paneLabel(focusedPane)}',
        message: error.isNotEmpty
            ? error
            : status.isNotEmpty
            ? status
            : syncStatus,
        loading: loading || opening,
      );
    }
    final themeTokens = context.millitopTheme;
    final preset = themeTokens.layoutPreset;
    final viewport = MediaQuery.sizeOf(context);
    final viewportLayout = LiveTvViewportLayout.resolve(
      viewport,
      isAndroidTv: AndroidTvPlatform.instance.isTv,
    );
    final compact = viewport.width < 900;
    final shortScreen = viewport.height < 500;
    final channelRailOnRight =
        preset == MillitopLayoutPreset.commandDeck ||
        preset == MillitopLayoutPreset.haloSplit;
    Widget premiumCard({
      required Widget child,
      EdgeInsetsGeometry padding = const EdgeInsets.all(12),
      EdgeInsetsGeometry margin = const EdgeInsets.fromLTRB(12, 0, 12, 10),
    }) => Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: themeTokens.panelColor.withAlpha(130),
        borderRadius: BorderRadius.circular(themeTokens.cardRadius),
        border: Border.all(color: themeTokens.panelBorder),
      ),
      child: child,
    );
    ButtonStyle tvButtonStyle({required bool prominent}) => ButtonStyle(
      minimumSize: WidgetStateProperty.all(
        Size(prominent ? 184 : 168, prominent ? 56 : 52),
      ),
      padding: WidgetStateProperty.all(
        const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      ),
      textStyle: WidgetStateProperty.all(
        const TextStyle(
          fontSize: 16.5,
          fontWeight: FontWeight.w600,
          height: 1.2,
        ),
      ),
      side: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.focused)) {
          return BorderSide(color: themeTokens.accentColor, width: 2);
        }
        if (states.contains(WidgetState.hovered)) {
          return BorderSide(
            color: themeTokens.accentColor.withAlpha(200),
            width: 1.4,
          );
        }
        return BorderSide(
          color: themeTokens.panelBorder.withAlpha(160),
          width: 1,
        );
      }),
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (_, __) {
        unawaited(_handleBackIntent());
      },
      child: CallbackShortcuts(
        bindings: {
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
          ...liveTvPlaybackShortcutBindings(
            shortcutsSuppressed: _shortcutTypingSuppressed,
            onTogglePlayPause: () => unawaited(_togglePlayPause()),
          ),
          if (!_shortcutTypingSuppressed) ...{
            const SingleActivator(LogicalKeyboardKey.arrowUp): () {
              if (_isTextInputFocused) {
                return;
              }
              if (fullScreenVideo) {
                unawaited(_zapChannel(-1, secondary: splitScreen));
              } else {
                _focusChannelByOffset(-1);
              }
            },
            const SingleActivator(LogicalKeyboardKey.arrowDown): () {
              if (_isTextInputFocused) {
                return;
              }
              if (fullScreenVideo) {
                unawaited(_zapChannel(1, secondary: splitScreen));
              } else {
                _focusChannelByOffset(1);
              }
            },
            const SingleActivator(LogicalKeyboardKey.pageUp): () {
              if (_isTextInputFocused) {
                return;
              }
              _focusChannelByPage(-1);
            },
            const SingleActivator(LogicalKeyboardKey.pageDown): () {
              if (_isTextInputFocused) {
                return;
              }
              _focusChannelByPage(1);
            },
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
              if (_isTextInputFocused) {
                return;
              }
              unawaited(
                _seekRelative(
                  const Duration(seconds: -30),
                  secondary: splitScreen,
                ),
              );
            },
            const SingleActivator(LogicalKeyboardKey.arrowRight): () {
              if (_isTextInputFocused) {
                return;
              }
              unawaited(
                _seekRelative(
                  const Duration(seconds: 30),
                  secondary: splitScreen,
                ),
              );
            },
            const SingleActivator(LogicalKeyboardKey.enter): () {
              if (_isTextInputFocused) {
                return;
              }
              final channel = _focusedChannel;
              if (channel != null) {
                unawaited(_openFocusedPane(channel));
              }
            },
            const SingleActivator(LogicalKeyboardKey.select): () {
              if (_isTextInputFocused) {
                return;
              }
              final channel = _focusedChannel;
              if (channel != null) {
                unawaited(_openFocusedPane(channel));
              }
            },
            const SingleActivator(LogicalKeyboardKey.keyF): () {
              if (_isTextInputFocused) {
                return;
              }
              final channel = _focusedChannel;
              if (channel != null) {
                unawaited(_toggleFavorite(channel));
              }
            },
            const SingleActivator(LogicalKeyboardKey.keyG): () {
              if (_isTextInputFocused) {
                return;
              }
              _showEpgGuide();
            },
            const SingleActivator(LogicalKeyboardKey.keyM): () {
              if (_isTextInputFocused) {
                return;
              }
              unawaited(_openFocusedChannelMenu());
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
            const SingleActivator(LogicalKeyboardKey.keyR): () {
              if (_isTextInputFocused) {
                return;
              }
              unawaited(_scheduleDvrFromGuide());
            },
            const SingleActivator(LogicalKeyboardKey.keyS): () {
              if (_isTextInputFocused) {
                return;
              }
              unawaited(_toggleSplitScreen());
            },
            const SingleActivator(LogicalKeyboardKey.keyL): () {
              if (_isTextInputFocused) {
                return;
              }
              _toggleFullScreenVideo();
            },
            const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
              if (_isTextInputFocused) {
                return;
              }
              screenFocusNode.requestFocus();
              unawaited(_openSearchKeyboard());
            },
          },
        },
        child: Focus(
          autofocus: true,
          focusNode: screenFocusNode,
          child: Theme(
            data: Theme.of(context).copyWith(
              filledButtonTheme: FilledButtonThemeData(
                style: tvButtonStyle(prominent: true),
              ),
              outlinedButtonTheme: OutlinedButtonThemeData(
                style: tvButtonStyle(prominent: false),
              ),
              textButtonTheme: TextButtonThemeData(
                style: tvButtonStyle(prominent: false),
              ),
            ),
            child: Scaffold(
              appBar: fullScreenVideo
                  ? null
                  : AppBar(
                      title: Text(switch (preset) {
                        MillitopLayoutPreset.commandDeck => 'Live Command',
                        MillitopLayoutPreset.haloSplit => 'Live Grid',
                        MillitopLayoutPreset.emberStack => 'Live Lounge',
                        _ => 'Live TV',
                      }),
                      leading: IconButton(
                        tooltip: 'Home (PiP)',
                        onPressed: () => unawaited(_handleBackIntent()),
                        icon: const Icon(Icons.arrow_back),
                      ),
                      actions: [
                        if (MavaeAccess.available)
                          IconButton(
                            tooltip: 'Ask Mavae',
                            onPressed: () => unawaited(MavaeAccess.show()),
                            icon: const MavaeMark(size: 26),
                          ),
                        const WatchPartyIconButton(),
                        IconButton(
                          tooltip: 'Sleep timer',
                          onPressed: () => unawaited(
                            showSleepModeSheet(
                              context,
                              profileId: widget.profileId,
                            ),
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
                        if (compact)
                          PopupMenuButton<String>(
                            tooltip: 'Live TV options',
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: 'sources',
                                enabled: !opening,
                                child: const Text('Manage Sources'),
                              ),
                              PopupMenuItem(
                                value: 'reload',
                                enabled: !loading && !opening && source != null,
                                child: const Text('Reload'),
                              ),
                              PopupMenuItem(
                                value: 'split',
                                enabled: !loading && !opening,
                                child: Text(
                                  screenCount == 4
                                      ? 'Return to single screen'
                                      : 'Enable ${screenCount + 1}-screen',
                                ),
                              ),
                            ],
                            onSelected: (value) {
                              switch (value) {
                                case 'sources':
                                  unawaited(_manageSources());
                                  break;
                                case 'reload':
                                  unawaited(_loadChannels());
                                  break;
                                case 'split':
                                  unawaited(_toggleSplitScreen());
                                  break;
                              }
                            },
                          )
                        else
                          TextButton(
                            onPressed: opening ? null : _manageSources,
                            child: const Text('Manage Sources'),
                          ),
                        if (!compact)
                          TextButton(
                            onPressed: loading || opening || source == null
                                ? null
                                : _loadChannels,
                            child: const Text('Reload'),
                          ),
                        IconButton(
                          tooltip: 'Sports schedule',
                          onPressed: loading || opening ? null : () => unawaited(_openSportsSchedule()),
                          icon: const Icon(Icons.sports_score),
                        ),
                        IconButton(
                          tooltip: 'Guide',
                          onPressed:
                              _channelForPane(splitScreen ? focusedPane : 0) ==
                                  null
                              ? null
                              : _showEpgGuide,
                          icon: const Icon(Icons.view_agenda_outlined),
                        ),
                        if (!compact)
                          IconButton(
                            tooltip: screenCount == 1
                                ? 'Enable split screen'
                                : screenCount == 2
                                ? 'Enable 3-screen'
                                : screenCount == 3
                                ? 'Enable 4-screen'
                                : 'Return to single screen',
                            onPressed: loading || opening
                                ? null
                                : () => unawaited(_toggleSplitScreen()),
                            icon: Icon(
                              screenCount == 1
                                  ? Icons.view_week
                                  : Icons.grid_view,
                            ),
                          ),
                        IconButton(
                          tooltip: fullScreenVideo
                              ? 'Exit full screen'
                              : 'Full screen',
                          onPressed: _toggleFullScreenVideo,
                          icon: Icon(
                            fullScreenVideo
                                ? Icons.fullscreen_exit
                                : Icons.fullscreen,
                          ),
                        ),
                      ],
                      bottom: preset == MillitopLayoutPreset.streamRail
                          ? PreferredSize(
                              preferredSize: const Size.fromHeight(42),
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  14,
                                  0,
                                  14,
                                  8,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        splitScreen
                                            ? '$screenCount screens'
                                            : 'Single screen',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: themeTokens.mutedColor,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Text(
                                      '${visibleChannels.length} channels',
                                      style: TextStyle(
                                        color: themeTokens.mutedColor,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : null,
                    ),
              body: SafeArea(
                child: Column(
                  children: [
                    if (!fullScreenVideo && (loading || opening))
                      const LinearProgressIndicator(),
                    if (!fullScreenVideo)
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: viewportLayout.controlsMaxHeight,
                        ),
                        child: SingleChildScrollView(
                          child: Column(
                            children: [
                              if (!fullScreenVideo &&
                                  (status.isNotEmpty ||
                                      syncStatus.isNotEmpty ||
                                      error.isNotEmpty))
                                premiumCard(
                                  margin: const EdgeInsets.fromLTRB(
                                    12,
                                    10,
                                    12,
                                    10,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (status.isNotEmpty)
                                        Text(
                                          status,
                                          style: const TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      if (syncStatus.isNotEmpty) ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          syncStatus,
                                          style: const TextStyle(
                                            color: Colors.white70,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ],
                                      if (error.isNotEmpty) ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          error,
                                          style: const TextStyle(
                                            color: Colors.orangeAccent,
                                            fontSize: 14,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              if (!fullScreenVideo)
                                premiumCard(
                                  margin: const EdgeInsets.fromLTRB(
                                    12,
                                    0,
                                    12,
                                    10,
                                  ),
                                  padding: const EdgeInsets.fromLTRB(
                                    12,
                                    12,
                                    12,
                                    12,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Live TV',
                                        style: TextStyle(
                                          fontSize: 22,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          Expanded(
                                            flex: 2,
                                            child: DropdownButtonFormField<String>(
                                              isExpanded: true,
                                              key: ValueKey(
                                                allSourcesSelected
                                                    ? 'source-all'
                                                    : (source?.id ??
                                                          'no-source'),
                                              ),
                                              initialValue: allSourcesSelected
                                                  ? 'all'
                                                  : source?.id,
                                              decoration: const InputDecoration(
                                                labelText: 'Source',
                                                border: OutlineInputBorder(),
                                              ),
                                              items: [
                                                const DropdownMenuItem<String>(
                                                  value: 'all',
                                                  child: Text('All Sources'),
                                                ),
                                                ...sources.map(
                                                  (
                                                    item,
                                                  ) => DropdownMenuItem<String>(
                                                    value: item.id,
                                                    child: Text(
                                                      '${item.name} (${item.isXtream ? 'Xtream' : 'M3U'})',
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                              onChanged: loading || opening
                                                  ? null
                                                  : (value) async {
                                                      if (value == 'all') {
                                                        _setState(() {
                                                          allSourcesSelected =
                                                              true;
                                                          selectedGroup =
                                                              selectedGroupByScope[_sourceId()] ??
                                                              'All';
                                                        });
                                                        await _scheduleProfileSync();
                                                        await _loadChannels();
                                                        return;
                                                      }
                                                      final next = sources
                                                          .firstWhere(
                                                            (item) =>
                                                                item.id ==
                                                                value,
                                                            orElse: () =>
                                                                sources.first,
                                                          );
                                                      _setState(() {
                                                        source = next;
                                                        allSourcesSelected =
                                                            false;
                                                        selectedGroup =
                                                            selectedGroupByScope[_sourceId()] ??
                                                            'All';
                                                      });
                                                      await _scheduleProfileSync();
                                                      await _loadChannels();
                                                    },
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            flex: 3,
                                            child: TextField(
                                              controller: search,
                                              focusNode: searchFocusNode,
                                              decoration: InputDecoration(
                                                labelText:
                                                    'Channels, categories, programmes',
                                                border: OutlineInputBorder(),
                                                prefixIcon: const Icon(
                                                  Icons.search,
                                                ),
                                                suffixIcon:
                                                    search.text.trim().isEmpty
                                                    ? null
                                                    : IconButton(
                                                        tooltip: 'Clear search',
                                                        onPressed: () {
                                                          dismissedSearch = '';
                                                          search.clear();
                                                          _recomputeChannelViews();
                                                        },
                                                        icon: const Icon(
                                                          Icons.clear,
                                                        ),
                                                      ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          IconButton.filledTonal(
                                            tooltip: 'Channel Scope',
                                            onPressed: loading || opening
                                                ? null
                                                : _manageChannelScope,
                                            icon: const Icon(Icons.tune),
                                          ),
                                        ],
                                      ),
                                      if (search.text.trim().isNotEmpty &&
                                          dismissedSearch != search.text.trim())
                                        ConstrainedBox(
                                          constraints: BoxConstraints(
                                            maxHeight: viewport.height * .38,
                                          ),
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: Text(
                                                      '${visibleChannels.length} channels match',
                                                      style: const TextStyle(
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                    ),
                                                  ),
                                                  TextButton(
                                                    onPressed: () => _setState(
                                                      () => dismissedSearch =
                                                          search.text.trim(),
                                                    ),
                                                    child: const Text(
                                                      'Show in channel list',
                                                    ),
                                                  ),
                                                  IconButton(
                                                    tooltip: 'Close results',
                                                    onPressed: () => _setState(
                                                      () => dismissedSearch =
                                                          search.text.trim(),
                                                    ),
                                                    icon: const Icon(
                                                      Icons.close,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              Flexible(
                                                child: SingleChildScrollView(
                                                  child: _buildSearchResults(),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              if (!fullScreenVideo)
                                premiumCard(
                                  margin: const EdgeInsets.fromLTRB(
                                    12,
                                    0,
                                    12,
                                    10,
                                  ),
                                  child: Column(
                                    children: [
                                      _buildQuickFilters(),
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Material(
                                              type: MaterialType.transparency,
                                              child: SwitchListTile.adaptive(
                                                dense: true,
                                                contentPadding: EdgeInsets.zero,
                                                title: const Text(
                                                  'Prefer US-focused browsing',
                                                ),
                                                subtitle: viewport.height < 820
                                                    ? null
                                                    : const Text(
                                                        'Keeps US cross-source view one tap away; all channels remain available.',
                                                      ),
                                                value: preferUsChannelView,
                                                onChanged: (value) {
                                                  _setState(
                                                    () => preferUsChannelView =
                                                        value,
                                                  );
                                                  if (value &&
                                                      filterMode ==
                                                          _ChannelFilterMode
                                                              .all) {
                                                    _setState(
                                                      () => filterMode =
                                                          _ChannelFilterMode.us,
                                                    );
                                                  }
                                                  _recomputeChannelViews();
                                                  unawaited(
                                                    _scheduleProfileSync(),
                                                  );
                                                },
                                              ),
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
                      ),
                    Expanded(
                      child: Flex(
                        direction: compact ? Axis.vertical : Axis.horizontal,
                        verticalDirection: compact
                            ? VerticalDirection.up
                            : VerticalDirection.down,
                        textDirection: channelRailOnRight
                            ? TextDirection.rtl
                            : TextDirection.ltr,
                        children: [
                          if (!fullScreenVideo)
                            Directionality(
                              textDirection: TextDirection.ltr,
                              child: Container(
                                width: compact
                                    ? double.infinity
                                    : viewportLayout.channelRailWidth,
                                height: compact
                                    ? (shortScreen ? 96 : 160)
                                    : null,
                                margin: const EdgeInsets.fromLTRB(
                                  12,
                                  0,
                                  10,
                                  12,
                                ),
                                decoration: BoxDecoration(
                                  color: themeTokens.panelColor.withAlpha(130),
                                  borderRadius: BorderRadius.circular(
                                    themeTokens.cardRadius,
                                  ),
                                  border: Border.all(
                                    color: themeTokens.panelBorder,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Padding(
                                      padding: EdgeInsets.fromLTRB(
                                        14,
                                        12,
                                        14,
                                        8,
                                      ),
                                      child: Text(
                                        'Channels',
                                        style: TextStyle(
                                          fontSize: 22,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: visibleChannels.isEmpty
                                          ? const Center(
                                              child: Text(
                                                'No channels match the current filter.',
                                              ),
                                            )
                                          : ListView.builder(
                                              controller:
                                                  channelScrollController,
                                              itemExtent: 74,
                                              itemCount: visibleChannels.length,
                                              itemBuilder: (context, index) {
                                                final channel =
                                                    visibleChannels[index];
                                                final focused =
                                                    index ==
                                                    focusedChannelIndex;
                                                final active =
                                                    selected == channel ||
                                                    selectedSecondary ==
                                                        channel ||
                                                    selectedTertiary ==
                                                        channel ||
                                                    selectedQuaternary ==
                                                        channel;
                                                final nowProgram =
                                                    _currentProgram(channel);
                                                return ListTile(
                                                  minVerticalPadding: 9,
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          10,
                                                        ),
                                                    side: BorderSide(
                                                      color: focused
                                                          ? themeTokens
                                                                .accentColor
                                                          : Colors.transparent,
                                                      width: focused ? 1.4 : 1,
                                                    ),
                                                  ),
                                                  selected: active,
                                                  tileColor: focused
                                                      ? themeTokens
                                                            .selectedSurface
                                                      : null,
                                                  leading: SizedBox(
                                                    width: 62,
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        if (active)
                                                          const Padding(
                                                            padding:
                                                                EdgeInsets.only(
                                                                  right: 4,
                                                                ),
                                                            child: Icon(
                                                              Icons.play_arrow,
                                                              size: 14,
                                                              color: Colors
                                                                  .greenAccent,
                                                            ),
                                                          ),
                                                        Text('${index + 1}'),
                                                        if (_favorite(channel))
                                                          const Padding(
                                                            padding:
                                                                EdgeInsets.only(
                                                                  left: 4,
                                                                ),
                                                            child: Icon(
                                                              Icons.star,
                                                              size: 14,
                                                              color:
                                                                  Colors.amber,
                                                            ),
                                                          ),
                                                        if (selectedSecondary ==
                                                                channel ||
                                                            selectedTertiary ==
                                                                channel ||
                                                            selectedQuaternary ==
                                                                channel)
                                                          const Padding(
                                                            padding:
                                                                EdgeInsets.only(
                                                                  left: 4,
                                                                ),
                                                            child: Icon(
                                                              Icons.splitscreen,
                                                              size: 14,
                                                              color: Colors
                                                                  .lightBlueAccent,
                                                            ),
                                                          ),
                                                      ],
                                                    ),
                                                  ),
                                                  title: Text(
                                                    _displayTitle(channel),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 17,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      height: 1.2,
                                                    ),
                                                  ),
                                                  subtitle: Text(
                                                    [
                                                      if (nowProgram != null)
                                                        'Now: ${nowProgram.title}',
                                                      if (nowProgram == null &&
                                                          channel.group != null)
                                                        channel.group!,
                                                      if (!compact &&
                                                          channel.sourceName !=
                                                              null)
                                                        'Source: ${channel.sourceName!}',
                                                    ].join(' · '),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                      fontSize: 13.5,
                                                      color: Colors.white70,
                                                      height: 1.35,
                                                    ),
                                                  ),
                                                  trailing: Wrap(
                                                    spacing: 2,
                                                    crossAxisAlignment:
                                                        WrapCrossAlignment
                                                            .center,
                                                    children: [
                                                      if (channel.sourceName !=
                                                          null)
                                                        Container(
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                                horizontal: 8,
                                                                vertical: 3,
                                                              ),
                                                          decoration: BoxDecoration(
                                                            color: const Color(
                                                              0x3323D5C8,
                                                            ),
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  12,
                                                                ),
                                                          ),
                                                          child: Text(
                                                            channel.sourceName!,
                                                            style:
                                                                const TextStyle(
                                                                  fontSize: 11,
                                                                ),
                                                          ),
                                                        ),
                                                      IconButton(
                                                        tooltip:
                                                            _favorite(channel)
                                                            ? 'Remove favorite'
                                                            : 'Add favorite',
                                                        icon: Icon(
                                                          _favorite(channel)
                                                              ? Icons.star
                                                              : Icons
                                                                    .star_border,
                                                          color:
                                                              _favorite(channel)
                                                              ? Colors.amber
                                                              : null,
                                                        ),
                                                        onPressed: () =>
                                                            _toggleFavorite(
                                                              channel,
                                                            ),
                                                      ),
                                                      if (splitScreen)
                                                        IconButton(
                                                          tooltip:
                                                              'Open on focused pane',
                                                          icon: const Icon(
                                                            Icons.open_in_new,
                                                          ),
                                                          onPressed: () =>
                                                              unawaited(
                                                                _openFocusedPane(
                                                                  channel,
                                                                ),
                                                              ),
                                                        ),
                                                    ],
                                                  ),
                                                  onTap: () => unawaited(
                                                    _openFocusedPane(channel),
                                                  ),
                                                  onFocusChange: (value) {
                                                    if (value) {
                                                      _setState(
                                                        () =>
                                                            focusedChannelIndex =
                                                                index,
                                                      );
                                                    }
                                                  },
                                                );
                                              },
                                            ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          SizedBox(width: fullScreenVideo ? 0 : 2),
                          Expanded(
                            child: KeyboardListener(
                              focusNode: fullScreenFocusNode,
                              onKeyEvent: _onFullScreenKey,
                              child: MouseRegion(
                                onEnter: (_) {
                                  _showFullScreenControlsTemporarily();
                                  _showOsd();
                                },
                                onHover: (_) {
                                  _showFullScreenControlsTemporarily();
                                  _showOsd();
                                },
                                child: !splitScreen && video == null
                                    ? const Center(
                                        child: Text(
                                          'Choose a source and channel to begin playback.',
                                        ),
                                      )
                                    : splitScreen
                                    ? _buildSplitLayout()
                                    : Stack(
                                        children: [
                                          GestureDetector(
                                            behavior: HitTestBehavior.opaque,
                                            onTap: _showOsd,
                                            child: DecoratedBox(
                                              decoration: const BoxDecoration(
                                                color: Colors.black,
                                              ),
                                              child: Video(
                                                controller: video!,
                                                controls: NoVideoControls,
                                              ),
                                            ),
                                          ),
                                          if (selected != null)
                                            (() {
                                              final nowProgram =
                                                  _currentProgram(selected!);
                                              final nextProgram = _nextProgram(
                                                selected!,
                                              );
                                              final hasGuideData =
                                                  nowProgram != null ||
                                                  nextProgram != null ||
                                                  _programsForChannel(
                                                    selected!,
                                                  ).isNotEmpty;
                                              return Positioned.fill(
                                                child: AnimatedOpacity(
                                                  opacity: osdVisible ? 1 : 0,
                                                  duration: const Duration(
                                                    milliseconds: 200,
                                                  ),
                                                  curve: Curves.easeOutCubic,
                                                  child: IgnorePointer(
                                                    ignoring: !osdVisible,
                                                    child: LiveTvOsd(
                                                      channelName:
                                                          selected!.title,
                                                      channelLogo:
                                                          selected!.logo,
                                                      nowProgram: nowProgram,
                                                      nextProgram: nextProgram,
                                                      epgProgress: _epgProgress(
                                                        nowProgram,
                                                      ),
                                                      isFavorite: _favorite(
                                                        selected!,
                                                      ),
                                                      recording: recording,
                                                      recordingBusy: dvrBusy,
                                                      liveOnly:
                                                          lastDuration <=
                                                          Duration.zero,
                                                      isPlaying: isPlaying,
                                                      position: lastPosition,
                                                      duration: lastDuration,
                                                      isFullScreen:
                                                          fullScreenVideo,
                                                      splitScreen: splitScreen,
                                                      screenCount: screenCount,
                                                      hasEpg: hasGuideData,
                                                      onGoLive: () => unawaited(
                                                        _seekRelative(
                                                          lastDuration -
                                                              lastPosition,
                                                        ),
                                                      ),
                                                      onInteraction: _showOsd,
                                                      onFavorite: () =>
                                                          unawaited(
                                                            _toggleFavorite(
                                                              selected!,
                                                            ),
                                                          ),
                                                      onPlayPause: () =>
                                                          unawaited(
                                                            _togglePlayPause(),
                                                          ),
                                                      onStop: () => unawaited(
                                                        _stopCurrentChannel(),
                                                      ),
                                                      onChannelDown: () =>
                                                          unawaited(
                                                            _zapChannel(
                                                              -1,
                                                              secondary: false,
                                                            ),
                                                          ),
                                                      onChannelUp: () =>
                                                          unawaited(
                                                            _zapChannel(
                                                              1,
                                                              secondary: false,
                                                            ),
                                                          ),
                                                      onRewind: () => unawaited(
                                                        _seekRelative(
                                                          const Duration(
                                                            seconds: -10,
                                                          ),
                                                        ),
                                                      ),
                                                      onForward: () =>
                                                          unawaited(
                                                            _seekRelative(
                                                              const Duration(
                                                                seconds: 10,
                                                              ),
                                                            ),
                                                          ),
                                                      onRecord: () => unawaited(
                                                        _toggleDvr(),
                                                      ),
                                                      onSchedule: () => unawaited(
                                                        _scheduleDvrFromGuide(),
                                                      ),
                                                      onGuide: _showEpgGuide,
                                                      onSplit: () => unawaited(
                                                        _toggleSplitScreen(),
                                                      ),
                                                      onFullScreen:
                                                          _toggleFullScreenVideo,
                                                      onAudio: () => unawaited(
                                                        _pickAudioTrack(),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              );
                                            })(),
                                          if (recording && !osdVisible)
                                            const Positioned(
                                              top: 12,
                                              left: 12,
                                              child: IgnorePointer(
                                                child: DvrRecordingBadge(),
                                              ),
                                            ),
                                          if (fullScreenVideo && !osdVisible)
                                            Positioned(
                                              top: 12,
                                              right: 12,
                                              child: AnimatedOpacity(
                                                opacity:
                                                    fullScreenControlsVisible
                                                    ? 1
                                                    : 0,
                                                duration: const Duration(
                                                  milliseconds: 180,
                                                ),
                                                child: IgnorePointer(
                                                  ignoring:
                                                      !fullScreenControlsVisible,
                                                  child: IconButton.filledTonal(
                                                    tooltip: 'Exit full screen',
                                                    onPressed:
                                                        _toggleFullScreenVideo,
                                                    icon: const Icon(
                                                      Icons.fullscreen_exit,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _clockText(DateTime value) {
  final local = value.toLocal();
  final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final minute = local.minute.toString().padLeft(2, '0');
  final suffix = local.hour >= 12 ? 'PM' : 'AM';
  return '$hour:$minute $suffix';
}

const int liveTvGuideFallbackCacheMaxChannels = 500;

bool liveTvGenerationMatches(int generation, int currentGeneration) =>
    generation == currentGeneration;

class LiveTvGuideRow {
  final LiveTvChannel channel;
  final List<LiveTvProgram> programs;
  final bool loading;
  final String? epgError;

  const LiveTvGuideRow({
    required this.channel,
    required this.programs,
    required this.loading,
    required this.epgError,
  });
}

List<LiveTvGuideRow> buildLiveTvGuideRows({
  required List<LiveTvChannel> channels,
  required DateTime windowStartUtc,
  required DateTime windowEndUtc,
  required List<LiveTvProgram> Function(LiveTvChannel channel)
  programsForChannel,
  required bool Function(LiveTvChannel channel) isEpgLoadingForChannel,
  required String? Function(LiveTvChannel channel) epgErrorForChannel,
  required LiveTvChannel selected,
}) {
  final rows = <LiveTvGuideRow>[];
  for (final channel in channels) {
    final entries = programsForChannel(channel);
    final programs = entries
        .where(
          (item) =>
              item.end.isAfter(windowStartUtc) &&
              item.start.isBefore(windowEndUtc),
        )
        .toList();
    rows.add(
      LiveTvGuideRow(
        channel: channel,
        programs: programs,
        loading: isEpgLoadingForChannel(channel),
        epgError: epgErrorForChannel(channel),
      ),
    );
  }
  rows.sort((a, b) {
    if (a.channel == selected) {
      return -1;
    }
    if (b.channel == selected) {
      return 1;
    }
    return a.channel.title.toLowerCase().compareTo(
      b.channel.title.toLowerCase(),
    );
  });
  return rows;
}

void upsertLiveTvGuideFallback({
  required Map<String, List<LiveTvProgram>> cache,
  required String key,
  required List<LiveTvProgram> programs,
  int maxChannels = liveTvGuideFallbackCacheMaxChannels,
}) {
  cache[key] = programs;
  if (cache.length <= maxChannels) {
    return;
  }
  final overflow = cache.length - maxChannels;
  final staleKeys = cache.keys.take(overflow).toList(growable: false);
  for (final staleKey in staleKeys) {
    cache.remove(staleKey);
  }
}

class LiveTvGuideDialog extends StatefulWidget {
  final List<LiveTvChannel> channels;
  final LiveTvChannel selected;
  final String scopeLabel;
  final List<LiveTvProgram> Function(LiveTvChannel channel) programsForChannel;
  final bool Function(LiveTvChannel channel) isEpgLoadingForChannel;
  final String? Function(LiveTvChannel channel) epgErrorForChannel;

  const LiveTvGuideDialog({
    super.key,
    required this.channels,
    required this.selected,
    required this.scopeLabel,
    required this.programsForChannel,
    required this.isEpgLoadingForChannel,
    required this.epgErrorForChannel,
  });

  @override
  State<LiveTvGuideDialog> createState() => _LiveTvGuideDialogState();
}

class _LiveTvGuideDialogState extends State<LiveTvGuideDialog>
    with SingleTickerProviderStateMixin {
  static const _slotMinutes = 30;
  static const _hoursVisible = 4;
  static const _rowHeight = 74.0;
  static const _channelColumnWidth = 250.0;
  static const _pxPerMinute = 3.6;
  late DateTime windowStartUtc;
  late DateTime windowEndUtc;
  late final AnimationController _pulseController;
  late final Animation<double> _pulse;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1450),
    )..repeat(reverse: true);
    _pulse = CurvedAnimation(
      parent: _pulseController,
      curve: Curves.easeInOutCubic,
    );
    final nowUtc = DateTime.now().toUtc();
    final slotMs = const Duration(minutes: _slotMinutes).inMilliseconds;
    final roundedMs = (nowUtc.millisecondsSinceEpoch ~/ slotMs) * slotMs;
    _setWindowStart(
      DateTime.fromMillisecondsSinceEpoch(roundedMs, isUtc: true),
    );
  }

  @override
  void dispose() {
    _searchFocusNode.dispose();
    _searchController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  void _setWindowStart(DateTime startUtc) {
    windowStartUtc = startUtc;
    windowEndUtc = windowStartUtc.add(const Duration(hours: _hoursVisible));
  }

  void _shiftWindow(int slots) {
    setState(() {
      _setWindowStart(
        windowStartUtc.add(Duration(minutes: slots * _slotMinutes)),
      );
    });
  }

  void _resetWindowToNow() {
    final nowUtc = DateTime.now().toUtc();
    final slotMs = const Duration(minutes: _slotMinutes).inMilliseconds;
    final roundedMs = (nowUtc.millisecondsSinceEpoch ~/ slotMs) * slotMs;
    setState(() {
      _setWindowStart(
        DateTime.fromMillisecondsSinceEpoch(roundedMs, isUtc: true),
      );
    });
  }

  Widget _buildNowMarker({required double left, required bool compact}) {
    return Positioned(
      left: left,
      top: 0,
      bottom: 0,
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, child) {
          final width = compact
              ? 2.0 + (_pulse.value * 0.6)
              : 2.0 + (_pulse.value * 0.8);
          final glow = 0.32 + (_pulse.value * 0.3);
          return Container(
            width: width,
            decoration: BoxDecoration(
              color: Colors.redAccent.withValues(alpha: 0.92),
              boxShadow: [
                BoxShadow(
                  color: Colors.redAccent.withValues(alpha: glow),
                  blurRadius: compact ? 7 : 10,
                  spreadRadius: compact ? 0.2 : 0.5,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  List<LiveTvGuideRow> get _rows {
    final query = _searchController.text.trim().toLowerCase();
    final scopedChannels = query.isEmpty
        ? widget.channels
        : widget.channels
              .where((channel) {
                final title = channel.title.toLowerCase();
                final sourceName = (channel.sourceName ?? '').toLowerCase();
                final groupName = (channel.group ?? '').toLowerCase();
                if (title.contains(query) ||
                    sourceName.contains(query) ||
                    groupName.contains(query)) {
                  return true;
                }
                final programText = widget
                    .programsForChannel(channel)
                    .take(8)
                    .map((item) => item.title.toLowerCase())
                    .join(' ');
                return programText.contains(query);
              })
              .toList(growable: false);
    return buildLiveTvGuideRows(
      channels: scopedChannels,
      windowStartUtc: windowStartUtc,
      windowEndUtc: windowEndUtc,
      programsForChannel: widget.programsForChannel,
      isEpgLoadingForChannel: widget.isEpgLoadingForChannel,
      epgErrorForChannel: widget.epgErrorForChannel,
      selected: widget.selected,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final rows = _rows;
    final loadingRows = rows.where((row) => row.loading).length;
    final errorRows = rows.where((row) => row.epgError != null).length;
    final noDataRows = rows
        .where(
          (row) => !row.loading && row.epgError == null && row.programs.isEmpty,
        )
        .length;
    final totalMinutes = windowEndUtc.difference(windowStartUtc).inMinutes;
    final timelineWidth = totalMinutes * _pxPerMinute;
    final nowUtc = DateTime.now().toUtc();
    final nowOffsetMinutes = nowUtc.difference(windowStartUtc).inMinutes;
    final nowOffset = (nowOffsetMinutes * _pxPerMinute)
        .clamp(0, timelineWidth)
        .toDouble();
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      backgroundColor: Theme.of(context).colorScheme.surface,
      titlePadding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
      contentPadding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
      title: Row(
        children: [
          Icon(Icons.view_agenda_outlined, color: tokens.accentColor),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'EPG Guide',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: tokens.selectedSurface,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: tokens.panelBorder),
            ),
            child: Text(
              '${rows.length} channels',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: tokens.accentColor,
              ),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 1160,
        height: 680,
        child: rows.isEmpty
            ? const Center(
                child: Text(
                  'No guide rows matched these channels.\n'
                  'For Xtream, confirm XMLTV is enabled and reload channels.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 16, height: 1.4),
                ),
              )
            : Container(
                decoration: BoxDecoration(
                  color: tokens.panelColor.withAlpha(120),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: tokens.panelBorder),
                ),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                      child: TextField(
                        controller: _searchController,
                        focusNode: _searchFocusNode,
                        textInputAction: TextInputAction.search,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: 'Search channels in guide',
                          helperText: widget.scopeLabel,
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _searchController.text.trim().isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Clear guide search',
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() {});
                                  },
                                  icon: const Icon(Icons.clear),
                                ),
                        ),
                      ),
                    ),
                    if (loadingRows > 0 || errorRows > 0 || noDataRows > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                        child: Row(
                          children: [
                            if (loadingRows > 0)
                              Text(
                                '$loadingRows loading',
                                style: const TextStyle(
                                  color: Colors.lightBlueAccent,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            if (loadingRows > 0 &&
                                (errorRows > 0 || noDataRows > 0))
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 8),
                                child: Text(
                                  '•',
                                  style: TextStyle(color: Colors.white70),
                                ),
                              ),
                            if (errorRows > 0)
                              Text(
                                '$errorRows source errors',
                                style: const TextStyle(
                                  color: Colors.orangeAccent,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            if (errorRows > 0 && noDataRows > 0)
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 8),
                                child: Text(
                                  '•',
                                  style: TextStyle(color: Colors.white70),
                                ),
                              ),
                            if (noDataRows > 0)
                              Text(
                                '$noDataRows with no guide data',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                      child: Row(
                        children: [
                          IconButton(
                            tooltip: 'Earlier',
                            onPressed: () => _shiftWindow(-2),
                            icon: const Icon(Icons.chevron_left),
                          ),
                          TextButton(
                            onPressed: _resetWindowToNow,
                            child: const Text('Now'),
                          ),
                          IconButton(
                            tooltip: 'Later',
                            onPressed: () => _shiftWindow(2),
                            icon: const Icon(Icons.chevron_right),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${_clockText(windowStartUtc)} - ${_clockText(windowEndUtc)}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Colors.white70,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: tokens.panelBorder),
                        ),
                      ),
                      child: Row(
                        children: [
                          const SizedBox(
                            width: _channelColumnWidth,
                            child: Text(
                              'Channels',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: Colors.white70,
                              ),
                            ),
                          ),
                          Expanded(
                            child: SizedBox(
                              height: 34,
                              child: Stack(
                                children: [
                                  for (
                                    var step = 0;
                                    step <= totalMinutes;
                                    step += _slotMinutes
                                  )
                                    Positioned(
                                      left: step * _pxPerMinute,
                                      child: Text(
                                        _clockText(
                                          windowStartUtc.add(
                                            Duration(minutes: step),
                                          ),
                                        ),
                                        style: const TextStyle(
                                          fontSize: 13,
                                          height: 1.2,
                                          color: Colors.white70,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  _buildNowMarker(
                                    left: nowOffset,
                                    compact: true,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Scrollbar(
                        thumbVisibility: true,
                        child: ListView.builder(
                          itemCount: rows.length,
                          itemBuilder: (context, index) {
                            final row = rows[index];
                            final highlighted = row.channel == widget.selected;
                            return SizedBox(
                              height: _rowHeight,
                              child: InkWell(
                                onTap: () =>
                                    Navigator.pop(context, row.channel),
                                child: Row(
                                  children: [
                                    AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 200,
                                      ),
                                      curve: Curves.easeOutCubic,
                                      width: _channelColumnWidth,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      alignment: Alignment.centerLeft,
                                      decoration: BoxDecoration(
                                        color: highlighted
                                            ? const Color(0x3A48D1CC)
                                            : const Color(0x1A1B273D),
                                        border: const Border(
                                          bottom: BorderSide(
                                            color: Color(0x223D5C8E),
                                          ),
                                        ),
                                      ),
                                      child: AnimatedDefaultTextStyle(
                                        duration: const Duration(
                                          milliseconds: 200,
                                        ),
                                        curve: Curves.easeOutCubic,
                                        style: TextStyle(
                                          fontSize: 15.5,
                                          height: 1.3,
                                          color: highlighted
                                              ? const Color(0xFFE7FFFF)
                                              : Colors.white,
                                          fontWeight: highlighted
                                              ? FontWeight.w800
                                              : FontWeight.w600,
                                        ),
                                        child: Text(
                                          row.channel.title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: ClipRect(
                                        child: Stack(
                                          children: [
                                            Positioned.fill(
                                              child: CustomPaint(
                                                painter: _GuideGridPainter(
                                                  slotMinutes: _slotMinutes,
                                                  pxPerMinute: _pxPerMinute,
                                                ),
                                              ),
                                            ),
                                            for (final item in row.programs)
                                              _GuideProgramTile(
                                                program: item,
                                                windowStartUtc: windowStartUtc,
                                                windowEndUtc: windowEndUtc,
                                                pxPerMinute: _pxPerMinute,
                                                rowHighlighted: highlighted,
                                              ),
                                            if (row.programs.isEmpty)
                                              Positioned.fill(
                                                child: Align(
                                                  alignment:
                                                      Alignment.centerLeft,
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 12,
                                                        ),
                                                    child: Text(
                                                      row.loading
                                                          ? 'Loading program data…'
                                                          : row.epgError != null
                                                          ? 'Guide unavailable: ${row.epgError}'
                                                          : 'No program data yet for this channel',
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 13,
                                                        color:
                                                            row.epgError != null
                                                            ? Colors
                                                                  .orangeAccent
                                                            : Colors.white60,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            _buildNowMarker(
                                              left: nowOffset,
                                              compact: false,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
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
    );
  }
}

class _GuideGridPainter extends CustomPainter {
  final int slotMinutes;
  final double pxPerMinute;
  const _GuideGridPainter({
    required this.slotMinutes,
    required this.pxPerMinute,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0x334A5A7A)
      ..strokeWidth = 1;
    final step = slotMinutes * pxPerMinute;
    for (double x = 0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GuideGridPainter oldDelegate) =>
      oldDelegate.slotMinutes != slotMinutes ||
      oldDelegate.pxPerMinute != pxPerMinute;
}

class _GuideProgramTile extends StatefulWidget {
  final LiveTvProgram program;
  final DateTime windowStartUtc;
  final DateTime windowEndUtc;
  final double pxPerMinute;
  final bool rowHighlighted;
  const _GuideProgramTile({
    required this.program,
    required this.windowStartUtc,
    required this.windowEndUtc,
    required this.pxPerMinute,
    required this.rowHighlighted,
  });

  @override
  State<_GuideProgramTile> createState() => _GuideProgramTileState();
}

class _GuideProgramTileState extends State<_GuideProgramTile> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final start = widget.program.start.isBefore(widget.windowStartUtc)
        ? widget.windowStartUtc
        : widget.program.start;
    final end = widget.program.end.isAfter(widget.windowEndUtc)
        ? widget.windowEndUtc
        : widget.program.end;
    final offsetMinutes = start.difference(widget.windowStartUtc).inMinutes;
    final widthMinutes = end
        .difference(start)
        .inMinutes
        .clamp(6, 10000)
        .toDouble();
    final nowUtc = DateTime.now().toUtc();
    final isLiveNow =
        !nowUtc.isBefore(widget.program.start) &&
        nowUtc.isBefore(widget.program.end);
    final emphasized = _hovered || _focused || widget.rowHighlighted;
    final scale = emphasized ? 1.02 : 1.0;
    final borderWidth = isLiveNow ? 1.4 : (emphasized ? 1.3 : 1.0);
    return Positioned(
      left: offsetMinutes * widget.pxPerMinute,
      top: 6,
      bottom: 6,
      width: widthMinutes * widget.pxPerMinute,
      child: Tooltip(
        message:
            '${widget.program.title}\n${_clockText(widget.program.start)} - ${_clockText(widget.program.end)}',
        child: FocusableActionDetector(
          onShowFocusHighlight: (value) => setState(() => _focused = value),
          child: MouseRegion(
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 1, end: scale),
              duration: const Duration(milliseconds: 170),
              curve: Curves.easeOutCubic,
              builder: (context, value, child) => Transform.scale(
                scale: value,
                alignment: Alignment.centerLeft,
                child: child,
              ),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 190),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: isLiveNow
                        ? const [Color(0xFF256B63), Color(0xFF1D4D7A)]
                        : emphasized
                        ? const [Color(0xFF2B4A78), Color(0xFF26426A)]
                        : const [Color(0xFF243C63), Color(0xFF223553)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isLiveNow
                        ? const Color(0xFF82F8EC)
                        : emphasized
                        ? const Color(0xFF7EDAEF)
                        : const Color(0xFF3D5C8E),
                    width: borderWidth,
                  ),
                  boxShadow: emphasized
                      ? const [
                          BoxShadow(
                            color: Color(0x3348D1CC),
                            blurRadius: 12,
                            spreadRadius: 0.5,
                          ),
                        ]
                      : null,
                ),
                child: Text(
                  widget.program.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.3,
                    fontWeight: emphasized ? FontWeight.w800 : FontWeight.w700,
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

class _LiveTvSourcesDialog extends StatefulWidget {
  final List<LiveTvSource> sources;
  final int profileId;
  const _LiveTvSourcesDialog({required this.sources, required this.profileId});

  @override
  State<_LiveTvSourcesDialog> createState() => _LiveTvSourcesDialogState();
}

class _LiveTvSourcesDialogState extends State<_LiveTvSourcesDialog> {
  late List<LiveTvSource> values;
  final LiveTvControlService _controlService = LiveTvControlService();
  String error = '';

  @override
  void initState() {
    super.initState();
    values = List<LiveTvSource>.of(widget.sources);
  }

  List<LiveTvProviderDefinition> _offlineProviders() => const [
    LiveTvProviderDefinition(
      id: 'infolink',
      name: 'Infolink (templated M3U)',
      type: 'templated_m3u',
      enabled: true,
      order: 10,
      hosts: ['infolink.me'],
      templates: {
        'live': 'https://{host}/api/list/{username}/{password}/m3u8/livetv',
        'movies': 'https://{host}/api/list/{username}/{password}/m3u8/movies',
        'series':
            'https://{host}/api/list/{username}/{password}/m3u8/tvshows/{page}',
      },
      defaults: {
        'seriesStartPage': 1,
        'seriesEndPage': 10,
        'epgTemplate': 'https://storage.cablerebel.com/eee/files/utc.xml.gz',
      },
    ),
    LiveTvProviderDefinition(
      id: 'xtream',
      name: 'Xtream Codes (native API)',
      type: 'xtream_api',
      enabled: true,
      order: 20,
      hosts: [
        'http://cf.l7i.asia',
        'http://cf.l7i.cc',
        'http://cf.l7i.co.uk',
        'http://cf.l7i.me',
        'http://cf.l7i.org',
        'http://cf.l7i.net',
        'https://cf.layerseveny.com/',
        'https://cf.layersevenz.com/',
        'https://cf.layersevenw.com/',
      ],
      templates: {'host': 'https://{host}'},
      defaults: {
        'epgTemplate':
            'https://{host}/xmltv.php?username={username}&password={password}',
      },
    ),
  ];
  Future<void> _addManagedSource() async {
    final connection = DeviceConnection.instance.connectionKey;
    var providers = _offlineProviders();
    int revision = 1;
    String providerError = '';
    try {
      final cached = await HomePreferences().liveTvProviderCatalog(
        widget.profileId,
      );
      if (cached != null) {
        final parsed = LiveTvProviderCatalog.fromJson(cached);
        providers = parsed.providers;
        revision = parsed.revision;
      }
    } catch (_) {}
    if (connection.isNotEmpty && DeviceConnection.instance.isConnected) {
      try {
        final catalog = await _controlService.pullProviderCatalog(
          expectedConnection: connection,
        );
        {
          providers = catalog.providers;
          revision = catalog.revision;
          await HomePreferences().saveLiveTvProviderCatalog(widget.profileId, {
            'revision': catalog.revision,
            'providers': catalog.providers
                .map(
                  (item) => {
                    'id': item.id,
                    'name': item.name,
                    'type': item.type,
                    'enabled': item.enabled,
                    'order': item.order,
                    'hosts': item.hosts,
                    'templates': item.templates,
                    'defaults': item.defaults,
                  },
                )
                .toList(),
          });
        }
      } catch (e) {
        providerError =
            'Provider catalog unavailable; using last known published catalog. ${e.toString().replaceFirst('Bad state: ', '')}';
      }
    } else {
      providerError =
          'Connect this device to dashboard to use managed provider definitions.';
    }
    if (providers.isEmpty) {
      if (mounted) {
        setState(() {
          error =
              'No managed providers are enabled or assigned to this '
              'household. Use manual setup or contact your administrator.';
        });
      }
      return;
    }

    final hostChecks = <String, Map<String, dynamic>>{};
    String statusKey(String value) =>
        value.trim().replaceFirst(RegExp(r'/+$'), '');

    if (connection.isNotEmpty && DeviceConnection.instance.isConnected) {
      try {
        final checks = await _controlService.pullProviderHostStatus(
          expectedConnection: connection,
        );
        for (final check in checks) {
          final value = check['host']?.toString() ?? '';
          if (value.isNotEmpty) {
            hostChecks[statusKey(value)] = check;
          }
        }
      } catch (_) {
        // Status failure must not prevent source setup.
      }
    }

    String hostStatus(String value) {
      final check = hostChecks[statusKey(value)];
      if (check == null) return 'Unknown';
      final checked = DateTime.tryParse(
        check['checkedAtUtc']?.toString() ?? '',
      );
      if (checked == null) return 'Unknown';
      final age = DateTime.now().toUtc().difference(checked.toUtc());
      if (age.isNegative || age > const Duration(minutes: 10)) {
        return 'Stale';
      }
      switch (check['status']) {
        case 'online':
          return 'Online';
        case 'degraded':
          return 'Reachable; unverified';
        case 'offline':
          return 'Unavailable';
        default:
          return 'Unknown';
      }
    }

    final name = TextEditingController();
    final importUrl = TextEditingController();
    final host = TextEditingController();
    final username = TextEditingController();
    final password = TextEditingController();
    final seriesStart = TextEditingController(text: '1');
    final seriesEnd = TextEditingController(text: '10');
    String localError = providerError;
    LiveTvProviderDefinition selected = providers.first;
    host.text = selected.hosts.isNotEmpty ? selected.hosts.first : '';
    try {
      if (!mounted) {
        return;
      }
      final saved = await showDialog<LiveTvSource>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: const Text('Quick provider connection'),
            content: SizedBox(
              width: 620,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: selected.id,
                      decoration: const InputDecoration(labelText: 'Provider'),
                      items: providers
                          .map(
                            (item) => DropdownMenuItem(
                              value: item.id,
                              child: Text(item.name),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        final next = providers.firstWhere(
                          (entry) => entry.id == value,
                          orElse: () => selected,
                        );
                        setLocal(() {
                          selected = next;
                          host.text = next.hosts.isNotEmpty
                              ? next.hosts.first
                              : '';
                          seriesStart.text =
                              '${next.defaults['seriesStartPage'] ?? 1}';
                          seriesEnd.text =
                              '${next.defaults['seriesEndPage'] ?? 10}';
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: importUrl,
                      decoration: const InputDecoration(
                        labelText: 'Paste provider URL (optional)',
                        hintText:
                            'Infolink /api/list/... URL or Xtream get.php/player_api.php URL',
                      ),
                      onChanged: (value) {
                        final parsed = parseLiveTvProviderImportUrl(value);
                        if (parsed == null) {
                          return;
                        }
                        host.text = parsed.baseUrl;
                        username.text = parsed.username;
                        password.text = parsed.password;
                        final matching = providers.where(
                          (item) => item.id == parsed.providerId,
                        );
                        if (matching.isNotEmpty) {
                          selected = matching.first;
                        }
                        setLocal(() {
                          localError = '';
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: name,
                      decoration: const InputDecoration(
                        labelText: 'Connection name',
                        hintText: 'My provider',
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (selected.hosts.isNotEmpty) ...[
                      DropdownButtonFormField<String>(
                        key: ValueKey(
                          'provider-host-${selected.id}-${host.text}',
                        ),
                        initialValue: selected.hosts.contains(host.text)
                            ? host.text
                            : null,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Configured provider host',
                        ),
                        items: selected.hosts.toSet().map((value) {
                          return DropdownMenuItem<String>(
                            value: value,
                            child: Row(
                              children: [
                                Icon(
                                  Icons.circle,
                                  size: 10,
                                  color: hostStatus(value) == 'Online'
                                      ? Colors.green
                                      : hostStatus(value) == 'Unavailable'
                                      ? Colors.red
                                      : Colors.grey,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    value,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  hostStatus(value),
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                        onChanged: (value) {
                          if (value != null) {
                            setLocal(() => host.text = value);
                          }
                        },
                      ),
                      const SizedBox(height: 10),
                    ],
                    TextField(
                      controller: host,
                      decoration: const InputDecoration(
                        labelText: 'Provider base URL / custom host',
                        hintText: 'https://provider.example.com',
                      ),
                      onChanged: (_) => setLocal(() {}),
                    ),
                    if (host.text.trim().toLowerCase().startsWith('http://'))
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'This host uses HTTP. Your provider credentials '
                          'will be sent without HTTPS encryption.',
                          style: TextStyle(color: Colors.orangeAccent),
                        ),
                      ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: username,
                      decoration: const InputDecoration(labelText: 'Username'),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: password,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: 'Password'),
                    ),
                    if (selected.isTemplatedM3u) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: seriesStart,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Series page start',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: seriesEnd,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Series page end',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Providers are managed by your dashboard. Host status reflects '
                        'the latest dashboard check, not account or playback validity. '
                        'Unknown or stale status does not prevent connecting.',
                      ),
                    ),
                    if (localError.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          localError,
                          style: const TextStyle(color: Colors.orangeAccent),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  try {
                    final normalizedHost = host.text.trim();
                    final cleanedUser = username.text.trim();
                    final cleanedPass = password.text.trim();
                    if (normalizedHost.isEmpty ||
                        cleanedUser.isEmpty ||
                        cleanedPass.isEmpty) {
                      throw const FormatException(
                        'Enter host, username, and password.',
                      );
                    }
                    final cleanedName = name.text.trim().isEmpty
                        ? selected.name
                        : name.text.trim();
                    final sourceId =
                        'source-${DateTime.now().microsecondsSinceEpoch}';
                    final startPage =
                        int.tryParse(seriesStart.text.trim()) ?? 1;
                    final endPage = int.tryParse(seriesEnd.text.trim()) ?? 10;
                    Navigator.pop(
                      ctx,
                      buildManagedProviderSource(
                        provider: selected,
                        providerRevision: revision,
                        sourceId: sourceId,
                        sourceName: cleanedName,
                        host: normalizedHost,
                        username: cleanedUser,
                        password: cleanedPass,
                        seriesStartPage: startPage,
                        seriesEndPage: endPage,
                      ),
                    );
                  } catch (e) {
                    setLocal(
                      () => localError = e.toString().replaceFirst(
                        'FormatException: ',
                        '',
                      ),
                    );
                  }
                },
                child: const Text('Add provider source'),
              ),
            ],
          ),
        ),
      );
      if (saved == null) {
        return;
      }
      if (!mounted) {
        return;
      }
      setState(() {
        values.add(saved);
      });
    } finally {
      name.dispose();
      importUrl.dispose();
      host.dispose();
      username.dispose();
      password.dispose();
      seriesStart.dispose();
      seriesEnd.dispose();
    }
  }

  Future<void> _edit({LiveTvSource? source}) async {
    final id = source?.id ?? 'source-${DateTime.now().microsecondsSinceEpoch}';
    final name = TextEditingController(text: source?.name ?? '');
    var type = source?.type ?? 'm3u';
    final m3uUrl = TextEditingController(text: source?.m3uUrl ?? '');
    final m3uMoviesUrl = TextEditingController(
      text: source?.m3uMoviesUrl ?? '',
    );
    final m3uSeriesUrls = TextEditingController(
      text: source?.m3uSeriesUrls.join('\n') ?? '',
    );
    final epgUrl = TextEditingController(text: source?.epgUrl ?? '');
    final serverUrl = TextEditingController(text: source?.serverUrl ?? '');
    final username = TextEditingController(text: source?.username ?? '');
    final password = TextEditingController(text: source?.password ?? '');
    String localError = '';
    try {
      final saved = await showDialog<LiveTvSource>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: Text(source == null ? 'Add source' : 'Edit source'),
            content: SizedBox(
              width: 560,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: name,
                      decoration: const InputDecoration(
                        labelText: 'Source name',
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: type,
                      items: const [
                        DropdownMenuItem(
                          value: 'm3u',
                          child: Text('M3U / M3U8 URL'),
                        ),
                        DropdownMenuItem(
                          value: 'xtream',
                          child: Text('Xtream Codes (XC) API'),
                        ),
                      ],
                      onChanged: (value) =>
                          setLocal(() => type = value ?? 'm3u'),
                    ),
                    const SizedBox(height: 10),
                    if (type == 'm3u')
                      Column(
                        children: [
                          TextField(
                            controller: m3uUrl,
                            decoration: const InputDecoration(
                              labelText: 'Live TV M3U URL',
                              hintText: 'https://example.com/livetv.m3u',
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: m3uMoviesUrl,
                            decoration: const InputDecoration(
                              labelText: 'Movies M3U URL (optional)',
                              hintText: 'https://example.com/movies.m3u',
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: m3uSeriesUrls,
                            minLines: 3,
                            maxLines: 6,
                            decoration: const InputDecoration(
                              labelText: 'TV Shows M3U URLs (optional)',
                              hintText:
                                  'One URL per line:\nhttps://example.com/tvshows/1\nhttps://example.com/tvshows/2',
                            ),
                          ),
                        ],
                      ),
                    TextField(
                      controller: epgUrl,
                      decoration: const InputDecoration(
                        labelText: 'EPG XMLTV URL (optional)',
                        hintText: 'https://example.com/guide.xml',
                      ),
                    ),
                    if (type == 'xtream') ...[
                      TextField(
                        controller: serverUrl,
                        decoration: const InputDecoration(
                          labelText: 'Server URL',
                          hintText: 'http://provider.example:8080',
                        ),
                      ),
                      TextField(
                        controller: username,
                        decoration: const InputDecoration(
                          labelText: 'Username',
                        ),
                      ),
                      TextField(
                        controller: password,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'Password',
                        ),
                      ),
                    ],
                    if (localError.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          localError,
                          style: const TextStyle(color: Colors.orangeAccent),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  try {
                    final cleanedName = name.text.trim();
                    if (cleanedName.isEmpty) {
                      throw const FormatException('Enter a source name.');
                    }
                    final next = LiveTvSource.fromJson({
                      'id': id,
                      'name': cleanedName,
                      'type': type,
                      'm3uUrl': type == 'm3u'
                          ? validateLiveTvSourceUrl(m3uUrl.text)
                          : null,
                      'm3uMoviesUrl':
                          type == 'm3u' && m3uMoviesUrl.text.trim().isNotEmpty
                          ? validateLiveTvSourceUrl(m3uMoviesUrl.text)
                          : null,
                      'm3uSeriesUrls': type == 'm3u'
                          ? m3uSeriesUrls.text
                                .split(RegExp(r'[\r\n]+'))
                                .map((line) => line.trim())
                                .where((line) => line.isNotEmpty)
                                .map(validateLiveTvSourceUrl)
                                .toList()
                          : const <String>[],
                      'serverUrl': type == 'xtream'
                          ? validateLiveTvSourceUrl(serverUrl.text)
                          : null,
                      'username': type == 'xtream'
                          ? username.text.trim()
                          : null,
                      'password': type == 'xtream'
                          ? password.text.trim()
                          : null,
                      'epgUrl': epgUrl.text.trim().isEmpty
                          ? null
                          : validateLiveTvSourceUrl(epgUrl.text),
                    });
                    Navigator.pop(ctx, next);
                  } catch (e) {
                    setLocal(
                      () => localError = e.toString().replaceFirst(
                        'FormatException: ',
                        '',
                      ),
                    );
                  }
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );
      if (saved == null) {
        return;
      }
      setState(() {
        final index = values.indexWhere((item) => item.id == saved.id);
        if (index >= 0) {
          values[index] = saved;
        } else {
          values.add(saved);
        }
        error = '';
      });
    } finally {
      name.dispose();
      m3uUrl.dispose();
      m3uMoviesUrl.dispose();
      m3uSeriesUrls.dispose();
      epgUrl.dispose();
      serverUrl.dispose();
      username.dispose();
      password.dispose();
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Live TV sources'),
    content: SizedBox(
      width: 700,
      height: 420,
      child: Column(
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: () => _edit(),
                  icon: const Icon(Icons.add),
                  label: const Text('Add source'),
                ),
                OutlinedButton.icon(
                  onPressed: _addManagedSource,
                  icon: const Icon(Icons.bolt),
                  label: const Text('Quick connect provider'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: values.isEmpty
                ? const Center(
                    child: Text(
                      'No sources configured.\nAdd an M3U or Xtream source.',
                      textAlign: TextAlign.center,
                    ),
                  )
                : ListView(
                    children: [
                      for (final item in values)
                        ListTile(
                          title: Text(item.name),
                          subtitle: Text(
                            item.isXtream
                                ? 'Xtream · ${item.serverUrl}${item.epgUrl == null ? '' : ' · EPG'}${item.providerId == null ? '' : ' · ${item.providerId}'}'
                                : 'M3U · Live${item.m3uMoviesUrl == null ? '' : ' · Movies'}${item.m3uSeriesUrls.isEmpty ? '' : ' · TV Shows(${item.m3uSeriesUrls.length})'}${item.epgUrl == null ? '' : ' · EPG'}${item.providerId == null ? '' : ' · ${item.providerId}'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Wrap(
                            spacing: 4,
                            children: [
                              IconButton(
                                onPressed: () => _edit(source: item),
                                icon: const Icon(Icons.edit),
                                tooltip: 'Edit',
                              ),
                              IconButton(
                                onPressed: () {
                                  setState(() {
                                    values.removeWhere(
                                      (entry) => entry.id == item.id,
                                    );
                                  });
                                },
                                icon: const Icon(Icons.delete_outline),
                                tooltip: 'Delete',
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          if (error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error,
                style: const TextStyle(color: Colors.orangeAccent),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          if (values.map((item) => item.id).toSet().length != values.length) {
            setState(() => error = 'Duplicate source IDs were detected.');
            return;
          }
          Navigator.pop(context, values);
        },
        child: const Text('Save sources'),
      ),
    ],
  );
}


/// Lets a parent add or change the sources of one profile (the Kids profile)
/// without opening Live TV. The change is saved and sent to the household, so
/// it travels with the profile. Returns true when something was saved.
Future<bool> editProfileSources(BuildContext context, int profileId) async {
  final prefs = HomePreferences();
  final current = await prefs.liveTvSources(profileId);
  if (!context.mounted) return false;
  final result = await showDialog<List<LiveTvSource>>(
    context: context,
    builder: (ctx) =>
        _LiveTvSourcesDialog(sources: current, profileId: profileId),
  );
  if (result == null) return false;
  await prefs.saveLiveTvSources(profileId, result);
  final link = DeviceConnection.instance;
  if (link.connectionKey.isNotEmpty && link.isConnected) {
    try {
      await LiveTvControlService().pushConfig(
        expectedConnection: link.connectionKey,
        profileId: profileId,
        sources: result,
        tmdbApiKey: await prefs.tmdbApiKey(profileId),
        profileState: await prefs.liveTvProfileSyncState(profileId),
      );
    } catch (_) {}
  }
  return true;
}
