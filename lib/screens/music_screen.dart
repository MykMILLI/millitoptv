// ignore_for_file: deprecated_member_use, unnecessary_getters_setters

import 'package:millitop_tv/widgets/net_image.dart';
import 'package:flutter/foundation.dart';
import 'package:millitop_tv/services/service_features.dart';
import 'package:millitop_tv/widgets/feature_off_screen.dart';
import 'package:millitop_tv/services/web_proxy.dart';
import 'rooms_screen.dart';
import '../widgets/play_on_button.dart';
import '../services/sound/sound_hub_client.dart';
import '../services/cast/cast_service.dart';
import '../widgets/cast_button.dart';
import 'watch_party_panel.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../services/watch_party/watch_party_service.dart';
import '../services/global_playlists.dart';
import '../widgets/mixed_playlist_picker.dart';
import '../services/device_connection.dart';
import '../services/audio_background_service.dart';
import '../services/group_listening_service.dart';
import '../services/home_preferences.dart';
import '../services/live_tv_control.dart';
import '../services/music_audio_focus.dart';
import '../services/music_queue_order.dart';
import '../services/music_search.dart';
import '../services/music_service.dart';
import '../services/mavae_music_curator.dart';
import '../features/millitop_ai/mavae_access.dart';
import '../widgets/mavae_mark.dart';
import '../services/native_play_errors.dart';
import '../services/playback_performance.dart';
import '../services/music_widget_service.dart';
import '../services/music_mini_player.dart';
import '../services/playback_destinations_service.dart';
import '../services/speaker_discovery_service.dart';
import '../services/sleep_mode.dart';
import '../services/app_log.dart';
import '../theme/millitop_visual_theme.dart';
import 'sleep_mode_panel.dart';

enum _MusicSection {
  home,
  discover,
  songs,
  albums,
  artists,
  playlists,
  favorites,
  radio,
}

enum _NowPlayingPane {
  vinyl,
  artwork,
  lyrics,
  visualizer,
  vinylVisualizer,
  artworkVisualizer,
}

class _MusicPaint {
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
  static Color get warning => _scheme.secondary;
  static Color get overlayLight => _scheme.surface.withAlpha(26);
  static Color get overlaySoft => _scheme.surface.withAlpha(51);
  static Color get overlayMuted => _scheme.surface.withAlpha(102);
  static Color get overlayOpaque => _scheme.surface.withAlpha(204);

  static Color blend(Color a, Color b, double t) => Color.lerp(a, b, t) ?? a;
}

class _NowPlayingTonearmPainter extends CustomPainter {
  const _NowPlayingTonearmPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final metalGradient = LinearGradient(
      begin: Alignment.topRight,
      end: Alignment.bottomLeft,
      colors: [
        _MusicPaint.blend(
          _MusicPaint.onSurface,
          _MusicPaint.accent,
          0.08,
        ).withAlpha(214),
        _MusicPaint.blend(
          _MusicPaint.onSurface,
          _MusicPaint.panel,
          0.35,
        ).withAlpha(168),
        _MusicPaint.blend(
          _MusicPaint.onSurface,
          _MusicPaint.accent,
          0.18,
        ).withAlpha(186),
        _MusicPaint.blend(
          _MusicPaint.onSurface,
          _MusicPaint.panel,
          0.65,
        ).withAlpha(150),
      ],
      stops: [0.0, 0.4, 0.6, 1.0],
    );

    final baseRect = Rect.fromCircle(
      center: Offset(size.width * 0.85, size.height * 0.08),
      radius: size.width * 0.12,
    );

    canvas.drawCircle(
      Offset(size.width * 0.86, size.height * 0.09),
      size.width * 0.12,
      Paint()
        ..color = _MusicPaint.overlayMuted
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );

    canvas.drawCircle(
      Offset(size.width * 0.85, size.height * 0.08),
      size.width * 0.12,
      Paint()
        ..shader = metalGradient.createShader(baseRect)
        ..style = PaintingStyle.fill,
    );

    canvas.drawCircle(
      Offset(size.width * 0.85, size.height * 0.08),
      size.width * 0.08,
      Paint()
        ..color = _MusicPaint.blend(
          _MusicPaint.panel,
          _MusicPaint.onSurface,
          0.5,
        )
        ..style = PaintingStyle.fill,
    );

    final armPath = Path()..moveTo(size.width * 0.85, size.height * 0.08);
    armPath.cubicTo(
      size.width * 0.7,
      size.height * 0.15,
      size.width * 0.4,
      size.height * 0.5,
      size.width * 0.15,
      size.height * 0.82,
    );

    canvas.drawPath(
      armPath.shift(const Offset(2, 2)),
      Paint()
        ..color = _MusicPaint.overlayMuted
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );

    canvas.drawPath(
      armPath,
      Paint()
        ..color = _MusicPaint.blend(
          _MusicPaint.panel,
          _MusicPaint.onSurface,
          0.55,
        )
        ..strokeWidth = 7
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );

    canvas.drawPath(
      armPath,
      Paint()
        ..color = _MusicPaint.blend(
          _MusicPaint.onSurface,
          _MusicPaint.accent,
          0.12,
        )
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );

    final headshellRect = Rect.fromCircle(
      center: Offset(size.width * 0.15, size.height * 0.82),
      radius: size.width * 0.08,
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(size.width * 0.152, size.height * 0.825),
          width: size.width * 0.12,
          height: size.width * 0.14,
        ),
        Radius.circular(size.width * 0.02),
      ),
      Paint()
        ..color = _MusicPaint.overlaySoft
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(size.width * 0.15, size.height * 0.82),
          width: size.width * 0.12,
          height: size.width * 0.14,
        ),
        Radius.circular(size.width * 0.02),
      ),
      Paint()
        ..shader = metalGradient.createShader(headshellRect)
        ..style = PaintingStyle.fill,
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(size.width * 0.15, size.height * 0.87),
          width: size.width * 0.06,
          height: size.width * 0.08,
        ),
        Radius.circular(size.width * 0.01),
      ),
      Paint()
        ..color = _MusicPaint.blend(
          _MusicPaint.panel,
          _MusicPaint.onSurface,
          0.7,
        )
        ..style = PaintingStyle.fill,
    );

    final needlePath = Path()
      ..moveTo(size.width * 0.15, size.height * 0.9)
      ..lineTo(size.width * 0.14, size.height * 0.98);

    canvas.drawPath(
      needlePath,
      Paint()
        ..color = _MusicPaint.blend(
          _MusicPaint.panel,
          _MusicPaint.onSurface,
          0.6,
        )
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke,
    );

    final needleTip = Path()
      ..moveTo(size.width * 0.14, size.height * 0.98)
      ..lineTo(size.width * 0.138, size.height * 0.985)
      ..lineTo(size.width * 0.14, size.height * 0.995)
      ..lineTo(size.width * 0.142, size.height * 0.985)
      ..close();

    canvas.drawPath(
      needleTip,
      Paint()
        ..color = _MusicPaint.blend(
          _MusicPaint.onSurface,
          _MusicPaint.accent,
          0.05,
        )
        ..style = PaintingStyle.fill,
    );

    canvas.drawCircle(
      Offset(size.width * 0.14, size.height * 0.985),
      size.width * 0.008,
      Paint()
        ..color = _MusicPaint.onSurface.withAlpha(153)
        ..style = PaintingStyle.fill,
    );

    canvas.drawCircle(
      Offset(size.width * 0.78, size.height * 0.1),
      size.width * 0.045,
      Paint()
        ..color = _MusicPaint.blend(
          _MusicPaint.panel,
          _MusicPaint.onSurface,
          0.72,
        )
        ..style = PaintingStyle.fill,
    );

    canvas.drawCircle(
      Offset(size.width * 0.78, size.height * 0.1),
      size.width * 0.035,
      Paint()
        ..color = _MusicPaint.blend(
          _MusicPaint.panel,
          _MusicPaint.onSurface,
          0.52,
        )
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _NowPlayingVinylGroovesPainter extends CustomPainter {
  const _NowPlayingVinylGroovesPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxRadius = size.width / 2;

    final groovePaint = Paint()
      ..color = _MusicPaint.overlayLight
      ..strokeWidth = 0.8
      ..style = PaintingStyle.stroke;

    final highlightPaint = Paint()
      ..color = _MusicPaint.onSurface.withAlpha(20)
      ..strokeWidth = 0.5
      ..style = PaintingStyle.stroke;

    for (
      double radius = maxRadius * 0.95;
      radius > maxRadius * 0.24;
      radius -= 2.5
    ) {
      canvas.drawCircle(center, radius, groovePaint);
      canvas.drawCircle(center, radius - 0.5, highlightPaint);
    }

    canvas.drawCircle(
      center,
      maxRadius * 0.04,
      Paint()
        ..color = _MusicPaint.overlayOpaque
        ..style = PaintingStyle.fill,
    );

    canvas.drawCircle(
      center,
      maxRadius * 0.04,
      Paint()
        ..color = _MusicPaint.onSurface.withAlpha(26)
        ..strokeWidth = 1
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

enum _NowPlayingMode { standard, ipod, minimal, drive }

enum _NowPlayingTheme { auto, midnight, neon, warm }

enum _AnimationIntensity { off, low, normal, high }

enum _SongsFilter { all, favorites, mostPlayed }

enum _SongsSort { title, artist, album, plays }

enum _QueueEntryType { context, manual, recommendation }

enum _TrackAction {
  playNow,
  playNext,
  playLast,
  addToQueue,
  share,
  comment,
  report,
  toggleFavorite,
  startRadio,
  addToPlaylist,
  download,
}

enum _RepeatMode { off, all, one }

class _AskMavaeIntent extends Intent {
  const _AskMavaeIntent();
}

/// Runs [run] for a shortcut, except while a text field has focus, so the
/// space bar types a space in the search box instead of pausing the song.
class _UnlessTyping<T extends Intent> extends Action<T> {
  _UnlessTyping(this.run);
  final VoidCallback run;

  bool get _typing {
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus == null) return false;
    return focus.widget is EditableText ||
        focus.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  @override
  bool isEnabled(T intent) => !_typing;

  @override
  Object? invoke(T intent) {
    run();
    return null;
  }
}

class _PlayPauseIntent extends Intent {
  const _PlayPauseIntent();
}

class _NextIntent extends Intent {
  const _NextIntent();
}

class _PreviousIntent extends Intent {
  const _PreviousIntent();
}

class _QueueEntry {
  final String entryId;
  final MusicTrack track;
  final _QueueEntryType type;
  final String? sourceLabel;
  const _QueueEntry({
    required this.entryId,
    required this.track,
    required this.type,
    this.sourceLabel,
  });

  Map<String, dynamic> toJson() => {
    'entryId': entryId,
    'track': track.toJson(),
    'type': type.name,
    'sourceLabel': sourceLabel,
  };

  static _QueueEntry? fromJson(Map<String, dynamic> json) {
    final entryId = json['entryId']?.toString().trim() ?? '';
    final trackRaw = json['track'];
    if (entryId.isEmpty || trackRaw is! Map) {
      return null;
    }
    final typeLabel = json['type']?.toString() ?? _QueueEntryType.context.name;
    final type = _QueueEntryType.values.firstWhere(
      (item) => item.name == typeLabel,
      orElse: () => _QueueEntryType.context,
    );
    try {
      return _QueueEntry(
        entryId: entryId,
        track: MusicTrack.fromJson(Map<String, dynamic>.from(trackRaw)),
        type: type,
        sourceLabel: json['sourceLabel']?.toString(),
      );
    } catch (_) {
      return null;
    }
  }
}

enum _ShareExpiryPreset { never, oneDay, oneWeek, oneMonth }

class _ShareLinkOptions {
  final bool allowDownload;
  final DateTime? expiresAt;
  const _ShareLinkOptions({
    required this.allowDownload,
    required this.expiresAt,
  });
}

class _ShareOptionsDialog extends StatefulWidget {
  final String label;
  const _ShareOptionsDialog({required this.label});

  @override
  State<_ShareOptionsDialog> createState() => _ShareOptionsDialogState();
}

class _ShareOptionsDialogState extends State<_ShareOptionsDialog> {
  _ShareExpiryPreset preset = _ShareExpiryPreset.oneWeek;
  bool allowDownload = true;

  DateTime? get _expiresAt {
    final now = DateTime.now();
    switch (preset) {
      case _ShareExpiryPreset.never:
        return null;
      case _ShareExpiryPreset.oneDay:
        return now.add(const Duration(days: 1));
      case _ShareExpiryPreset.oneWeek:
        return now.add(const Duration(days: 7));
      case _ShareExpiryPreset.oneMonth:
        return now.add(const Duration(days: 30));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Share options'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Allow download'),
              subtitle: const Text(
                'Let recipients save a copy, not just stream it.',
              ),
              value: allowDownload,
              onChanged: (value) => setState(() => allowDownload = value),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<_ShareExpiryPreset>(
              initialValue: preset,
              decoration: const InputDecoration(
                labelText: 'Link expires',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: const [
                DropdownMenuItem(
                  value: _ShareExpiryPreset.never,
                  child: Text('Never'),
                ),
                DropdownMenuItem(
                  value: _ShareExpiryPreset.oneDay,
                  child: Text('In 1 day'),
                ),
                DropdownMenuItem(
                  value: _ShareExpiryPreset.oneWeek,
                  child: Text('In 1 week'),
                ),
                DropdownMenuItem(
                  value: _ShareExpiryPreset.oneMonth,
                  child: Text('In 1 month'),
                ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => preset = value);
                }
              },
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
          onPressed: () => Navigator.pop(
            context,
            _ShareLinkOptions(
              allowDownload: allowDownload,
              expiresAt: _expiresAt,
            ),
          ),
          child: const Text('Create link'),
        ),
      ],
    );
  }
}

class MusicScreen extends StatefulWidget {
  final int profileId;
  final String? initialSection;
  final String? initialQuery;
  final MusicTrack? initialTrack;

  /// Songs to play in this order (a mixed playlist's run of songs).
  final List<MusicTrack>? initialQueue;

  /// Start the saved listening session right away, at the saved position
  /// (used by "Continue Listening" on the home screen).
  final bool resumeSession;
  const MusicScreen({
    super.key,
    required this.profileId,
    this.initialSection,
    this.initialQuery,
    this.initialTrack,
    this.initialQueue,
    this.resumeSession = false,
  });

  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  bool get _hasInitialPlayback =>
      widget.initialTrack != null || (widget.initialQueue?.isNotEmpty ?? false);
  final music = MusicService();
  final liveTvControl = LiveTvControlService();
  final widgetService = const MusicWidgetService();
  final playbackDestinationsService = PlaybackDestinationsService();
  final groupListeningService = GroupListeningService();
  final query = TextEditingController();
  final stationName = TextEditingController();
  final playlistName = TextEditingController();
  final setupServer = TextEditingController();
  final setupUser = TextEditingController();
  final setupPass = TextEditingController();
  final immersiveSearch = TextEditingController();
  final subs = <StreamSubscription<dynamic>>[];
  final pageStorage = PageStorageBucket();

  static Player? _sharedPlayer;
  Player? get player => _sharedPlayer;
  set player(Player? value) => _sharedPlayer = value;
  AnimationController? vinylController;
  MusicServerConfig? config;
  NavidromeClient? client;
  List<MusicTrack> picks = [];
  List<MusicTrack> librarySongs = [];
  List<MusicTrack> recent = [];
  List<MusicTrack> searchResults = [];
  List<MusicStation> stations = [];
  List<MusicTrack> favorites = [];
  List<MusicPlaylist> playlists = [];
  List<MusicTrack> mostPlayed = [];

  /// Playlists Mavae curated for this listener, newest first.
  List<CuratedPlaylist> curated = [];
  bool _mavaeCurating = false;
  Map<String, MusicDownloadEntry> downloadIndex = {};
  Map<String, int> playCounts = {};
  List<_QueueEntry> activeQueue = [];
  List<_QueueEntry> playedQueueHistory = [];
  List<_QueueEntry> removedQueueUndo = [];
  int activeQueueIndex = 0;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  double volume = 100;
  bool loading = true;
  bool loadingLibrary = false;
  bool playing = false;
  bool syncingDownloads = false;
  bool trackLoading = false;
  bool playbackBuffering = false;
  bool shuffleEnabled = false;
  String error = '';
  String playbackError = '';
  String status = '';
  _MusicSection section = _MusicSection.home;
  _NowPlayingPane nowPlayingPane = _NowPlayingPane.vinyl;
  _NowPlayingMode nowPlayingMode = _NowPlayingMode.standard;
  _NowPlayingTheme nowPlayingTheme = _NowPlayingTheme.auto;
  _AnimationIntensity animationIntensity = _AnimationIntensity.normal;
  _SongsFilter songsFilter = _SongsFilter.all;
  _SongsSort songsSort = _SongsSort.title;
  _RepeatMode repeatMode = _RepeatMode.off;
  List<int> stableShuffleOrder = [];
  String queueContextLabel = '';
  List<Map<String, dynamic>> savedQueueSessions = [];
  List<Map<String, dynamic>> sharedQueues = [];
  List<PlaybackDestination> playbackDestinations = [];
  List<SpeakerDevice> discoveredSpeakers = [];
  List<GroupListeningSession> groupSessions = [];
  String activeSharedQueueId = '';
  bool remoteControlMode = false;
  bool reducedMotionOverride = false;
  bool visualizerEnabled = true;
  Timer? miniSyncTimer;
  String plainLyrics = '';
  List<Map<String, dynamic>> timedLyrics = [];
  List<String> credits = [];
  bool loadingLyrics = false;
  bool playerSheetOpen = false;
  // The player sheet is its own route, so it does not rebuild when this
  // screen does. It listens to this instead and always shows what is playing.
  final ValueNotifier<int> _sheetTick = ValueNotifier<int>(0);
  bool immersiveSearchLoading = false;
  List<MusicTrack> immersiveSearchResults = [];
  final selectedTrackIds = <String>{};
  bool multiSelectMode = false;
  final homeSectionOrder = <String>[
    'recents',
    'favorites',
    'mostPlayed',
    'pinned',
  ];
  final pinnedAlbums = <String>{};
  final pinnedArtists = <String>{};
  final pinnedPlaylists = <String>{};
  Map<String, dynamic> publicProfileState = const {};
  String historyVisibility = 'private';
  List<String> followedUsers = const [];
  List<String> blockedSocialUsers = const [];
  List<Map<String, dynamic>> socialFeed = const [];
  List<Map<String, dynamic>> remoteShares = const [];
  List<Map<String, dynamic>> queueInvitationItems = const [];
  Map<String, dynamic> invitationControlState = const {
    'allowInvites': true,
    'invitePolicy': 'everyone',
  };

  /// Track currently opened in [player]; null when the queue was only
  /// restored from a saved session and nothing has been loaded yet.
  String? loadedTrackId;

  /// Where a restored session left off; used the first time Play is pressed.
  Duration resumePosition = Duration.zero;
  int _sessionSaveTick = 0;

  /// Bumped by every play request. Only the newest request may change what
  /// is shown or touch the player once its stream has opened.
  int _playGeneration = 0;

  /// The queue entry that is playing (or was asked for last). The screen
  /// always follows this entry, wherever queue edits, shuffle changes or a
  /// shared queue move it, so the title can't drift onto a neighbour.
  static String? _playingEntryId;

  /// Media URI opened in the player -> the queue entry it plays. The player
  /// is the truth: whatever it really has loaded is what the screen shows.
  static final Map<String, String> _entryByUri = <String, String>{};
  bool _feedingRecommendations = false;

  /// The player this screen's listeners are attached to. The player outlives
  /// the screen, so a reopened screen must attach again.
  Player? _listeningTo;
  Duration _lastPaintedPosition = Duration.zero;
  int _syncedCatalogSignature = 0;
  int _syncedQueueSignature = 0;
  List<MusicTrack> _syncedQueueTracks = const [];
  MusicSearchIndex? _searchIndex;
  List<MusicTrack>? _searchIndexSource;
  int _searchIndexLength = -1;
  Timer? _serverSearchDebounce;
  bool searchingServer = false;
  DateTime? _bufferingSinceUtc;
  String? _recoveringTrackId;
  int _recoveryAttempts = 0;
  String? _endedEarlyTrackId;
  Duration _endedEarlyAt = Duration.zero;
  String _loggedAudioOutput = '';

  /// Records which Android audio output is really in use, once per change,
  /// so a report of silence can be matched to it.
  Future<void> _logAudioOutput(Player activePlayer) async {
    final output = await currentAudioOutput(activePlayer);
    if (output.isEmpty || output == _loggedAudioOutput) {
      return;
    }
    _loggedAudioOutput = output;
    AppLog.event(
      'music.audio_output',
      props: {'profileId': widget.profileId, 'output': output},
    );
  }

  Duration _lastObservedPosition = Duration.zero;
  DateTime? _positionLastChangedAtUtc;
  DateTime? _lastAudioHealthLogAtUtc;

  MusicTrack? get activeTrack {
    if (activeQueue.isEmpty ||
        activeQueueIndex < 0 ||
        activeQueueIndex >= activeQueue.length) {
      return null;
    }
    return activeQueue[activeQueueIndex].track;
  }

  /// Points [activeQueueIndex] at the entry that is really playing: the one
  /// the player has loaded (once it has opened), otherwise the one asked for
  /// last. Returns true when it had to move (caller repaints).
  bool _anchorToPlayer() {
    var entryId = _playingEntryId;
    final active = player;
    if (active != null && !trackLoading) {
      final playlist = active.state.playlist;
      final i = playlist.index;
      if (i >= 0 && i < playlist.medias.length) {
        entryId = _entryByUri[playlist.medias[i].uri] ?? entryId;
      }
    }
    if (entryId == null || activeQueue.isEmpty) {
      return false;
    }
    if (activeQueueIndex >= 0 &&
        activeQueueIndex < activeQueue.length &&
        activeQueue[activeQueueIndex].entryId == entryId) {
      return false;
    }
    final at = activeQueue.indexWhere((entry) => entry.entryId == entryId);
    if (at < 0) {
      return false;
    }
    _logPlaybackAnalytics(
      'music.queue.reanchored',
      details: {'from': activeQueueIndex, 'to': at},
    );
    activeQueueIndex = at;
    _playingEntryId = entryId;
    return true;
  }

  /// The shuffle order re-pointed at the same songs after the queue changed
  /// (positions shift when songs are removed or moved).
  List<int> _remapShuffleOrder(List<_QueueEntry> before, List<_QueueEntry> after) {
    final at = <String, int>{
      for (var i = 0; i < after.length; i++) after[i].entryId: i,
    };
    return [
      for (final i in stableShuffleOrder)
        if (i >= 0 && i < before.length && at[before[i].entryId] != null)
          at[before[i].entryId]!,
    ];
  }

  /// Queue positions in the order they will play (shuffle order when
  /// shuffle is on). Next, previous, auto-advance, Up next and the mini
  /// player all use this, so what comes next is what the screen says.
  List<int> get _playOrder {
    if (shuffleEnabled && stableShuffleOrder.length == activeQueue.length) {
      return stableShuffleOrder;
    }
    return List<int>.generate(activeQueue.length, (i) => i);
  }

  /// The queue position [step] songs away in play order (repeat-all wraps).
  int? _neighbourIndex(int step) {
    if (activeQueue.isEmpty) {
      return null;
    }
    final order = _playOrder;
    final at = order.indexOf(activeQueueIndex);
    if (at < 0) {
      return null;
    }
    final next = at + step;
    if (next >= 0 && next < order.length) {
      return order[next];
    }
    if (repeatMode == _RepeatMode.all) {
      return order[step > 0 ? 0 : order.length - 1];
    }
    return null;
  }

  /// What plays after the current song, in order.
  List<_QueueEntry> get _upcomingEntries {
    final order = _playOrder;
    final at = order.indexOf(activeQueueIndex);
    if (at < 0) {
      return const <_QueueEntry>[];
    }
    return [for (final i in order.skip(at + 1)) activeQueue[i]];
  }

  /// What "Play on…" sends: this song and what is next, from where it is now.
  PlayOnRequest? _playOnRequest() {
    if (activeQueue.isEmpty ||
        activeQueueIndex < 0 ||
        activeQueueIndex >= activeQueue.length) {
      return null;
    }
    return PlayOnRequest(
      tracks: [
        activeQueue[activeQueueIndex].track,
        for (final e in _upcomingEntries.take(99)) e.track,
      ],
      position: position,
    );
  }

  /// What the Cast button sends: the song playing now, then what plays next
  /// in this queue's order (shuffle included), from where it is now.
  CastRequest? _castRequest() {
    if (activeQueue.isEmpty ||
        activeQueueIndex < 0 ||
        activeQueueIndex >= activeQueue.length) {
      return null;
    }
    final entries = <_QueueEntry>[
      activeQueue[activeQueueIndex],
      ..._upcomingEntries.take(49),
    ];
    final items = <CastItem>[];
    for (final entry in entries) {
      final url = entry.track.streamUrl?.trim() ?? '';
      if (url.isEmpty) {
        if (items.isEmpty) {
          // The current song has no address a speaker can fetch.
          return null;
        }
        continue;
      }
      items.add(
        CastItem(
          url: url,
          title: entry.track.title,
          subtitle: entry.track.artist,
          artist: entry.track.artist,
          album: entry.track.album,
          posterUrl: _coverArtUrl(entry.track),
          audioOnly: true,
          duration: entry.track.durationSeconds > 0
              ? Duration(seconds: entry.track.durationSeconds)
              : null,
        ),
      );
    }
    if (items.isEmpty) {
      return null;
    }
    return CastRequest(items: items, position: position);
  }

  /// Moves an Up next item; with shuffle on it reorders the shuffle order.
  Future<void> _reorderUpcoming(int oldIndex, int newIndex) async {
    if (!shuffleEnabled || stableShuffleOrder.length != activeQueue.length) {
      return _reorderQueueEntry(
        oldIndex + activeQueueIndex + 1,
        newIndex + activeQueueIndex + 1,
      );
    }
    if (!_canManageSharedQueue()) {
      setState(
        () => status = 'Only host/moderators can reorder this shared queue.',
      );
      return;
    }
    final at = stableShuffleOrder.indexOf(activeQueueIndex);
    if (at < 0) {
      return;
    }
    final head = stableShuffleOrder.take(at + 1).toList();
    final tail = stableShuffleOrder.skip(at + 1).toList();
    if (oldIndex < 0 || oldIndex >= tail.length) {
      return;
    }
    final moved = tail.removeAt(oldIndex);
    final target = (newIndex > oldIndex ? newIndex - 1 : newIndex).clamp(0, tail.length);
    tail.insert(target, moved);
    setState(() => stableShuffleOrder = [...head, ...tail]);
    unawaited(_savePlaybackSession());
  }

  String get _currentUserId => 'profile-${widget.profileId}';

  void _logPlaybackAnalytics(
    String name, {
    Map<String, Object?> details = const {},
  }) {
    final track = activeTrack;
    AppLog.event(
      name,
      props: {
        'profileId': widget.profileId,
        if (track != null) 'trackId': track.id,
        if (track != null) 'title': track.title,
        'playing': playing,
        'positionMs': position.inMilliseconds,
        'durationMs': duration.inMilliseconds,
        'queueLength': activeQueue.length,
        'queueIndex': activeQueueIndex,
        ...details,
      },
    );
  }

  void _logPlaybackHealthIfNeeded() {
    final now = DateTime.now().toUtc();
    if (playbackBuffering && playing && !trackLoading) {
      _bufferingSinceUtc ??= now;
      if (now.difference(_bufferingSinceUtc!) >= const Duration(seconds: 20)) {
        _bufferingSinceUtc = now;
        unawaited(_recoverStalledPlayback('buffering_stuck'));
      }
    } else {
      _bufferingSinceUtc = null;
    }
    if (!playing || playbackBuffering || trackLoading) {
      _lastObservedPosition = position;
      _positionLastChangedAtUtc = now;
      return;
    }
    if (position != _lastObservedPosition) {
      if (position > _lastObservedPosition + const Duration(seconds: 20)) {
        // Real progress since the last recovery: allow new attempts.
        _recoveryAttempts = 0;
      }
      _lastObservedPosition = position;
      _positionLastChangedAtUtc = now;
      return;
    }
    final unchangedSince = _positionLastChangedAtUtc;
    if (unchangedSince == null) {
      _positionLastChangedAtUtc = now;
      return;
    }
    final stalledFor = now.difference(unchangedSince);
    if (stalledFor < const Duration(seconds: 4)) {
      return;
    }
    final atEnd =
        duration > Duration.zero &&
        position >= duration - const Duration(seconds: 2);
    if (stalledFor >= const Duration(seconds: 8) && !atEnd) {
      _positionLastChangedAtUtc = now;
      unawaited(_recoverStalledPlayback('position_frozen'));
      return;
    }
    final last = _lastAudioHealthLogAtUtc;
    if (last != null && now.difference(last) < const Duration(seconds: 20)) {
      return;
    }
    _lastAudioHealthLogAtUtc = now;
    AppLog.warn(
      LogCategory.playback,
      'Music playback position appears stalled while playing.',
      details: {
        'profileId': widget.profileId,
        'positionMs': position.inMilliseconds,
        'durationMs': duration.inMilliseconds,
        'stallMs': stalledFor.inMilliseconds,
        'trackLoading': trackLoading,
        'buffering': playbackBuffering,
        ..._playerSnapshot(),
      },
    );
    _logPlaybackAnalytics(
      'music.playback.stall',
      details: {'stallMs': stalledFor.inMilliseconds, ..._playerSnapshot()},
    );
  }

  /// What the player itself reports, for diagnosing silence and stalls.
  Map<String, Object?> _playerSnapshot() {
    final state = player?.state;
    return {
      'playerPlaying': state?.playing,
      'playerBuffering': state?.buffering,
      'playerCompleted': state?.completed,
      'playerPositionMs': state?.position.inMilliseconds,
      'playerDurationMs': state?.duration.inMilliseconds,
      'playerVolume': state?.volume,
      'audioFocusHeld': MusicAudioFocus.instance.held,
      'loadedTrackId': loadedTrackId,
      'listenersAttached': identical(_listeningTo, player),
    };
  }

  /// Playback says it is running but nothing is moving (or it has buffered
  /// for too long). Reopening the track at the same position rebuilds the
  /// audio output and the network stream, which is what brings sound back.
  Future<void> _recoverStalledPlayback(String reason) async {
    final track = activeTrack;
    final activePlayer = player;
    if (track == null || activePlayer == null || trackLoading) {
      return;
    }
    if (_recoveringTrackId != track.id) {
      _recoveringTrackId = track.id;
      _recoveryAttempts = 0;
    }
    final snapshot = _playerSnapshot();
    if (_recoveryAttempts >= 3) {
      AppLog.error(
        LogCategory.playback,
        'Music playback could not be recovered after 3 attempts.',
        details: {
          'profileId': widget.profileId,
          'trackId': track.id,
          'title': track.title,
          'reason': reason,
          ...snapshot,
        },
      );
      _logPlaybackAnalytics(
        'music.playback.recovery_gave_up',
        details: {'reason': reason, ...snapshot},
      );
      if (mounted) {
        setState(() {
          playbackError =
              'Playback stopped responding. Tap play to try again, or choose another song.';
        });
      }
      try {
        await activePlayer.pause();
      } catch (_) {}
      return;
    }
    _recoveryAttempts++;
    final resumeFrom = position;
    AppLog.warn(
      LogCategory.playback,
      'Music playback stalled; reopening the track.',
      details: {
        'profileId': widget.profileId,
        'trackId': track.id,
        'title': track.title,
        'reason': reason,
        'attempt': _recoveryAttempts,
        'resumeFromMs': resumeFrom.inMilliseconds,
        ...snapshot,
      },
    );
    _logPlaybackAnalytics(
      'music.playback.recovery',
      details: {'reason': reason, 'attempt': _recoveryAttempts, ...snapshot},
    );
    if (mounted) {
      setState(() => trackLoading = true);
    }
    try {
      // Stopping releases the audio output so the reopen gets a fresh one.
      await activePlayer.stop();
    } catch (_) {}
    await _playTrack(
      _withFreshStream(track),
      queue: activeQueue,
      queueIndex: activeQueueIndex,
      startAt: resumeFrom,
      recovering: true,
    );
  }

  @override
  void initState() {
    super.initState();
    MusicMiniPlayerService.instance.hideMini();
    MusicMiniPlayerService.instance.screenOwner = this;
    AudioBackgroundService.instance.onPlayRequested = _playFromMediaSession;
    AudioBackgroundService.instance.onPauseRequested = _pausePlayback;
    AudioBackgroundService.instance.onStopRequested = _stopFromMediaSession;
    AudioBackgroundService.instance.onSkipNextRequested = _playNextTrackInQueue;
    AudioBackgroundService.instance.onSkipPreviousRequested =
        _playPreviousTrackInQueue;
    AudioBackgroundService.instance.onPlayMediaIdRequested =
        _playFromAndroidAutoMediaId;
    AudioBackgroundService.instance.onPlayQueueRequested = _playFromList;
    AudioBackgroundService.instance.onSeekRequested = (target) async {
      final activePlayer = player;
      if (activePlayer == null) {
        return;
      }
      await activePlayer.seek(target);
    };
    WidgetsBinding.instance.addObserver(this);
    query.addListener(_onSearchChanged);
    vinylController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 5200),
    );
    unawaited(_load());
    if (player != null || MusicMiniPlayerService.instance.player != null) {
      // Music is already running (mini player or car): show it live. After
      // this frame, because attaching notifies the mini player's listeners.
      scheduleMicrotask(() {
        if (mounted) {
          unawaited(_ensurePlayer());
        }
      });
    }
    miniSyncTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _anchorToPlayer()) {
        setState(() {});
      }
      _syncMiniPlayerFromState();
      _logPlaybackHealthIfNeeded();
      // Keep the saved position fresh so "Continue Listening" resumes close
      // to where playback actually stopped.
      if (playing && ++_sessionSaveTick % 10 == 0) {
        unawaited(_savePlaybackSession());
      }
    });
  }

  @override
  void dispose() {
    AudioBackgroundService.instance.onPlayRequested = null;
    AudioBackgroundService.instance.onPauseRequested = null;
    AudioBackgroundService.instance.onStopRequested = null;
    AudioBackgroundService.instance.onSkipNextRequested = null;
    AudioBackgroundService.instance.onSkipPreviousRequested = null;
    AudioBackgroundService.instance.onPlayMediaIdRequested = null;
    AudioBackgroundService.instance.onPlayQueueRequested = null;
    AudioBackgroundService.instance.onSeekRequested = null;
    WidgetsBinding.instance.removeObserver(this);
    query.removeListener(_onSearchChanged);
    query.dispose();
    stationName.dispose();
    playlistName.dispose();
    setupServer.dispose();
    setupUser.dispose();
    setupPass.dispose();
    immersiveSearch.dispose();
    for (final sub in subs) {
      unawaited(sub.cancel());
    }
    _listeningTo = null;
    _serverSearchDebounce?.cancel();
    miniSyncTimer?.cancel();
    DeviceConnection.instance.setMediaActive('music', false);
    unawaited(_savePlaybackSession());
    unawaited(_persistUiState());
    _syncMiniPlayerFromState(showMini: activeQueue.isNotEmpty);
    // From here the mini player advances the queue.
    if (identical(MusicMiniPlayerService.instance.screenOwner, this)) {
      MusicMiniPlayerService.instance.screenOwner = null;
    }
    vinylController?.dispose();
    _sheetTick.dispose();
    super.dispose();
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    if (!playerSheetOpen) return;
    final phase = WidgetsBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.transientCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _sheetTick.value++;
      });
    } else {
      _sheetTick.value++;
    }
  }

  Widget _livePlayerSheet() => ValueListenableBuilder<int>(
    valueListenable: _sheetTick,
    builder: (context, _, __) => _mobilePlayerSheet(),
  );

  void _syncMiniPlayerFromState({bool showMini = false}) {
    // Pushing the whole queue to Android every second made the app stutter;
    // it is only sent when the queue, its order or the library changes.
    // Everything outside this screen (mini player, notification, car) gets
    // the queue in PLAY order, so it advances to the same song this screen
    // shows as Up next, also with shuffle on.
    final order = _playOrder;
    final queueSignature = Object.hash(
      Object.hashAll(activeQueue.map((item) => item.track.id)),
      Object.hashAll(order),
    );
    if (queueSignature != _syncedQueueSignature ||
        _syncedQueueTracks.length != activeQueue.length) {
      _syncedQueueSignature = queueSignature;
      _syncedQueueTracks = [for (final i in order) activeQueue[i].track];
    }
    final playPosition = order.indexOf(activeQueueIndex).clamp(
      0,
      order.isEmpty ? 0 : order.length - 1,
    );
    final catalogSignature = Object.hash(
      queueSignature,
      playPosition,
      Object.hashAll(librarySongs.take(250).map((track) => track.id)),
    );
    if (catalogSignature != _syncedCatalogSignature) {
      _syncedCatalogSignature = catalogSignature;
      AudioBackgroundService.instance.updateBrowseCatalog(
        queueItems: _syncedQueueTracks.map(_mediaItemForTrack).toList(),
        libraryItems: librarySongs.take(250).map(_mediaItemForTrack).toList(),
        queueIndex: playPosition,
      );
    }

    final activePlayer = player;
    if (activePlayer == null) {
      return;
    }
    MusicMiniPlayerService.instance.syncFromMusicScreen(
      player: activePlayer,
      queue: _syncedQueueTracks,
      queueIndex: playPosition,
      librarySongs: librarySongs,
      playing: playing,
      position: position,
      duration: duration,
      config: config,
      loadedTrackId: loadedTrackId,
    );
    if (showMini) {
      MusicMiniPlayerService.instance.showMini();
    } else {
      MusicMiniPlayerService.instance.hideMini();
    }
  }

  MediaItem _mediaItemForTrack(MusicTrack track) {
    return MediaItem(
      id: track.id,
      title: track.title,
      artist: track.artist,
      album: track.album,
      duration: track.durationSeconds > 0
          ? Duration(seconds: track.durationSeconds)
          : null,
      artUri: _coverArtUrl(track) == null
          ? null
          : Uri.tryParse(_coverArtUrl(track)!),
      playable: true,
    );
  }

  Future<void> _playFromAndroidAutoMediaId(String mediaId) async {
    _logPlaybackAnalytics(
      'music.android_auto.play_media_id',
      details: {'mediaId': mediaId},
    );
    final queueTracks = activeQueue.map((item) => item.track).toList();
    final queueIndex = queueTracks.indexWhere((track) => track.id == mediaId);
    if (queueIndex >= 0) {
      await _playFromList(queueTracks, queueIndex);
      return;
    }
    final libraryIndex = librarySongs.indexWhere(
      (track) => track.id == mediaId,
    );
    if (libraryIndex >= 0) {
      await _playFromList(librarySongs, libraryIndex);
      return;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshFavoritesFromServerIfConnected(silent: true));
    }
  }

  Future<Player> _ensurePlayer() async {
    Player? active = MusicMiniPlayerService.instance.player ?? player;
    if (active == null) {
      try {
        MediaKit.ensureInitialized();
        active = Player();
      } catch (_) {
        throw StateError(
          'Music playback could not start on this device. Please restart the app and try again.',
        );
      }
      try {
        await applyMusicPlaybackSetup(active);
      } catch (error) {
        AppLog.warn(
          LogCategory.playback,
          'Music player setup was only partly applied.',
          error: error,
        );
      }
    }
    player = active;
    if (identical(_listeningTo, active)) {
      return active;
    }
    // The player keeps running after this screen closes (mini player, car),
    // but the screen's listeners do not. Attach them again every time, or
    // the title, position and auto-advance stop following the player.
    for (final sub in subs) {
      unawaited(sub.cancel());
    }
    subs.clear();
    _listeningTo = active;
    final created = active;
    final shared = MusicMiniPlayerService.instance;
    if (identical(shared.player, created) && shared.loadedTrackId != null) {
      loadedTrackId = shared.loadedTrackId;
    }
    playing = created.state.playing;
    position = created.state.position;
    _lastPaintedPosition = position;
    if (created.state.duration > Duration.zero) {
      duration = created.state.duration;
    }
    playbackBuffering = created.state.buffering;
    if (playing) {
      vinylController?.repeat();
    }
    _logPlaybackAnalytics('music.player.attached', details: _playerSnapshot());
    subs.add(
      created.stream.position.listen((value) {
        if (mounted) {
          position = value;
          // Repainting this whole screen on every position tick made it
          // stutter; the clock and slider only need two updates a second.
          final moved = (value - _lastPaintedPosition).inMilliseconds.abs();
          if (moved >= 500) {
            _lastPaintedPosition = value;
            setState(() {});
          }
          AudioBackgroundService.instance.updatePlayback(
            playing: playing,
            position: position,
            duration: duration,
            buffering: trackLoading || playbackBuffering,
          );
        }
      }),
    );
    subs.add(
      created.stream.duration.listen((value) {
        if (mounted) {
          setState(() => duration = value);
          AudioBackgroundService.instance.updatePlayback(
            playing: playing,
            position: position,
            duration: duration,
            buffering: trackLoading || playbackBuffering,
          );
        }
      }),
    );
    subs.add(
      created.stream.playing.listen((value) {
        if (mounted) {
          setState(() => playing = value);
          DeviceConnection.instance.setMediaActive('music', value);
          if (value) {
            vinylController?.repeat();
          } else {
            vinylController?.stop();
          }
          _logPlaybackAnalytics(
            'music.playback.playing_changed',
            details: {'playing': value},
          );
          AudioBackgroundService.instance.updatePlayback(
            playing: playing,
            position: position,
            duration: duration,
            buffering: trackLoading || playbackBuffering,
          );
        }
      }),
    );
    subs.add(
      created.stream.buffering.listen((value) {
        if (!mounted) {
          return;
        }
        setState(() => playbackBuffering = value);
        _logPlaybackAnalytics(
          value
              ? 'music.playback.buffering_start'
              : 'music.playback.buffering_end',
        );
        if (value) {
          AppLog.warn(
            LogCategory.playback,
            'Music playback entered buffering state.',
            details: {
              'profileId': widget.profileId,
              'positionMs': position.inMilliseconds,
              'durationMs': duration.inMilliseconds,
            },
          );
        }
        AudioBackgroundService.instance.updatePlayback(
          playing: playing,
          position: position,
          duration: duration,
          buffering: trackLoading || playbackBuffering,
        );
      }),
    );
    subs.add(
      created.stream.error.listen((message) {
        if (!mounted) {
          return;
        }
        // The player reports every error-level log line here. Most are not
        // failures, and treating them as one showed "playback failed" and a
        // paused state while the song carried on playing.
        final kind = classifyNativePlayError(message);
        if (kind != NativePlayError.fatal) {
          if (kind == NativePlayError.transient) {
            AppLog.warn(
              LogCategory.playback,
              'Music player reported a problem it may recover from.',
              error: message,
              details: {'profileId': widget.profileId, ..._playerSnapshot()},
            );
          } else {
            AppLog.debug(
              LogCategory.playback,
              'Music player notice (not a failure)',
              details: {'message': message.toString()},
            );
          }
          return;
        }
        final stillPlaying = created.state.playing;
        setState(() {
          playbackError = 'Music playback failed: $message';
          playing = stillPlaying;
          playbackBuffering = false;
          trackLoading = false;
        });
        DeviceConnection.instance.setMediaActive('music', stillPlaying);
        AppLog.error(
          LogCategory.playback,
          'Music playback stream error',
          error: message,
          details: {
            'profileId': widget.profileId,
            'positionMs': position.inMilliseconds,
            'durationMs': duration.inMilliseconds,
            ..._playerSnapshot(),
          },
        );
        _logPlaybackAnalytics(
          'music.playback.error',
          details: {'error': message.toString()},
        );
        AudioBackgroundService.instance.updatePlayback(
          playing: stillPlaying,
          position: position,
          duration: duration,
          buffering: false,
        );
      }),
    );
    subs.add(
      created.stream.playlist.listen((_) {
        // A new track in the player: make sure the title and queue follow it.
        if (mounted && _anchorToPlayer()) {
          setState(() {});
          _syncMiniPlayerFromState();
        }
      }),
    );
    subs.add(
      created.stream.volume.listen((value) {
        if (mounted) {
          setState(() => volume = value.clamp(0, 100).toDouble());
        }
      }),
    );
    subs.add(
      created.stream.completed.listen((done) {
        if (!done) {
          return;
        }
        if (trackLoading) {
          // Another track is already opening (a tap, a skip or a
          // recovery); advancing as well would skip past it.
          _logPlaybackAnalytics(
            'music.playback.completed_ignored',
            details: {'reason': 'track_loading'},
          );
          return;
        }
        final track = activeTrack;
        final length = duration > Duration.zero
            ? duration
            : Duration(seconds: track?.durationSeconds ?? 0);
        if (playbackEndedEarly(position: position, length: length)) {
          final sameSpot =
              _endedEarlyTrackId == track?.id &&
              (position - _endedEarlyAt).inSeconds.abs() <= 3;
          _endedEarlyTrackId = track?.id;
          _endedEarlyAt = position;
          if (!sameSpot) {
            // A dropped connection also reports "finished". Carry on from
            // where the song stopped instead of skipping to the next one.
            _logPlaybackAnalytics(
              'music.playback.ended_early',
              details: {
                'lengthMs': length.inMilliseconds,
                ..._playerSnapshot(),
              },
            );
            unawaited(_recoverStalledPlayback('ended_early'));
            return;
          }
          // It stopped at the same place again: the file really is
          // shorter than its listed length, so move on.
          _logPlaybackAnalytics(
            'music.playback.shorter_than_listed',
            details: {'lengthMs': length.inMilliseconds},
          );
        }
        _logPlaybackAnalytics('music.playback.completed');
        unawaited(_handleTrackCompleted());
      }),
    );
    _syncMiniPlayerFromState();
    return created;
  }

  List<MusicTrack> get _libraryTracks {
    final deduped = <String, MusicTrack>{};
    void addItems(List<MusicTrack> values) {
      for (final value in values) {
        deduped[value.id] = value;
      }
    }

    addItems(picks);
    addItems(librarySongs);
    addItems(recent);
    addItems(searchResults);
    addItems(favorites);
    addItems(mostPlayed);
    addItems(activeQueue.map((item) => item.track).toList());
    for (final station in stations) {
      addItems(station.queue);
    }
    for (final playlist in playlists) {
      addItems(playlist.tracks);
    }
    return deduped.values.toList();
  }

  Map<String, List<MusicTrack>> get _albums {
    final values = <String, List<MusicTrack>>{};
    for (final track in _libraryTracks) {
      values.putIfAbsent(track.album, () => []).add(track);
    }
    return values;
  }

  Map<String, List<MusicTrack>> get _artists {
    final values = <String, List<MusicTrack>>{};
    for (final track in _libraryTracks) {
      values.putIfAbsent(track.artist, () => []).add(track);
    }
    return values;
  }

  bool _isFavorite(String id) => favorites.any((item) => item.id == id);
  bool _hasDownload(String id) => downloadIndex.containsKey(id);

  List<_QueueEntry> _entriesFromTracks(
    List<MusicTrack> tracks, {
    _QueueEntryType type = _QueueEntryType.context,
    String? sourceLabel,
  }) {
    return tracks
        .map(
          (track) => _QueueEntry(
            entryId: const Uuid().v4(),
            track: track,
            type: type,
            sourceLabel: sourceLabel,
          ),
        )
        .toList();
  }

  void _normalizeQueueState() {
    if (activeQueue.isEmpty) {
      activeQueueIndex = 0;
      stableShuffleOrder = [];
      return;
    }
    if (activeQueueIndex < 0) {
      activeQueueIndex = 0;
    }
    if (activeQueueIndex >= activeQueue.length) {
      activeQueueIndex = activeQueue.length - 1;
    }
    stableShuffleOrder = stableShuffleOrder
        .where((item) => item >= 0 && item < activeQueue.length)
        .toSet()
        .toList();
    if (shuffleEnabled && stableShuffleOrder.length != activeQueue.length) {
      // Keep the order people already see; new songs join at the end in a
      // random order (re-shuffling everything made Up next jump around).
      final present = stableShuffleOrder.toSet();
      final missing = [
        for (var i = 0; i < activeQueue.length; i++)
          if (!present.contains(i)) i,
      ]..shuffle(math.Random(activeQueue.length + 31));
      stableShuffleOrder = [...stableShuffleOrder, ...missing];
    }
  }

  Map<String, dynamic> _queueSnapshot({String? name}) {
    return {
      'id': const Uuid().v4(),
      if (name != null) 'name': name,
      'queueEntries': activeQueue.map((item) => item.toJson()).toList(),
      'index': activeQueueIndex,
      'positionMs': position.inMilliseconds,
      'shuffleEnabled': shuffleEnabled,
      'shuffleOrder': stableShuffleOrder,
      'repeatMode': repeatMode.name,
      'playedHistoryEntries': playedQueueHistory
          .map((item) => item.toJson())
          .toList(),
      'queueContextLabel': queueContextLabel,
      'savedAtUtc': DateTime.now().toUtc().toIso8601String(),
    };
  }

  Future<void> _applyQueueSnapshot(Map<String, dynamic> snapshot) async {
    final entriesRaw = snapshot['queueEntries'];
    if (entriesRaw is! List || entriesRaw.isEmpty) {
      throw const FormatException('Queue snapshot is missing queue entries.');
    }
    final nextQueue = <_QueueEntry>[];
    for (final entry in entriesRaw) {
      if (entry is! Map) {
        continue;
      }
      final parsed = _QueueEntry.fromJson(Map<String, dynamic>.from(entry));
      if (parsed != null) {
        nextQueue.add(parsed);
      }
    }
    if (nextQueue.isEmpty) {
      throw const FormatException('Queue snapshot has no valid tracks.');
    }
    final rawIndex = int.tryParse(snapshot['index']?.toString() ?? '') ?? 0;
    final nextIndex = rawIndex.clamp(0, nextQueue.length - 1);
    final shuffleRaw = snapshot['shuffleOrder'];
    final nextShuffle = <int>[];
    if (shuffleRaw is List) {
      for (final item in shuffleRaw) {
        final parsed = int.tryParse(item.toString());
        if (parsed != null && parsed >= 0 && parsed < nextQueue.length) {
          nextShuffle.add(parsed);
        }
      }
    }
    final historyRaw = snapshot['playedHistoryEntries'];
    final nextHistory = <_QueueEntry>[];
    if (historyRaw is List) {
      for (final item in historyRaw) {
        if (item is! Map) {
          continue;
        }
        final parsed = _QueueEntry.fromJson(Map<String, dynamic>.from(item));
        if (parsed != null) {
          nextHistory.add(parsed);
        }
      }
    }
    final repeatLabel =
        snapshot['repeatMode']?.toString() ?? _RepeatMode.off.name;
    final nextRepeat = _RepeatMode.values.firstWhere(
      (item) => item.name == repeatLabel,
      orElse: () => _RepeatMode.off,
    );
    final resumeMs =
        int.tryParse(snapshot['positionMs']?.toString() ?? '') ?? 0;
    setState(() {
      activeQueue = nextQueue;
      activeQueueIndex = nextIndex;
      shuffleEnabled = snapshot['shuffleEnabled'] == true;
      stableShuffleOrder = nextShuffle;
      repeatMode = nextRepeat;
      playedQueueHistory = nextHistory;
      queueContextLabel = snapshot['queueContextLabel']?.toString() ?? '';
      status = 'Queue session loaded.';
    });
    _normalizeQueueState();
    await _playTrack(
      activeQueue[activeQueueIndex].track,
      queue: activeQueue,
      queueIndex: activeQueueIndex,
    );
    final activePlayer = player;
    if (activePlayer != null && resumeMs > 0) {
      final seekMs = resumeMs.clamp(0, duration.inMilliseconds);
      await activePlayer.seek(Duration(milliseconds: seekMs));
    }
    unawaited(_savePlaybackSession());
  }

  bool _canManageSharedQueue() {
    if (activeSharedQueueId.trim().isEmpty) {
      return true;
    }
    final shared = sharedQueues.firstWhere(
      (item) => item['id']?.toString() == activeSharedQueueId,
      orElse: () => const <String, dynamic>{},
    );
    if (shared.isEmpty) {
      return true;
    }
    final hostProfileId = int.tryParse(
      shared['hostProfileId']?.toString() ?? '',
    );
    final moderatorsRaw = shared['moderatorProfileIds'];
    final moderators = <int>{};
    if (moderatorsRaw is List) {
      for (final item in moderatorsRaw) {
        final parsed = int.tryParse(item.toString());
        if (parsed != null) {
          moderators.add(parsed);
        }
      }
    }
    return hostProfileId == widget.profileId ||
        moderators.contains(widget.profileId);
  }

  Future<void> _refreshQueueCollaboration() async {
    savedQueueSessions = await music.savedQueues(widget.profileId);
    sharedQueues = await music.sharedQueues(widget.profileId);
    if (!mounted) {
      return;
    }
    setState(() {});
  }

  Future<void> _refreshDownloads() async {
    final saved = await music.downloads(widget.profileId);
    if (!mounted) {
      return;
    }
    setState(() {
      downloadIndex = {for (final item in saved) item.trackId: item};
    });
  }

  Future<void> _downloadTrack(MusicTrack track) async {
    if (syncingDownloads) {
      return;
    }
    setState(() {
      syncingDownloads = true;
      status = 'Downloading ${track.title}...';
    });
    try {
      await music.downloadTrack(widget.profileId, track);
      await _refreshDownloads();
      setState(() => status = 'Downloaded ${track.title}');
    } catch (_) {
      setState(() {
        playbackError = 'Download failed for ${track.title}.';
      });
    } finally {
      if (mounted) {
        setState(() => syncingDownloads = false);
      }
    }
  }

  String _lastSearchText = '';

  /// A searchable copy of the library, rebuilt only when the library changes.
  MusicSearchIndex _localSearchIndex() {
    if (librarySongs.isEmpty) {
      // The full library has not loaded yet: search what is on screen.
      return MusicSearchIndex(_libraryTracks);
    }
    if (!identical(_searchIndexSource, librarySongs) ||
        _searchIndexLength != librarySongs.length) {
      _searchIndexSource = librarySongs;
      _searchIndexLength = librarySongs.length;
      _searchIndex = MusicSearchIndex(librarySongs);
    }
    return _searchIndex!;
  }

  void _onSearchChanged() {
    final text = query.text.trim();
    if (text == _lastSearchText) {
      // The cursor moved; the words did not change.
      return;
    }
    _lastSearchText = text;
    unawaited(_persistUiState());
    _serverSearchDebounce?.cancel();
    if (text.length < 2) {
      if ((searchResults.isNotEmpty || searchingServer) && mounted) {
        setState(() {
          searchResults = [];
          searchingServer = false;
        });
      }
      return;
    }
    // Matches from the library on this device appear with each letter. The
    // server is asked afterwards and only adds what the device did not have.
    final watch = Stopwatch()..start();
    final local = _localSearchIndex().search(text, limit: 60);
    final localMs = watch.elapsedMilliseconds;
    final askServer = client != null;
    if (mounted) {
      setState(() {
        searchResults = local;
        searchingServer = askServer;
      });
    }
    if (!askServer) {
      _logSearch(text, local: local.length, server: -1, localMs: localMs);
      return;
    }
    _serverSearchDebounce = Timer(
      const Duration(milliseconds: 350),
      () => unawaited(_search(text, local, localMs)),
    );
  }

  void _logSearch(
    String text, {
    required int local,
    required int server,
    required int localMs,
    int? serverMs,
    String? serverError,
  }) {
    final found = local + (server > 0 ? server : 0);
    AppLog.event(
      found == 0 ? 'music.search.no_results' : 'music.search',
      props: {
        'profileId': widget.profileId,
        'chars': text.length,
        'local': local,
        'server': server,
        'localMs': localMs,
        'librarySize': librarySongs.length,
        if (serverMs != null) 'serverMs': serverMs,
        if (serverError != null) 'serverError': serverError,
        // The words are only recorded when nothing was found, so a missed
        // song can be explained.
        if (found == 0)
          'query': text.length > 80 ? text.substring(0, 80) : text,
      },
    );
  }

  Future<void> _syncProfileState() async {
    final key = DeviceConnection.instance.connectionKey;
    if (key.isEmpty || !DeviceConnection.instance.isConnected) {
      return;
    }
    try {
      await liveTvControl.pushConfig(
        expectedConnection: key,
        profileId: widget.profileId,
        sources: await HomePreferences().liveTvSources(widget.profileId),
        tmdbApiKey: await HomePreferences().tmdbApiKey(widget.profileId),
        profileState: await HomePreferences().liveTvProfileSyncState(
          widget.profileId,
        ),
      );
    } catch (_) {}
  }

  Future<void> _persistUiState() async {
    try {
      await music.saveUiState(widget.profileId, {
        'section': section.name,
        'query': query.text.trim(),
        'remoteControlMode': remoteControlMode,
      });
      await music.saveHomeSections(widget.profileId, homeSectionOrder);
      await music.savePins(widget.profileId, {
        'albums': pinnedAlbums.toList(),
        'artists': pinnedArtists.toList(),
        'playlists': pinnedPlaylists.toList(),
      });
      await _syncProfileState();
    } catch (_) {}
  }

  Future<void> _load() async {
    try {
      config = await music.config(widget.profileId);
      stations = await music.stations(widget.profileId);
      recent = await music.recentlyPlayed(widget.profileId);
      favorites = await music.favorites(widget.profileId);
      playlists = await music.playlists(widget.profileId);
      curated = await MavaeCuratedStore.instance.list(widget.profileId);
      playCounts = await music.playCounts(widget.profileId);
      mostPlayed = await music.mostPlayed(widget.profileId, limit: 12);
      savedQueueSessions = await music.savedQueues(widget.profileId);
      sharedQueues = await music.sharedQueues(widget.profileId);
      playbackDestinations = await playbackDestinationsService.list(
        widget.profileId,
      );
      groupSessions = await groupListeningService.sessions(widget.profileId);
      final savedUi = await music.uiState(widget.profileId);
      final savedSections = await music.homeSections(widget.profileId);
      final savedPins = await music.pins(widget.profileId);
      librarySongs = await music.loadLibraryCache(widget.profileId);
      final savedDownloads = await music.downloads(widget.profileId);
      downloadIndex = {for (final item in savedDownloads) item.trackId: item};
      await _loadSocialState();
      homeSectionOrder
        ..clear()
        ..addAll(savedSections);
      pinnedAlbums
        ..clear()
        ..addAll(savedPins['albums'] ?? const <String>[]);
      pinnedArtists
        ..clear()
        ..addAll(savedPins['artists'] ?? const <String>[]);
      pinnedPlaylists
        ..clear()
        ..addAll(savedPins['playlists'] ?? const <String>[]);
      final savedSection = savedUi['section']?.toString();
      if (savedSection != null) {
        final restored = _MusicSection.values.firstWhere(
          (item) => item.name == savedSection,
          orElse: () => _MusicSection.home,
        );
        section = restored;
      }
      // The last search is not restored: results now show on every tab,
      // and opening Music should land on its home, not an old search.
      remoteControlMode = savedUi['remoteControlMode'] == true;
      final deepSection = widget.initialSection?.trim();
      if (deepSection != null && deepSection.isNotEmpty) {
        section = _MusicSection.values.firstWhere(
          (item) => item.name.toLowerCase() == deepSection.toLowerCase(),
          orElse: () => section,
        );
      }
      final deepQuery = widget.initialQuery?.trim();
      if (deepQuery != null && deepQuery.isNotEmpty) {
        query.text = deepQuery;
      }
      if (config != null) {
        final nav = NavidromeClient(config!);
        client = nav;
        // Everything saved on the device is shown straight away. The server
        // is refreshed in the background, so a slow or dropped mobile
        // connection never blocks the screen or hides a cached library.
        if (!_hasInitialPlayback) {
          unawaited(_restorePlaybackSession());
        }
        loadingLibrary = true;
        unawaited(_refreshFromServer(nav));
      }
      if (!mounted) {
        return;
      }

      setState(() {
        loading = false;
        error = '';
      });
      _syncMiniPlayerFromState();
      final initialTrack = widget.initialTrack;
      if (initialTrack != null) {
        final refreshed = MusicTrack(
          id: initialTrack.id,
          title: initialTrack.title,
          artist: initialTrack.artist,
          album: initialTrack.album,
          genre: initialTrack.genre,
          year: initialTrack.year,
          durationSeconds: initialTrack.durationSeconds,
          coverArtId: initialTrack.coverArtId,
          streamUrl:
              client?.streamUri(initialTrack.id).toString() ??
              initialTrack.streamUrl,
        );
        await _playTrack(refreshed);
      }
      final queue = widget.initialQueue;
      if (initialTrack == null && queue != null && queue.isNotEmpty) {
        final tracks = [
          for (final track in queue)
            MusicTrack(
              id: track.id,
              title: track.title,
              artist: track.artist,
              album: track.album,
              genre: track.genre,
              year: track.year,
              durationSeconds: track.durationSeconds,
              coverArtId: track.coverArtId,
              streamUrl:
                  client?.streamUri(track.id).toString() ?? track.streamUrl,
            ),
        ];
        await _playFromList(tracks, 0);
        queueContextLabel = 'Playlist';
      }
    } catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        loading = false;
        error = e.toString().replaceFirst('Bad state: ', '');
      });
    }
  }

  /// Brings playlists, favourites, picks and the full library up to date
  /// from the server after the saved copies are already on screen.
  Future<void> _refreshFromServer(NavidromeClient nav) async {
    final watch = Stopwatch()..start();
    try {
      await nav.ping();
    } catch (error) {
      AppLog.warn(
        LogCategory.playback,
        'Music server could not be reached; showing saved music.',
        error: error,
        details: {
          'profileId': widget.profileId,
          'ms': watch.elapsedMilliseconds,
          'cachedSongs': librarySongs.length,
        },
      );
      if (!mounted) {
        return;
      }
      final nothingSaved =
          librarySongs.isEmpty && recent.isEmpty && activeQueue.isEmpty;
      setState(() {
        loadingLibrary = false;
        if (nothingSaved) {
          // Nothing to fall back on (first sign-in, wrong address).
          this.error = error.toString().replaceFirst('Bad state: ', '');
        } else {
          status = 'Can\'t reach your music server. Showing saved music.';
        }
      });
      return;
    }
    try {
      await _syncPlaylistsFromServer(nav, silent: true);
    } catch (_) {}
    try {
      await _syncFavoritesFromServer(nav);
      final refreshed = await music.favorites(widget.profileId);
      if (mounted) {
        setState(() => favorites = refreshed);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => status =
              'Could not refresh remote favorites. Showing local favorites.',
        );
      }
    }
    if (!_hasInitialPlayback) {
      try {
        final fresh = await nav.randomSongs(limit: 24);
        if (mounted) {
          setState(() => picks = fresh);
        }
      } catch (_) {}
    }
    AppLog.event(
      'music.refresh_from_server',
      props: {'profileId': widget.profileId, 'ms': watch.elapsedMilliseconds},
    );
    if (mounted) {
      await _hydrateLibrary(nav);
    }
    if (mounted) {
      unawaited(_letMavaeCurate());
    }
  }

  /// Now and then Mavae makes a playlist on her own, from this listener's
  /// Navidrome history, in a mood that suits the hour.
  Future<void> _letMavaeCurate() async {
    if (_mavaeCurating) return;
    _mavaeCurating = true;
    try {
      final made = await MavaeCuratorRunner(
        music: music,
      ).maybeCurateOnHerOwn(widget.profileId);
      if (made != null) await _showCurated(made, announce: true);
    } catch (error) {
      AppLog.warn(
        LogCategory.playback,
        'Mavae could not curate a playlist on her own',
        error: error,
      );
    } finally {
      _mavaeCurating = false;
    }
  }

  /// Asks Mavae for a new playlist right now and plays it.
  Future<void> _askMavaeToCurate({String? request}) async {
    if (_mavaeCurating) return;
    _mavaeCurating = true;
    if (mounted) {
      setState(() => status = 'Mavae is curating a playlist for you…');
    }
    try {
      final made = await MavaeCuratorRunner(
        music: music,
      ).curate(widget.profileId, requestText: request ?? '');
      await _showCurated(made, announce: false);
      if (mounted) {
        setState(() => status = made.blurb);
        await _playFromList(made.tracks, 0);
        queueContextLabel = made.name;
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => status = error.toString().replaceFirst('Bad state: ', ''),
        );
      }
    } finally {
      _mavaeCurating = false;
    }
  }

  Future<void> _showCurated(
    CuratedPlaylist made, {
    required bool announce,
  }) async {
    curated = await MavaeCuratedStore.instance.list(widget.profileId);
    playlists = await music.playlists(widget.profileId);
    if (!mounted) return;
    setState(() {});
    if (!announce) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 8),
        content: Row(
          children: [
            const MavaeMark(size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text('Mavae curated a playlist for you: ${made.title}'),
            ),
          ],
        ),
        action: SnackBarAction(
          label: 'Play',
          onPressed: () => unawaited(_playFromList(made.tracks, 0)),
        ),
      ),
    );
  }

  Future<void> _loadSocialState() async {
    publicProfileState = await music.publicProfile(widget.profileId);
    historyVisibility = await music.personalHistoryVisibility(widget.profileId);
    followedUsers = await music.followedUsers(widget.profileId);
    blockedSocialUsers = await music.blockedUsers(widget.profileId);
    socialFeed = await music.activityFeed(
      widget.profileId,
      includePrivate: true,
    );
    queueInvitationItems = await music.queueInvitations(widget.profileId);
    invitationControlState = await music.invitationControls(widget.profileId);
    remoteShares = await music.remoteShares(widget.profileId);
    await _refreshRemoteSharesFromServer(silent: true);
  }

  Future<void> _syncFavoritesFromServer(NavidromeClient nav) async {
    final remoteFavorites = await nav.starredSongs();
    await music.saveFavorites(widget.profileId, remoteFavorites);
  }

  Future<void> _syncPlaylistsFromServer(
    NavidromeClient nav, {
    required bool silent,
  }) async {
    try {
      final remotePlaylists = await nav.playlists();
      await music.savePlaylists(widget.profileId, remotePlaylists);
      playlists = await music.playlists(widget.profileId);
      if (mounted) {
        setState(() {});
      }
    } catch (_) {
      if (!silent && mounted) {
        setState(() => status = 'Could not refresh playlists from Navidrome.');
      }
    }
  }

  Future<void> _refreshRemoteSharesFromServer({required bool silent}) async {
    final nav = client;
    if (nav == null) {
      return;
    }
    try {
      final serverShares = await nav.shares();
      final normalized = [
        for (final entry in serverShares) _mapRemoteShare(entry),
      ];
      await music.saveRemoteShares(widget.profileId, normalized);
      remoteShares = await music.remoteShares(widget.profileId);
      if (mounted) {
        setState(() {});
      }
    } catch (_) {
      if (!silent && mounted) {
        setState(
          () => status = 'Could not refresh share links from Navidrome.',
        );
      }
    }
  }

  Map<String, dynamic> _mapRemoteShare(Map<String, dynamic> share) {
    final shareId = share['id']?.toString().trim() ?? '';
    final rawUrl = share['url']?.toString().trim() ?? '';
    final link = rawUrl.isEmpty
        ? ''
        : (rawUrl.startsWith('http')
              ? rawUrl
              : '${config?.baseUrl ?? ''}$rawUrl');
    final expires = _parseShareDateTime(
      share['expires'] ?? share['expiresAt'] ?? share['expiration'],
    );
    final created = _parseShareDateTime(
      share['created'] ?? share['createdAt'] ?? share['createdAtUtc'],
    );
    return {
      'shareId': shareId,
      'url': link,
      'description': share['description']?.toString().trim() ?? '',
      'username': share['username']?.toString().trim() ?? '',
      if (expires != null) 'expiresAtUtc': expires.toIso8601String(),
      'createdAtUtc':
          created?.toIso8601String() ??
          DateTime.now().toUtc().toIso8601String(),
    };
  }

  DateTime? _parseShareDateTime(Object? value) {
    if (value == null) {
      return null;
    }
    final text = value.toString().trim();
    if (text.isEmpty) {
      return null;
    }
    final unix = int.tryParse(text);
    if (unix != null && unix > 0) {
      return unix > 9999999999
          ? DateTime.fromMillisecondsSinceEpoch(unix, isUtc: true)
          : DateTime.fromMillisecondsSinceEpoch(unix * 1000, isUtc: true);
    }
    return DateTime.tryParse(text)?.toUtc();
  }

  Future<void> _refreshFavoritesFromServerIfConnected({
    required bool silent,
  }) async {
    final nav = client;
    if (nav == null) {
      return;
    }
    try {
      await _syncFavoritesFromServer(nav);
      favorites = await music.favorites(widget.profileId);
      if (mounted) {
        setState(() {});
      }
    } catch (_) {
      if (!silent && mounted) {
        setState(() {
          status = 'Could not refresh favorites from Navidrome.';
        });
      }
    }
  }

  /// When each profile's full library was last downloaded in this run.
  static final Map<int, DateTime> _libraryHydratedAt = {};

  Future<void> _hydrateLibrary(NavidromeClient nav) async {
    final last = _libraryHydratedAt[widget.profileId];
    if (librarySongs.isNotEmpty &&
        last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 30)) {
      // Reopening Music should not download and re-save the whole library
      // again; that stalled the screen on every visit.
      if (mounted) {
        setState(() => loadingLibrary = false);
      }
      return;
    }
    final watch = Stopwatch()..start();
    try {
      final allSongs = await nav.allSongs();
      if (!mounted) {
        return;
      }
      _libraryHydratedAt[widget.profileId] = DateTime.now();
      setState(() {
        librarySongs = allSongs;
        loadingLibrary = false;
      });
      AppLog.event(
        'music.library_loaded',
        props: {
          'profileId': widget.profileId,
          'songs': allSongs.length,
          'ms': watch.elapsedMilliseconds,
        },
      );
      await music.saveLibraryCache(widget.profileId, allSongs);
      unawaited(_refreshDownloads());
    } catch (error) {
      AppLog.warn(
        LogCategory.playback,
        'Music library could not be refreshed from the server.',
        error: error,
        details: {
          'profileId': widget.profileId,
          'ms': watch.elapsedMilliseconds,
          'cachedSongs': librarySongs.length,
        },
      );
      if (!mounted) {
        return;
      }
      setState(() => loadingLibrary = false);
    }
  }

  Future<void> _savePlaybackSession() async {
    if (activeQueue.isEmpty || activeQueueIndex < 0) {
      return;
    }
    try {
      await music.savePlaybackSession(
        widget.profileId,
        queue: activeQueue.map((item) => item.track).toList(),
        index: activeQueueIndex.clamp(0, activeQueue.length - 1),
        positionMs: position.inMilliseconds,
        shuffleEnabled: shuffleEnabled,
        shuffleOrder: stableShuffleOrder,
        repeatMode: repeatMode.name,
        queueEntries: activeQueue.map((item) => item.toJson()).toList(),
        playedHistoryEntries: playedQueueHistory
            .map((item) => item.toJson())
            .toList(),
        queueContextLabel: queueContextLabel,
      );
    } catch (_) {}
  }

  Future<void> _restorePlaybackSession() async {
    final saved = await music.loadPlaybackSession(widget.profileId);
    if (saved == null) {
      await _adoptLivePlayback();
      return;
    }
    final entriesRaw = saved['queueEntries'];
    final restoredEntries = <_QueueEntry>[];
    if (entriesRaw is List) {
      for (final entry in entriesRaw) {
        if (entry is! Map) {
          continue;
        }
        final parsed = _QueueEntry.fromJson(Map<String, dynamic>.from(entry));
        if (parsed != null) {
          restoredEntries.add(parsed);
        }
      }
    }
    if (restoredEntries.isEmpty) {
      final queueRaw = saved['queue'];
      if (queueRaw is List) {
        for (final entry in queueRaw) {
          if (entry is! Map) {
            continue;
          }
          try {
            restoredEntries.add(
              _QueueEntry(
                entryId: const Uuid().v4(),
                track: MusicTrack.fromJson(Map<String, dynamic>.from(entry)),
                type: _QueueEntryType.context,
              ),
            );
          } catch (_) {}
        }
      }
    }
    if (restoredEntries.isEmpty || !mounted) {
      if (mounted) {
        await _adoptLivePlayback();
      }
      return;
    }
    final index = (saved['index'] as num?)?.toInt() ?? 0;
    final restoredIndex = index.clamp(0, restoredEntries.length - 1);
    final repeatLabel = saved['repeatMode']?.toString() ?? _RepeatMode.off.name;
    final repeat = _RepeatMode.values.firstWhere(
      (value) => value.name == repeatLabel,
      orElse: () => _RepeatMode.off,
    );
    final shuffleOrderRaw = saved['shuffleOrder'];
    final restoredShuffle = <int>[];
    if (shuffleOrderRaw is List) {
      for (final item in shuffleOrderRaw) {
        final value = int.tryParse(item.toString());
        if (value != null && value >= 0 && value < restoredEntries.length) {
          restoredShuffle.add(value);
        }
      }
    }
    final history = <_QueueEntry>[];
    final historyRaw = saved['playedHistoryEntries'];
    if (historyRaw is List) {
      for (final entry in historyRaw) {
        if (entry is! Map) {
          continue;
        }
        final parsed = _QueueEntry.fromJson(Map<String, dynamic>.from(entry));
        if (parsed != null) {
          history.add(parsed);
        }
      }
    }
    setState(() {
      activeQueue = restoredEntries;
      activeQueueIndex = restoredIndex;
      shuffleEnabled = saved['shuffleEnabled'] == true;
      stableShuffleOrder = restoredShuffle;
      repeatMode = repeat;
      queueContextLabel = saved['queueContextLabel']?.toString() ?? '';
      playedQueueHistory = history;
      final savedPosition = Duration(
        milliseconds: int.tryParse(saved['positionMs']?.toString() ?? '') ?? 0,
      );
      resumePosition = savedPosition;
      if (loadedTrackId == null) {
        position = savedPosition;
        duration = Duration(
          seconds: restoredEntries[restoredIndex].track.durationSeconds,
        );
      }
      status = 'Restored last listening session.';
    });
    if (await _adoptLivePlayback()) {
      return;
    }
    if (widget.resumeSession && mounted) {
      await _resumeActiveTrack();
    }
  }

  /// Music that kept playing after this screen closed (mini player, car) is
  /// the truth about what is playing. The saved session can be several
  /// tracks behind it, which used to show the previous song's title and
  /// restart that song when Play was pressed.
  Future<bool> _adoptLivePlayback() async {
    final shared = MusicMiniPlayerService.instance;
    final liveTrack = shared.activeTrack;
    if (shared.player == null ||
        liveTrack == null ||
        shared.loadedTrackId != liveTrack.id ||
        !mounted) {
      return false;
    }
    final liveQueue = shared.queue;
    // The mini player holds the queue in play order (see _syncMiniPlayerFromState).
    final order = _playOrder;
    var sameQueue = order.length == liveQueue.length;
    for (var i = 0; sameQueue && i < liveQueue.length; i++) {
      sameQueue = activeQueue[order[i]].track.id == liveQueue[i].id;
    }
    final savedIndex = activeQueueIndex;
    final livePosition = shared.queueIndex.clamp(0, liveQueue.length - 1);
    setState(() {
      if (!sameQueue) {
        activeQueue = _entriesFromTracks(
          liveQueue,
          type: _QueueEntryType.context,
        );
        stableShuffleOrder = List<int>.generate(liveQueue.length, (i) => i);
        activeQueueIndex = livePosition;
      } else {
        activeQueueIndex = order[livePosition];
      }
      _playingEntryId = activeQueue[activeQueueIndex].entryId;
      loadedTrackId = liveTrack.id;
      resumePosition = Duration.zero;
      status = 'Now playing ${liveTrack.title}';
    });
    await _ensurePlayer();
    if (!mounted) {
      return true;
    }
    setState(() {});
    _logPlaybackAnalytics(
      'music.playback.adopted_live',
      details: {
        'savedIndex': savedIndex,
        'liveIndex': shared.queueIndex,
        'sameQueue': sameQueue,
        ..._playerSnapshot(),
      },
    );
    AudioBackgroundService.instance.updateNowPlaying(
      id: liveTrack.id,
      title: liveTrack.title,
      artist: liveTrack.artist,
      album: liveTrack.album,
      duration: Duration(seconds: liveTrack.durationSeconds),
      artUri: _coverArtUrl(liveTrack) == null
          ? null
          : Uri.tryParse(_coverArtUrl(liveTrack)!),
    );
    unawaited(_loadLyricsForTrack(liveTrack));
    return true;
  }

  Future<void> _saveSetup(
    String server,
    String username,
    String password,
  ) async {
    final next = MusicServerConfig(
      baseUrl: validateMusicServerUrl(server),
      username: username.trim(),
      password: password,
    );
    if (next.username.isEmpty || next.password.trim().isEmpty) {
      throw const FormatException('Username and password are required.');
    }
    final nav = NavidromeClient(next);
    await nav.ping();
    await music.saveConfig(widget.profileId, next);
    _libraryHydratedAt.remove(widget.profileId);
    await _syncProfileState();
    if (!mounted) {
      return;
    }
    setState(() {
      config = next;
      client = nav;
      error = '';
      status = 'Connected to Navidrome.';
      loading = true;
    });
    await _load();
  }

  Future<void> _disconnectMusicProfile({bool hideMusicApp = false}) async {
    await _clearQueueAndStop();
    _libraryHydratedAt.remove(widget.profileId);
    try {
      await music.clearConfig(widget.profileId);
    } catch (_) {}
    if (hideMusicApp) {
      try {
        await HomePreferences().setAppHidden(
          widget.profileId,
          'native:music',
          true,
        );
      } catch (_) {}
    }
    if (!mounted) {
      return;
    }
    setState(() {
      config = null;
      client = null;
      status = hideMusicApp
          ? 'Music was disconnected and hidden for this profile.'
          : 'Music profile disconnected.';
      error = '';
      loading = false;
    });
    await _syncProfileState();
  }

  /// Asks the server for [text] and adds anything the device did not find.
  Future<void> _search(String text, List<MusicTrack> local, int localMs) async {
    final nav = client;
    if (nav == null) {
      return;
    }
    final watch = Stopwatch()..start();
    try {
      final results = await nav.searchSongs(text, limit: 40);
      if (!mounted || query.text.trim() != text) {
        return;
      }
      final seen = {for (final track in local) track.id};
      final extra = [
        for (final track in results)
          if (seen.add(track.id)) track,
      ];
      setState(() {
        searchResults = [...local, ...extra];
        searchingServer = false;
      });
      _logSearch(
        text,
        local: local.length,
        server: extra.length,
        localMs: localMs,
        serverMs: watch.elapsedMilliseconds,
      );
    } catch (error) {
      if (mounted && query.text.trim() == text) {
        setState(() => searchingServer = false);
      }
      _logSearch(
        text,
        local: local.length,
        server: 0,
        localMs: localMs,
        serverMs: watch.elapsedMilliseconds,
        serverError: error.runtimeType.toString(),
      );
    }
  }

  Future<void> _playTrack(
    MusicTrack track, {
    List<_QueueEntry>? queue,
    int? queueIndex,
    _QueueEntryType queueEntryType = _QueueEntryType.context,
    String? queueSourceLabel,
    Duration? startAt,
    bool recovering = false,
  }) async {
    String? mediaSource;
    final download = downloadIndex[track.id];
    if (!kIsWeb && download != null && File(download.filePath).existsSync()) {
      mediaSource = Uri.file(download.filePath).toString();
    } else {
      final stream = track.streamUrl;
      mediaSource = stream == null ? null : WebProxy.instance.media(stream);
    }
    if (mediaSource == null || mediaSource.trim().isEmpty) {
      if (mounted) {
        setState(() {
          trackLoading = false;
          playbackError =
              'This song cannot be played because its stream URL is missing.';
        });
      }
      return;
    }
    // The newest request owns playback. An older request that finishes
    // later must not change the queue, the title or the player.
    final generation = ++_playGeneration;
    final watch = Stopwatch()..start();
    final nextQueue =
        queue ??
        _entriesFromTracks(
          [track],
          type: queueEntryType,
          sourceLabel: queueSourceLabel,
        );
    final resolvedQueueIndex =
        queueIndex ?? nextQueue.indexWhere((item) => item.track.id == track.id);
    final resumeAt = startAt != null && startAt > const Duration(seconds: 1)
        ? startAt
        : null;
    // What is about to play is shown straight away, before the stream
    // opens, so the title, artwork and queue always describe the track that
    // was asked for last. That is also the one the player opens last.
    void commit() {
      if (!recovering &&
          activeQueue.isNotEmpty &&
          activeQueueIndex >= 0 &&
          activeQueueIndex < activeQueue.length) {
        playedQueueHistory = [
          ...playedQueueHistory.take(99),
          activeQueue[activeQueueIndex],
        ];
      }
      activeQueue = nextQueue;
      activeQueueIndex = resolvedQueueIndex < 0 ? 0 : resolvedQueueIndex;
      _playingEntryId = activeQueue.isEmpty
          ? null
          : activeQueue[activeQueueIndex.clamp(0, activeQueue.length - 1)]
                .entryId;
      if (shuffleEnabled && stableShuffleOrder.isEmpty) {
        stableShuffleOrder = List<int>.generate(nextQueue.length, (i) => i)
          ..shuffle(math.Random(nextQueue.length));
      } else if (!shuffleEnabled) {
        stableShuffleOrder = [];
      }
      trackLoading = true;
      playbackBuffering = false;
      playbackError = '';
      position = resumeAt ?? Duration.zero;
      _lastPaintedPosition = position;
      if (track.durationSeconds > 0) {
        duration = Duration(seconds: track.durationSeconds);
      }
      if (!recovering) {
        nowPlayingPane = _NowPlayingPane.vinyl;
      }
      status = 'Now playing ${track.title}';
    }

    if (mounted) {
      setState(commit);
    } else {
      commit();
    }
    // Starting music on this phone ends this device's part in a room.
    SoundHubClient.instance.localTookOver();
    _logPlaybackAnalytics(
      'music.playback.start_requested',
      details: {
        'trackId': track.id,
        'generation': generation,
        'recovering': recovering,
        if (resumeAt != null) 'startAtMs': resumeAt.inMilliseconds,
      },
    );
    AudioBackgroundService.instance.updateNowPlaying(
      id: track.id,
      title: track.title,
      artist: track.artist,
      album: track.album,
      duration: Duration(seconds: track.durationSeconds),
      artUri: _coverArtUrl(track) == null
          ? null
          : Uri.tryParse(_coverArtUrl(track)!),
    );
    if (!await MusicAudioFocus.instance.acquire(
      recovering ? 'recover' : 'track',
    )) {
      if (mounted && generation == _playGeneration) {
        setState(() {
          trackLoading = false;
          playbackError =
              'Music can\'t start while a call is using your phone\'s audio.';
        });
      }
      return;
    }
    if (generation != _playGeneration) {
      _logSupersededPlay(track, generation, 'before_open');
      return;
    }
    final Player activePlayer;
    try {
      activePlayer = await _ensurePlayer();
    } catch (error) {
      AppLog.error(
        LogCategory.playback,
        'Music player could not be created.',
        error: error,
        details: {'profileId': widget.profileId, 'trackId': track.id},
      );
      if (mounted && generation == _playGeneration) {
        setState(() {
          trackLoading = false;
          playbackError = error.toString().replaceFirst('Bad state: ', '');
        });
      }
      return;
    }
    try {
      final media = Media(mediaSource, start: resumeAt);
      final playingEntry = _playingEntryId;
      if (playingEntry != null) {
        if (_entryByUri.length > 400) {
          _entryByUri.remove(_entryByUri.keys.first);
        }
        _entryByUri[media.uri] = playingEntry;
      }
      await activePlayer.open(media);
      if (generation != _playGeneration) {
        _logSupersededPlay(track, generation, 'after_open');
        return;
      }
      await activePlayer.play();
      final upstream = track.streamUrl;
      WatchPartyService.instance.registerLocalPlayback(
        activePlayer,
        WatchPartyMedia(
          kind: 'music',
          title: track.title,
          subtitle: [
            track.artist,
            track.album,
          ].where((part) => part.trim().isNotEmpty).join(' · '),
          posterUrl: _coverArtUrl(track),
          durationMs: track.durationSeconds > 0
              ? track.durationSeconds * 1000
              : null,
          audioOnly: true,
          queueLabel: shuffleEnabled ? 'Shuffle' : queueSourceLabel,
          upstreamUrl: upstream == null || upstream.trim().isEmpty
              ? null
              : upstream,
        ),
      );
      loadedTrackId = track.id;
      resumePosition = Duration.zero;
    } catch (error) {
      if (generation != _playGeneration) {
        return;
      }
      loadedTrackId = null;
      if (mounted) {
        setState(() {
          trackLoading = false;
          playbackBuffering = false;
          playbackError =
              'Playback failed for this track. It may be unavailable or unsupported.';
        });
      }
      AppLog.warn(
        LogCategory.playback,
        'Music track failed to start.',
        error: error,
        details: {
          'profileId': widget.profileId,
          'trackId': track.id,
          'title': track.title,
          'openMs': watch.elapsedMilliseconds,
        },
      );
      _logPlaybackAnalytics(
        'music.playback.start_failed',
        details: {'trackId': track.id, 'openMs': watch.elapsedMilliseconds},
      );
      return;
    }
    if (generation != _playGeneration) {
      _logSupersededPlay(track, generation, 'after_play');
      return;
    }
    if (mounted) {
      setState(() {
        trackLoading = false;
        playbackBuffering = activePlayer.state.buffering;
        playing = activePlayer.state.playing;
      });
    } else {
      trackLoading = false;
    }
    if (recovering && activePlayer.state.completed) {
      // Reopened at the very end: the file is simply shorter than its
      // listed length. The "finished" event arrived while the track was
      // still loading and was ignored, so move on here.
      _logPlaybackAnalytics(
        'music.playback.shorter_than_listed',
        details: {'trackId': track.id, 'stage': 'after_reopen'},
      );
      unawaited(_handleTrackCompleted());
      return;
    }
    DeviceConnection.instance.setMediaActive('music', true);
    _logPlaybackAnalytics(
      'music.playback.started',
      details: {
        'trackId': track.id,
        'generation': generation,
        'openMs': watch.elapsedMilliseconds,
        'recovering': recovering,
      },
    );
    _syncMiniPlayerFromState();
    AudioBackgroundService.instance.updatePlayback(
      playing: true,
      position: position,
      duration: duration,
      buffering: trackLoading || playbackBuffering,
    );
    unawaited(
      widgetService.update(
        title: track.title,
        artist: track.artist,
        playing: true,
      ),
    );
    vinylController?.repeat();
    unawaited(_persistActiveSharedQueue());
    unawaited(_savePlaybackSession());
    unawaited(_logAudioOutput(activePlayer));
    if (recovering) {
      return;
    }
    unawaited(_presentPlayerSheetIfNeeded());
    unawaited(_feedRecommendationsIfNeeded());
    unawaited(_loadLyricsForTrack(track));
    unawaited(_recordTrackStarted(track));
  }

  void _logSupersededPlay(MusicTrack track, int generation, String stage) {
    _logPlaybackAnalytics(
      'music.playback.start_superseded',
      details: {
        'supersededTrackId': track.id,
        'generation': generation,
        'latestGeneration': _playGeneration,
        'stage': stage,
      },
    );
  }

  /// History and sync bookkeeping for a track that has started. It runs
  /// after playback begins so slow storage or network never delays the
  /// title, the queue or the next tap.
  Future<void> _recordTrackStarted(MusicTrack track) async {
    try {
      await music.upsertRecentlyPlayed(widget.profileId, track);
      await music.recordPlay(widget.profileId, track);
      final nextRecent = await music.recentlyPlayed(widget.profileId);
      final nextCounts = await music.playCounts(widget.profileId);
      final nextMostPlayed = await music.mostPlayed(
        widget.profileId,
        limit: 12,
      );
      if (mounted) {
        setState(() {
          recent = nextRecent;
          playCounts = nextCounts;
          mostPlayed = nextMostPlayed;
        });
      }
      await _syncProfileState();
    } catch (error) {
      AppLog.warn(
        LogCategory.playback,
        'Music listening history could not be saved.',
        error: error,
        details: {'profileId': widget.profileId, 'trackId': track.id},
      );
    }
  }

  Future<void> _playFromList(List<MusicTrack> tracks, int index) async {
    if (tracks.isEmpty || index < 0 || index >= tracks.length) {
      return;
    }
    final queueEntries = _entriesFromTracks(
      tracks,
      type: _QueueEntryType.context,
    );
    queueContextLabel = 'Context queue';
    if (mounted) {
      setState(() => status = 'Queue replaced with ${tracks.length} tracks.');
    }
    if (shuffleEnabled) {
      // The song you tapped plays first; shuffle only decides what comes after it.
      final rest = List<int>.generate(tracks.length, (i) => i)
        ..remove(index)
        ..shuffle(math.Random(tracks.length));
      stableShuffleOrder = [index, ...rest];
    }
    await _playTrack(tracks[index], queue: queueEntries, queueIndex: index);
  }

  Future<void> _playShuffled(List<MusicTrack> tracks) async {
    if (tracks.isEmpty) {
      return;
    }
    final queueEntries = _entriesFromTracks(
      tracks,
      type: _QueueEntryType.context,
    );
    queueContextLabel = 'Context queue';
    final order = List<int>.generate(tracks.length, (i) => i)
      ..shuffle(math.Random(tracks.length));
    setState(() {
      shuffleEnabled = true;
      stableShuffleOrder = order;
      status = 'Queue replaced and shuffled (${order.length} tracks).';
    });
    final firstIndex = order.first;
    await _playTrack(
      tracks[firstIndex],
      queue: queueEntries,
      queueIndex: firstIndex,
    );
  }

  void _cycleRepeatMode() {
    setState(() {
      repeatMode = switch (repeatMode) {
        _RepeatMode.off => _RepeatMode.all,
        _RepeatMode.all => _RepeatMode.one,
        _RepeatMode.one => _RepeatMode.off,
      };
    });
  }

  void _toggleShuffleMode() {
    setState(() {
      shuffleEnabled = !shuffleEnabled;
      if (shuffleEnabled) {
        if (activeQueue.isEmpty) {
          stableShuffleOrder = [];
        } else {
          final current = activeQueueIndex.clamp(0, activeQueue.length - 1);
          final rest = List<int>.generate(activeQueue.length, (i) => i)
            ..remove(current)
            ..shuffle(math.Random(activeQueue.length + 1));
          stableShuffleOrder = [current, ...rest];
        }
      } else {
        stableShuffleOrder = [];
      }
    });
  }

  Future<void> _playNextTrackInQueue() async {
    if (activeQueue.isEmpty) {
      return;
    }
    _anchorToPlayer();
    final nextIndex = _neighbourIndex(1);
    if (nextIndex == null) {
      return;
    }
    await _playTrack(
      activeQueue[nextIndex].track,
      queue: activeQueue,
      queueIndex: nextIndex,
    );
    unawaited(_announceAction('Skipped to next track.'));
  }

  Future<void> _playPreviousTrackInQueue() async {
    if (activeQueue.isEmpty) {
      return;
    }
    _anchorToPlayer();
    final prevIndex = _neighbourIndex(-1);
    if (prevIndex == null) {
      return;
    }
    await _playTrack(
      activeQueue[prevIndex].track,
      queue: activeQueue,
      queueIndex: prevIndex,
    );
    unawaited(_announceAction('Moved to previous track.'));
  }

  Future<void> _handleTrackCompleted() async {
    if (activeQueue.isEmpty) {
      return;
    }
    _anchorToPlayer();
    if (repeatMode == _RepeatMode.one) {
      await _playTrack(
        activeQueue[activeQueueIndex].track,
        queue: activeQueue,
        queueIndex: activeQueueIndex,
      );
      return;
    }
    final nextIndex = _neighbourIndex(1);
    if (nextIndex != null) {
      await _playTrack(
        activeQueue[nextIndex].track,
        queue: activeQueue,
        queueIndex: nextIndex,
      );
    }
  }

  Future<void> _playNext(MusicTrack track) async {
    if (!_canManageSharedQueue()) {
      setState(
        () => status = 'Only host/moderators can edit this shared queue.',
      );
      return;
    }
    final next = [...activeQueue];
    if (next.isEmpty) {
      next.addAll(
        _entriesFromTracks(
          [track],
          type: _QueueEntryType.manual,
          sourceLabel: 'Play next',
        ),
      );
      setState(() {
        activeQueue = next;
        activeQueueIndex = 0;
      });
      unawaited(_persistActiveSharedQueue());
      unawaited(_savePlaybackSession());
      return;
    }
    final insertAt = (activeQueueIndex + 1).clamp(0, next.length);
    next.insert(
      insertAt,
      _QueueEntry(
        entryId: const Uuid().v4(),
        track: track,
        type: _QueueEntryType.manual,
        sourceLabel: 'Play next',
      ),
    );
    setState(() {
      activeQueue = next;
      if (shuffleEnabled) {
        // Keep what is coming up; the new song really does play next.
        stableShuffleOrder = shuffleOrderAfterInsert(
          stableShuffleOrder,
          at: insertAt,
          count: 1,
          currentIndex: activeQueueIndex,
          playNext: true,
        );
      }
      status = 'Playing next: ${track.title}';
    });
    unawaited(_persistActiveSharedQueue());
    unawaited(_savePlaybackSession());
  }

  Future<void> _playLast(MusicTrack track) async {
    if (!_canManageSharedQueue()) {
      setState(
        () => status = 'Only host/moderators can edit this shared queue.',
      );
      return;
    }
    final next = [...activeQueue];
    next.add(
      _QueueEntry(
        entryId: const Uuid().v4(),
        track: track,
        type: _QueueEntryType.manual,
        sourceLabel: 'Play last',
      ),
    );
    setState(() {
      _keepShuffleOrderForAppended(1);
      activeQueue = next;
      _normalizeQueueState();
    });
    unawaited(_persistActiveSharedQueue());
    unawaited(_savePlaybackSession());
  }

  Future<void> _addTracksNext(
    List<MusicTrack> tracks, {
    String sourceLabel = 'Add next',
  }) async {
    if (tracks.isEmpty) {
      return;
    }
    if (!_canManageSharedQueue()) {
      setState(
        () => status = 'Only host/moderators can edit this shared queue.',
      );
      return;
    }
    final entries = _entriesFromTracks(
      tracks,
      type: _QueueEntryType.manual,
      sourceLabel: sourceLabel,
    );
    final next = [...activeQueue];
    if (next.isEmpty) {
      next.addAll(entries);
      setState(() {
        activeQueue = next;
        activeQueueIndex = 0;
        status = 'Added ${tracks.length} tracks to queue.';
      });
      unawaited(_savePlaybackSession());
      return;
    }
    final insertAt = (activeQueueIndex + 1).clamp(0, next.length);
    next.insertAll(insertAt, entries);
    setState(() {
      if (shuffleEnabled && stableShuffleOrder.length == activeQueue.length) {
        stableShuffleOrder = shuffleOrderAfterInsert(
          stableShuffleOrder,
          at: insertAt,
          count: entries.length,
          currentIndex: activeQueueIndex,
          playNext: true,
        );
      }
      activeQueue = next;
      _normalizeQueueState();
      status = 'Added ${tracks.length} tracks next.';
    });
    unawaited(_persistActiveSharedQueue());
    unawaited(_savePlaybackSession());
  }

  Future<void> _addTracksLast(
    List<MusicTrack> tracks, {
    String sourceLabel = 'Add last',
  }) async {
    if (tracks.isEmpty) {
      return;
    }
    if (!_canManageSharedQueue()) {
      setState(
        () => status = 'Only host/moderators can edit this shared queue.',
      );
      return;
    }
    final entries = _entriesFromTracks(
      tracks,
      type: _QueueEntryType.manual,
      sourceLabel: sourceLabel,
    );
    setState(() {
      _keepShuffleOrderForAppended(entries.length);
      activeQueue = [...activeQueue, ...entries];
      _normalizeQueueState();
      status = 'Added ${tracks.length} tracks at queue end.';
    });
    unawaited(_persistActiveSharedQueue());
    unawaited(_savePlaybackSession());
  }

  /// Call before appending [count] songs: with shuffle on they play last and
  /// the order of everything already queued is left alone.
  void _keepShuffleOrderForAppended(int count) {
    if (!shuffleEnabled || stableShuffleOrder.length != activeQueue.length) {
      return;
    }
    stableShuffleOrder = shuffleOrderAfterInsert(
      stableShuffleOrder,
      at: activeQueue.length,
      count: count,
      currentIndex: activeQueueIndex,
      playNext: false,
    );
  }

  Future<void> _reorderQueueEntry(int oldIndex, int newIndex) async {
    if (!_canManageSharedQueue()) {
      setState(
        () => status = 'Only host/moderators can reorder this shared queue.',
      );
      return;
    }
    if (oldIndex < 0 || oldIndex >= activeQueue.length) {
      return;
    }
    var target = newIndex;
    if (target > oldIndex) {
      target -= 1;
    }
    if (target < 0 || target >= activeQueue.length) {
      return;
    }
    final next = [...activeQueue];
    final moved = next.removeAt(oldIndex);
    next.insert(target, moved);
    setState(() {
      stableShuffleOrder = _remapShuffleOrder(activeQueue, next);
      activeQueue = next;
      if (activeQueueIndex == oldIndex) {
        activeQueueIndex = target;
      } else if (oldIndex < activeQueueIndex && target >= activeQueueIndex) {
        activeQueueIndex -= 1;
      } else if (oldIndex > activeQueueIndex && target <= activeQueueIndex) {
        activeQueueIndex += 1;
      }
      _normalizeQueueState();
    });
    unawaited(_persistActiveSharedQueue());
    unawaited(_savePlaybackSession());
  }

  Future<void> _removeQueueEntryAt(int index) async {
    if (!_canManageSharedQueue()) {
      setState(
        () => status =
            'Only host/moderators can remove items from this shared queue.',
      );
      return;
    }
    if (index < 0 || index >= activeQueue.length) {
      return;
    }
    final removed = activeQueue[index];
    final next = [...activeQueue]..removeAt(index);
    setState(() {
      removedQueueUndo = [removed, ...removedQueueUndo].take(12).toList();
      stableShuffleOrder = _remapShuffleOrder(activeQueue, next);
      activeQueue = next;
      if (index < activeQueueIndex) {
        activeQueueIndex -= 1;
      } else if (index == activeQueueIndex && activeQueueIndex >= next.length) {
        activeQueueIndex = (next.length - 1).clamp(0, next.length);
      }
      _normalizeQueueState();
      status = 'Removed ${removed.track.title} from queue.';
    });
    unawaited(_persistActiveSharedQueue());
    unawaited(_savePlaybackSession());
  }

  Future<void> _undoRemoveQueueEntry() async {
    if (removedQueueUndo.isEmpty) {
      return;
    }
    final restored = removedQueueUndo.first;
    final nextUndo = removedQueueUndo.skip(1).toList();
    final nextQueue = [...activeQueue, restored];
    setState(() {
      removedQueueUndo = nextUndo;
      activeQueue = nextQueue;
      _normalizeQueueState();
      status = 'Undo: restored ${restored.track.title}.';
    });
    unawaited(_savePlaybackSession());
  }

  Future<void> _clearUpcomingQueue() async {
    if (!_canManageSharedQueue()) {
      setState(
        () => status = 'Only host/moderators can clear this shared queue.',
      );
      return;
    }
    if (activeQueue.isEmpty) {
      return;
    }
    final removed = _upcomingEntries;
    if (removed.isEmpty) {
      return;
    }
    // Keep what already played and the current song, in the order they played.
    final order = _playOrder;
    final kept = [
      for (final i in order.take(order.indexOf(activeQueueIndex) + 1))
        activeQueue[i],
    ];
    setState(() {
      removedQueueUndo = [
        ...removed.reversed,
        ...removedQueueUndo,
      ].take(20).toList();
      activeQueue = kept;
      activeQueueIndex = kept.length - 1;
      stableShuffleOrder = List<int>.generate(kept.length, (i) => i);
      _normalizeQueueState();
      status = 'Cleared upcoming queue items.';
    });
    unawaited(_persistActiveSharedQueue());
    unawaited(_savePlaybackSession());
  }

  Future<void> _clearQueueAndStop() async {
    final activePlayer = player;
    if (activePlayer != null) {
      try {
        await activePlayer.pause();
        await activePlayer.seek(Duration.zero);
      } catch (_) {}
    }
    DeviceConnection.instance.setMediaActive('music', false);
    _logPlaybackAnalytics('music.playback.stopped');
    unawaited(MusicAudioFocus.instance.release('stopped'));
    if (!mounted) {
      return;
    }
    setState(() {
      activeQueue = [];
      playedQueueHistory = [];
      stableShuffleOrder = [];
      activeQueueIndex = 0;
      activeSharedQueueId = '';
      playing = false;
      playbackBuffering = false;
      status = 'Playback stopped.';
    });
    _syncMiniPlayerFromState();
    AudioBackgroundService.instance.clear();
    unawaited(widgetService.update(title: '', artist: '', playing: false));
    vinylController?.stop();
    unawaited(_persistActiveSharedQueue(clear: true));
    unawaited(_savePlaybackSession());
  }

  Future<void> _persistActiveSharedQueue({bool clear = false}) async {
    if (activeSharedQueueId.trim().isEmpty) {
      return;
    }
    final shared = sharedQueues.firstWhere(
      (item) => item['id']?.toString() == activeSharedQueueId,
      orElse: () => const <String, dynamic>{},
    );
    if (shared.isEmpty) {
      return;
    }
    final payload = {
      ...shared,
      if (!clear) ..._queueSnapshot(name: shared['name']?.toString()),
      'id': activeSharedQueueId,
      'name': shared['name']?.toString() ?? 'Shared queue',
      if (clear) 'queueEntries': const <Map<String, dynamic>>[],
      if (clear) 'index': 0,
      if (clear) 'positionMs': 0,
    };
    await music.upsertSharedQueue(widget.profileId, payload);
    await _refreshQueueCollaboration();
    await _syncProfileState();
  }

  Future<void> _saveCurrentAsNamedSession() async {
    if (activeQueue.isEmpty) {
      setState(() => status = 'Start playback before saving a session.');
      return;
    }
    final controller = TextEditingController(
      text:
          'Session ${DateTime.now().toLocal().toIso8601String().substring(0, 19)}',
    );
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save listening session'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Session name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty) {
      return;
    }
    final snapshot = _queueSnapshot(name: name.trim());
    final payload = {...snapshot, 'id': const Uuid().v4(), 'name': name.trim()};
    await music.upsertSavedQueue(widget.profileId, payload);
    await _refreshQueueCollaboration();
    await _syncProfileState();
    if (mounted) {
      setState(() => status = 'Saved session "${name.trim()}".');
    }
  }

  Future<void> _loadSavedSessionChooser() async {
    if (savedQueueSessions.isEmpty) {
      setState(() => status = 'No saved listening sessions yet.');
      return;
    }
    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Load listening session'),
        children: [
          for (final item in savedQueueSessions)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, item),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item['name']?.toString() ?? 'Session'),
                  Text(
                    item['updatedAtUtc']?.toString() ?? '',
                    style: TextStyle(
                      color: _MusicPaint.onSurface60,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    if (selected == null) {
      return;
    }
    await _applyQueueSnapshot(selected);
    activeSharedQueueId = '';
    if (mounted) {
      setState(
        () =>
            status = 'Loaded saved session "${selected['name'] ?? 'Session'}".',
      );
    }
  }

  Future<void> _createSharedQueueFromCurrent() async {
    if (activeQueue.isEmpty) {
      setState(() => status = 'Start playback before creating a shared queue.');
      return;
    }
    final controller = TextEditingController(
      text:
          'Shared ${DateTime.now().toLocal().toIso8601String().substring(0, 19)}',
    );
    final label = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Create shared queue'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(labelText: 'Shared queue name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (label == null || label.trim().isEmpty) {
      return;
    }
    final payload = {
      ..._queueSnapshot(name: label.trim()),
      'id': const Uuid().v4(),
      'name': label.trim(),
      'hostProfileId': widget.profileId,
      'moderatorProfileIds': <int>[widget.profileId],
      'votes': <String, int>{},
      'participants': <int>[widget.profileId],
    };
    await music.upsertSharedQueue(widget.profileId, payload);
    activeSharedQueueId = payload['id']!.toString();
    await _refreshQueueCollaboration();
    await _syncProfileState();
    if (mounted) {
      setState(() => status = 'Shared queue created: ${label.trim()}');
    }
  }

  Future<void> _joinSharedQueueChooser() async {
    if (sharedQueues.isEmpty) {
      setState(() => status = 'No shared queues available.');
      return;
    }
    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Join shared queue'),
        children: [
          for (final item in sharedQueues)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, item),
              child: Text(item['name']?.toString() ?? 'Shared queue'),
            ),
        ],
      ),
    );
    if (selected == null) {
      return;
    }
    await _applyQueueSnapshot(selected);
    activeSharedQueueId = selected['id']?.toString() ?? '';
    final participantsRaw = selected['participants'];
    final participants = <int>{
      widget.profileId,
      if (participantsRaw is List)
        ...participantsRaw
            .map((item) => int.tryParse(item.toString()))
            .whereType<int>(),
    }.toList();
    await music.upsertSharedQueue(widget.profileId, {
      ...selected,
      'participants': participants,
    });
    await _refreshQueueCollaboration();
    await _syncProfileState();
    if (mounted) {
      setState(() => status = 'Joined shared queue ${selected['name'] ?? ''}.');
    }
  }

  Future<void> _voteQueueEntry(_QueueEntry entry, int delta) async {
    if (activeSharedQueueId.trim().isEmpty) {
      setState(() => status = 'Voting is available in shared queues only.');
      return;
    }
    await music.voteSharedQueueEntry(
      widget.profileId,
      queueId: activeSharedQueueId,
      entryId: entry.entryId,
      delta: delta,
    );
    await _refreshQueueCollaboration();
    final shared = sharedQueues.firstWhere(
      (item) => item['id']?.toString() == activeSharedQueueId,
      orElse: () => const <String, dynamic>{},
    );
    final votesRaw = shared['votes'];
    final votes = <String, int>{};
    if (votesRaw is Map) {
      for (final item in votesRaw.entries) {
        votes[item.key.toString()] = int.tryParse(item.value.toString()) ?? 0;
      }
    }
    final head = activeQueue.take(activeQueueIndex + 1).toList();
    final tail = activeQueue.skip(activeQueueIndex + 1).toList()
      ..sort(
        (a, b) => (votes[b.entryId] ?? 0).compareTo(votes[a.entryId] ?? 0),
      );
    setState(() {
      activeQueue = [...head, ...tail];
      _normalizeQueueState();
      status = 'Vote applied to queue order.';
    });
    await _persistActiveSharedQueue();
  }

  Future<void> _handoffSessionToAnotherDevice() async {
    if (activeQueue.isEmpty) {
      setState(() => status = 'Start playback before creating a handoff.');
      return;
    }
    final code = await music.createQueueHandoff(
      widget.profileId,
      snapshot: _queueSnapshot(),
      label: activeSharedQueueId.trim().isEmpty
          ? 'Personal queue'
          : 'Shared queue handoff',
    );
    await _syncProfileState();
    if (!mounted) {
      return;
    }
    setState(() {
      status = 'Handoff code: $code (valid 24h).';
    });
  }

  Future<void> _continueSessionFromCode() async {
    final codeController = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Continue on this device'),
        content: TextField(
          controller: codeController,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Enter handoff code'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, codeController.text.trim()),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (code == null || code.trim().isEmpty) {
      return;
    }
    final snapshot = await music.consumeQueueHandoff(widget.profileId, code);
    if (snapshot == null) {
      setState(() => status = 'Handoff code not found or expired.');
      return;
    }
    await _applyQueueSnapshot(snapshot);
    await _syncProfileState();
    if (mounted) {
      setState(() => status = 'Session continued from another device.');
    }
  }

  Future<void> _toggleRemoteControlMode() async {
    if (!mounted) {
      return;
    }
    setState(() {
      remoteControlMode = !remoteControlMode;
      status = remoteControlMode
          ? 'Remote-control mode enabled.'
          : 'Remote-control mode disabled.';
    });
    await _persistUiState();
  }

  Future<void> _discoverSpeakersAndRegisterDestinations() async {
    final found = await SpeakerDiscoveryService.instance.discover();
    for (final speaker in found) {
      await playbackDestinationsService.upsert(
        widget.profileId,
        PlaybackDestination(
          id: speaker.id,
          name: speaker.name,
          type: speaker.protocol,
          host: speaker.host,
          port: speaker.port,
          selected: false,
        ),
      );
    }
    playbackDestinations = await playbackDestinationsService.list(
      widget.profileId,
    );
    discoveredSpeakers = found;
    if (mounted) {
      setState(() {
        status = found.isEmpty
            ? 'No speakers discovered on this network.'
            : 'Discovered ${found.length} speaker destinations.';
      });
    }
  }

  Future<void> _selectPlaybackDestination(String destinationId) async {
    await playbackDestinationsService.select(widget.profileId, destinationId);
    playbackDestinations = await playbackDestinationsService.list(
      widget.profileId,
    );
    if (mounted) {
      final selected = playbackDestinations.firstWhere(
        (item) => item.selected,
        orElse: () => const PlaybackDestination(
          id: '',
          name: 'System default output',
          type: 'local',
          host: '',
          port: 0,
        ),
      );
      setState(() {
        status = selected.id.isEmpty
            ? 'Using system output.'
            : 'Playback destination set to ${selected.name}.';
      });
    }
  }

  Future<void> _resumeGroupSession() async {
    if (groupSessions.isEmpty) {
      return;
    }
    final latest = groupSessions.first;
    final all = librarySongs.isNotEmpty
        ? librarySongs
        : await music.loadLibraryCache(widget.profileId);
    final trackIndex = all.indexWhere((item) => item.id == latest.trackId);
    if (trackIndex < 0) {
      if (mounted) {
        setState(
          () => status =
              'Group session track is unavailable in local library cache.',
        );
      }
      return;
    }
    await _playTrack(
      all[trackIndex],
      queue: _entriesFromTracks(all),
      queueIndex: trackIndex,
    );
    final activePlayer = player;
    if (activePlayer != null && latest.positionMs > 0) {
      await activePlayer.seek(Duration(milliseconds: latest.positionMs));
    }
    if (mounted) {
      setState(() => status = 'Resumed synchronized group session.');
    }
  }

  Future<void> _feedRecommendationsIfNeeded() async {
    final nav = client;
    final track = activeTrack;
    if (nav == null || track == null || _feedingRecommendations) {
      return;
    }
    final upcoming = activeQueue.length - activeQueueIndex - 1;
    if (upcoming >= 50) {
      return;
    }
    _feedingRecommendations = true;
    try {
      final recPool = await nav.stationFromSeed(track, limit: 500);
      if (!mounted) {
        return;
      }
      // Compute after the await: the queue may have changed while we fetched.
      final existingIds = activeQueue.map((item) => item.track.id).toSet();
      final additions = <MusicTrack>[];
      for (final candidate in recPool) {
        if (existingIds.contains(candidate.id)) {
          continue;
        }
        additions.add(candidate);
        existingIds.add(candidate.id);
        if (additions.length >= 450) {
          break;
        }
      }
      if (additions.isEmpty) {
        return;
      }
      final entries = _entriesFromTracks(
        additions,
        type: _QueueEntryType.recommendation,
        sourceLabel: 'Auto radio recommendations',
      );
      setState(() {
        activeQueue = [...activeQueue, ...entries];
        _normalizeQueueState();
        status = 'Added ${entries.length} recommended songs.';
      });
      await _persistActiveSharedQueue();
      unawaited(_savePlaybackSession());
    } catch (_) {
      // Recommendations are best-effort; playback must never depend on them.
    } finally {
      _feedingRecommendations = false;
    }
  }

  Future<void> _loadLyricsForTrack(MusicTrack track) async {
    final nav = client;
    if (nav == null) {
      return;
    }
    setState(() => loadingLyrics = true);
    try {
      final payload = await nav.lyricsForSong(track);
      if (!mounted) {
        return;
      }
      setState(() {
        plainLyrics = payload['plain']?.toString() ?? '';
        credits = payload['credits'] is List
            ? (payload['credits'] as List)
                  .map((item) => item.toString().trim())
                  .where((item) => item.isNotEmpty)
                  .toList()
            : <String>[];
        final timedRaw = payload['timed'];
        timedLyrics = [];
        if (timedRaw is List) {
          for (final item in timedRaw) {
            if (item is! Map) {
              continue;
            }
            final text = item['text']?.toString().trim() ?? '';
            final ms = int.tryParse(item['timeMs']?.toString() ?? '');
            if (text.isEmpty || ms == null || ms < 0) {
              continue;
            }
            timedLyrics.add({'text': text, 'timeMs': ms});
          }
        }
      });
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        plainLyrics = '';
        timedLyrics = [];
        credits = [];
      });
    } finally {
      if (mounted) {
        setState(() => loadingLyrics = false);
      }
    }
  }

  Future<void> _seekToLyric(int timeMs) async {
    final activePlayer = player;
    if (activePlayer == null || duration.inMilliseconds <= 0) {
      return;
    }
    final target = timeMs.clamp(0, duration.inMilliseconds);
    await activePlayer.seek(Duration(milliseconds: target));
  }

  Future<void> _startSleepTimer(int minutes) async {
    await SleepMode.instance.startTimer(minutes);
    await _announceAction('Sleep timer set for $minutes minutes.');
  }

  Future<void> _cancelSleepTimer() async {
    SleepMode.instance.cancelTimer();
    await _announceAction('Sleep timer canceled.');
  }

  Future<String?> _promptForText({
    required String title,
    required String label,
    String initialValue = '',
    String? helper,
  }) async {
    final controller = TextEditingController(text: initialValue);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          decoration: InputDecoration(labelText: label, helperText: helper),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    final trimmed = value?.trim() ?? '';
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _appendActivity({
    required String type,
    required String targetType,
    required String targetId,
    String visibility = 'private',
    Map<String, dynamic> metadata = const {},
  }) async {
    await music.appendActivity(
      widget.profileId,
      actorUserId: _currentUserId,
      type: type,
      targetType: targetType,
      targetId: targetId,
      visibility: visibility,
      metadata: metadata,
    );
    socialFeed = await music.activityFeed(
      widget.profileId,
      includePrivate: true,
    );
  }

  Future<void> _shareEntity({
    required String contentType,
    required String contentId,
    required String label,
    required List<String> trackIds,
    Map<String, dynamic> metadata = const {},
    String? subject,
  }) async {
    final nav = client;
    if (nav == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Connect a music server before sharing.'),
          ),
        );
      }
      return;
    }
    final ids = trackIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList();
    if (ids.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Nothing to share yet.')));
      }
      return;
    }
    final options = await showDialog<_ShareLinkOptions>(
      context: context,
      builder: (context) => _ShareOptionsDialog(label: label),
    );
    if (options == null || !mounted) {
      return;
    }
    Map<String, dynamic> share;
    try {
      share = await nav.createShare(
        ids: ids,
        description: label,
        expires: options.expiresAt,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not create share link: $e')),
        );
      }
      return;
    }
    final link = share['url']?.toString().trim() ?? '';
    final shareId = share['id']?.toString().trim() ?? '';
    final expiresAt = _parseShareDateTime(share['expires']);
    if (link.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('The music server did not return a share link.'),
          ),
        );
      }
      return;
    }
    if (!mounted) {
      return;
    }
    final shouldShare = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Share link ready'),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              SelectableText(link),
              const SizedBox(height: 8),
              Text(
                options.allowDownload
                    ? 'In-app, recipients will see a download option for this share.'
                    : 'In-app, recipients can only stream this share — no download button is shown.',
                style: TextStyle(color: _MusicPaint.onSurface70, fontSize: 12),
              ),
              const SizedBox(height: 4),
              Text(
                'Opened in a browser, downloads follow the music server\'s own setting.',
                style: TextStyle(color: _MusicPaint.onSurface70, fontSize: 12),
              ),
              if (options.expiresAt != null) ...[
                const SizedBox(height: 4),
                Text(
                  'Expires ${options.expiresAt!.toLocal()}',
                  style: TextStyle(
                    color: _MusicPaint.onSurface70,
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: link));
              if (context.mounted) {
                Navigator.pop(context, false);
              }
            },
            child: const Text('Copy link'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Done'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Share now'),
          ),
        ],
      ),
    );
    if (shouldShare == true) {
      await SharePlus.instance.share(
        ShareParams(
          text: '$label\n$link',
          subject: subject ?? 'Shared from MILLITOP Music',
        ),
      );
    }
    await music.upsertRemoteShare(widget.profileId, {
      'shareId': shareId,
      'url': link,
      'description': label,
      'contentType': contentType,
      'contentId': contentId,
      'allowDownload': options.allowDownload,
      if (expiresAt != null) 'expiresAtUtc': expiresAt.toIso8601String(),
      'createdAtUtc': DateTime.now().toUtc().toIso8601String(),
    });
    remoteShares = await music.remoteShares(widget.profileId);
    await _appendActivity(
      type: 'share',
      targetType: contentType,
      targetId: contentId,
      visibility: 'public',
      metadata: {
        'label': label,
        'link': link,
        if (shareId.isNotEmpty) 'shareId': shareId,
        if (expiresAt != null) 'expiresAtUtc': expiresAt.toIso8601String(),
        'allowDownload': options.allowDownload,
      },
    );
    if (mounted) {
      setState(() => status = 'Share link ready for $label');
    }
  }

  Future<void> _shareTrack(MusicTrack track) async {
    await _shareEntity(
      contentType: 'track',
      contentId: track.id,
      trackIds: [track.id],
      label: '${track.title} — ${track.artist} • ${track.album}',
      metadata: {'artist': track.artist, 'album': track.album},
      subject: 'Now playing: ${track.title}',
    );
    await _announceAction('Track shared.');
  }

  Future<void> _shareAlbum(
    String albumName,
    List<MusicTrack> albumTracks,
  ) async {
    final normalizedId = 'album:${albumName.trim().toLowerCase()}';
    final artist = albumTracks.isEmpty ? '' : albumTracks.first.artist;
    await _shareEntity(
      contentType: 'album',
      contentId: normalizedId,
      trackIds: albumTracks.map((track) => track.id).toList(),
      label: '$albumName${artist.trim().isEmpty ? '' : ' — $artist'}',
      metadata: {'trackCount': albumTracks.length, 'artist': artist},
      subject: 'Album share: $albumName',
    );
  }

  Future<void> _shareArtist(
    String artistName,
    List<MusicTrack> artistTracks,
  ) async {
    await _shareEntity(
      contentType: 'artist',
      contentId: 'artist:${artistName.trim().toLowerCase()}',
      trackIds: artistTracks.map((track) => track.id).toList(),
      label: '$artistName • ${artistTracks.length} songs',
      metadata: {'trackCount': artistTracks.length},
      subject: 'Artist share: $artistName',
    );
  }

  Future<void> _sharePlaylist(MusicPlaylist playlist) async {
    await _shareEntity(
      contentType: 'playlist',
      contentId: playlist.id,
      trackIds: playlist.tracks.map((track) => track.id).toList(),
      label: '${playlist.name} • ${playlist.tracks.length} tracks',
      metadata: {'trackCount': playlist.tracks.length},
      subject: 'Playlist share: ${playlist.name}',
    );
  }

  Future<void> _commentOnTarget({
    required String targetType,
    required String targetId,
    required String label,
  }) async {
    final text = await _promptForText(
      title: 'Add comment',
      label: 'Comment on $label',
      helper: 'Comments are logged in activity and moderation feed.',
    );
    if (text == null) {
      return;
    }
    await music.addComment(
      widget.profileId,
      targetType: targetType,
      targetId: targetId,
      userId: _currentUserId,
      text: text,
    );
    await _appendActivity(
      type: 'comment',
      targetType: targetType,
      targetId: targetId,
      visibility: 'public',
      metadata: {'text': text},
    );
    if (mounted) {
      setState(() => status = 'Comment added.');
    }
  }

  Future<void> _reportTarget({
    required String targetType,
    required String targetId,
    required String label,
  }) async {
    final details = await _promptForText(
      title: 'Report content',
      label: 'Reason for reporting',
      helper: 'Describe the issue for moderation review.',
    );
    if (details == null) {
      return;
    }
    await music.fileAbuseReport(
      widget.profileId,
      reporterUserId: _currentUserId,
      targetType: targetType,
      targetId: targetId,
      details: details,
    );
    await music.addModerationAction(
      widget.profileId,
      moderatorUserId: _currentUserId,
      action: 'report_submitted',
      targetType: targetType,
      targetId: targetId,
      reason: details,
    );
    if (mounted) {
      setState(() => status = 'Report submitted for $label.');
    }
  }

  Future<void> _openFeedPanel() async {
    await _loadSocialState();
    if (!mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Activity feed'),
        content: SizedBox(
          width: 520,
          height: 420,
          child: socialFeed.isEmpty
              ? const Center(child: Text('No activity yet.'))
              : ListView.builder(
                  itemCount: socialFeed.length,
                  itemBuilder: (context, index) {
                    final item = socialFeed[index];
                    final type = item['type']?.toString() ?? 'activity';
                    final targetType = item['targetType']?.toString() ?? 'item';
                    final targetId = item['targetId']?.toString() ?? '';
                    final created = item['createdAtUtc']?.toString() ?? '';
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.bolt_outlined),
                      title: Text('$type • $targetType'),
                      subtitle: Text('$targetId\n$created'),
                      isThreeLine: true,
                    );
                  },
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

  Future<void> _openProfileScreen() async {
    await _loadSocialState();
    if (!mounted) {
      return;
    }
    final displayNameController = TextEditingController(
      text: publicProfileState['displayName']?.toString() ?? '',
    );
    final bioController = TextEditingController(
      text: publicProfileState['bio']?.toString() ?? '',
    );
    final followController = TextEditingController();
    final blockController = TextEditingController();
    var isPublic = publicProfileState['enabled'] == true;
    var historyPublic = historyVisibility == 'public';
    var allowInvites = invitationControlState['allowInvites'] != false;
    var invitePolicy =
        invitationControlState['invitePolicy']?.toString() ?? 'everyone';
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Social profile'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SwitchListTile(
                    value: isPublic,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Public profile'),
                    onChanged: (value) => setLocal(() => isPublic = value),
                  ),
                  SwitchListTile(
                    value: historyPublic,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Public listening history'),
                    onChanged: (value) => setLocal(() => historyPublic = value),
                  ),
                  TextField(
                    controller: displayNameController,
                    decoration: const InputDecoration(
                      labelText: 'Display name',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: bioController,
                    maxLines: 2,
                    decoration: const InputDecoration(labelText: 'Bio'),
                  ),
                  const SizedBox(height: 12),
                  const Text('Invitation controls'),
                  SwitchListTile(
                    value: allowInvites,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Allow invitations'),
                    onChanged: (value) => setLocal(() => allowInvites = value),
                  ),
                  DropdownButton<String>(
                    value: invitePolicy,
                    isExpanded: true,
                    onChanged: (value) {
                      if (value == null) {
                        return;
                      }
                      setLocal(() => invitePolicy = value);
                    },
                    items: const [
                      DropdownMenuItem(
                        value: 'everyone',
                        child: Text('Policy: everyone'),
                      ),
                      DropdownMenuItem(
                        value: 'following',
                        child: Text('Policy: following'),
                      ),
                      DropdownMenuItem(
                        value: 'none',
                        child: Text('Policy: none'),
                      ),
                    ],
                  ),
                  const Divider(),
                  const Text('Follow users'),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: followController,
                          decoration: const InputDecoration(
                            hintText: 'user id',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          final target = followController.text.trim();
                          if (target.isEmpty) {
                            return;
                          }
                          await music.followUser(widget.profileId, target);
                          followedUsers = await music.followedUsers(
                            widget.profileId,
                          );
                          followController.clear();
                          setLocal(() {});
                        },
                        child: const Text('Follow'),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final id in followedUsers)
                        InputChip(
                          label: Text(id),
                          onDeleted: () async {
                            await music.unfollowUser(widget.profileId, id);
                            followedUsers = await music.followedUsers(
                              widget.profileId,
                            );
                            setLocal(() {});
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text('Blocked users'),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: blockController,
                          decoration: const InputDecoration(
                            hintText: 'user id',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          final target = blockController.text.trim();
                          if (target.isEmpty) {
                            return;
                          }
                          await music.blockUser(widget.profileId, target);
                          blockedSocialUsers = await music.blockedUsers(
                            widget.profileId,
                          );
                          blockController.clear();
                          setLocal(() {});
                        },
                        child: const Text('Block'),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final id in blockedSocialUsers)
                        InputChip(
                          label: Text(id),
                          onDeleted: () async {
                            await music.unblockUser(widget.profileId, id);
                            blockedSocialUsers = await music.blockedUsers(
                              widget.profileId,
                            );
                            setLocal(() {});
                          },
                        ),
                    ],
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
            FilledButton(
              onPressed: () async {
                await music.savePublicProfile(
                  widget.profileId,
                  enabled: isPublic,
                  displayName: displayNameController.text,
                  bio: bioController.text,
                );
                await music.setPersonalHistoryVisibility(
                  widget.profileId,
                  historyPublic ? 'public' : 'private',
                );
                await music.saveInvitationControls(
                  widget.profileId,
                  allowInvites: allowInvites,
                  invitePolicy: invitePolicy,
                );
                await _loadSocialState();
                if (mounted) {
                  setState(() => status = 'Social profile updated.');
                }
                if (context.mounted) {
                  Navigator.pop(context);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openModerationPanel() async {
    final reports = await music.abuseReports(widget.profileId);
    final actions = await music.moderationActions(widget.profileId);
    if (!mounted) {
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Moderation & reports'),
        content: SizedBox(
          width: 580,
          height: 440,
          child: ListView(
            children: [
              const Text(
                'Abuse reports',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              if (reports.isEmpty)
                const Text('No abuse reports.')
              else
                for (final report in reports.take(50))
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.report_gmailerrorred_outlined),
                    title: Text(
                      '${report['targetType'] ?? 'item'} • ${report['targetId'] ?? ''}',
                    ),
                    subtitle: Text(report['details']?.toString() ?? ''),
                  ),
              const Divider(),
              const Text(
                'Moderation actions',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              if (actions.isEmpty)
                const Text('No moderation actions.')
              else
                for (final action in actions.take(50))
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.shield_outlined),
                    title: Text(action['action']?.toString() ?? 'action'),
                    subtitle: Text(
                      '${action['targetType'] ?? 'item'} • ${action['targetId'] ?? ''}\n${action['reason'] ?? ''}',
                    ),
                    isThreeLine: true,
                  ),
            ],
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

  Future<void> _openSocialCenter() async {
    await _loadSocialState();
    if (!mounted) {
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => FractionallySizedBox(
        heightFactor: 0.9,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Social center',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () => unawaited(_openProfileScreen()),
                    icon: const Icon(Icons.person_outline),
                    label: const Text('Profile'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => unawaited(_openFeedPanel()),
                    icon: const Icon(Icons.dynamic_feed_outlined),
                    label: const Text('Activity feed'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => unawaited(_openModerationPanel()),
                    icon: const Icon(Icons.admin_panel_settings_outlined),
                    label: const Text('Moderation'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView(
                  children: [
                    Text('Followed users: ${followedUsers.length}'),
                    const SizedBox(height: 4),
                    Text('Blocked users: ${blockedSocialUsers.length}'),
                    const SizedBox(height: 4),
                    Text(
                      'Profile visibility: ${publicProfileState['enabled'] == true ? 'Public' : 'Private'}',
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'History visibility: ${historyVisibility == 'public' ? 'Public' : 'Private'}',
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Share links',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () => unawaited(
                            _refreshRemoteSharesFromServer(silent: false),
                          ),
                          icon: const Icon(Icons.refresh, size: 16),
                          label: const Text('Refresh'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (remoteShares.isEmpty)
                      const Text('No share links yet.')
                    else
                      for (final share in remoteShares.take(30))
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.link_outlined),
                          title: Text(
                            share['description']
                                        ?.toString()
                                        .trim()
                                        .isNotEmpty ==
                                    true
                                ? share['description']!.toString()
                                : (share['url']?.toString() ?? ''),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            [
                              if ((share['expiresAtUtc']?.toString() ?? '')
                                  .isNotEmpty)
                                'Expires ${share['expiresAtUtc']}'
                              else
                                'No expiration',
                              if ((share['shareId']?.toString() ?? '')
                                  .isNotEmpty)
                                'ID ${share['shareId']}',
                            ].join(' • '),
                          ),
                          trailing: Wrap(
                            spacing: 4,
                            children: [
                              IconButton(
                                tooltip: 'Copy link',
                                onPressed: () => unawaited(
                                  _copyShareLink(
                                    share['url']?.toString() ?? '',
                                  ),
                                ),
                                icon: const Icon(Icons.copy_outlined),
                              ),
                              IconButton(
                                tooltip: 'Change expiration',
                                onPressed: () =>
                                    unawaited(_editShareExpiration(share)),
                                icon: const Icon(Icons.schedule_outlined),
                              ),
                              IconButton(
                                tooltip: 'Remove share',
                                onPressed: () =>
                                    unawaited(_removeShareLink(share)),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
                          ),
                        ),
                    const SizedBox(height: 10),
                    const Text(
                      'Queue invitations',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    if (queueInvitationItems.isEmpty)
                      const Text('No invitations.')
                    else
                      for (final invitation in queueInvitationItems.take(10))
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.mail_outline),
                          title: Text(
                            'Queue ${invitation['queueId'] ?? ''} • ${invitation['invitedUserId'] ?? ''}',
                          ),
                          subtitle: Text(
                            'Status: ${invitation['status'] ?? 'pending'}',
                          ),
                          trailing:
                              invitation['status']?.toString() == 'pending'
                              ? Wrap(
                                  spacing: 6,
                                  children: [
                                    TextButton(
                                      onPressed: () async {
                                        await music.respondToQueueInvitation(
                                          widget.profileId,
                                          invitationId:
                                              invitation['id']?.toString() ??
                                              '',
                                          accept: false,
                                        );
                                        await _loadSocialState();
                                        if (context.mounted) {
                                          Navigator.pop(context);
                                        }
                                        if (mounted) {
                                          unawaited(_openSocialCenter());
                                        }
                                      },
                                      child: const Text('Decline'),
                                    ),
                                    FilledButton(
                                      onPressed: () async {
                                        await music.respondToQueueInvitation(
                                          widget.profileId,
                                          invitationId:
                                              invitation['id']?.toString() ??
                                              '',
                                          accept: true,
                                        );
                                        await _loadSocialState();
                                        if (context.mounted) {
                                          Navigator.pop(context);
                                        }
                                        if (mounted) {
                                          unawaited(_openSocialCenter());
                                        }
                                      },
                                      child: const Text('Accept'),
                                    ),
                                  ],
                                )
                              : null,
                        ),
                    const SizedBox(height: 10),
                    const Text(
                      'Recent social activity',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    if (socialFeed.isEmpty)
                      const Text('No activity yet.')
                    else
                      for (final item in socialFeed.take(12))
                        ListTile(
                          dense: true,
                          leading: const Icon(Icons.bubble_chart_outlined),
                          title: Text(
                            '${item['type'] ?? 'activity'} • ${item['targetType'] ?? 'item'}',
                          ),
                          subtitle: Text(
                            '${item['targetId'] ?? ''}\n${item['createdAtUtc'] ?? ''}',
                          ),
                          isThreeLine: true,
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

  Future<void> _copyShareLink(String link) async {
    final value = link.trim();
    if (value.isEmpty) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted) {
      setState(() => status = 'Share link copied.');
    }
  }

  Future<void> _removeShareLink(Map<String, dynamic> share) async {
    final shareId = share['shareId']?.toString().trim() ?? '';
    final nav = client;
    if (shareId.isNotEmpty && nav != null) {
      try {
        await nav.deleteShare(shareId);
      } catch (error) {
        if (mounted) {
          setState(
            () => status = 'Could not remove share from Navidrome: $error',
          );
        }
        return;
      }
    }
    if (shareId.isNotEmpty) {
      await music.removeRemoteShare(widget.profileId, shareId);
    }
    remoteShares = await music.remoteShares(widget.profileId);
    if (mounted) {
      setState(() => status = 'Share link removed.');
    }
  }

  Future<void> _editShareExpiration(Map<String, dynamic> share) async {
    final shareId = share['shareId']?.toString().trim() ?? '';
    if (shareId.isEmpty) {
      return;
    }
    final nav = client;
    if (nav == null) {
      if (mounted) {
        setState(
          () => status = 'Connect to Navidrome to edit share expiration.',
        );
      }
      return;
    }
    final currentExpiry = _parseShareDateTime(share['expiresAtUtc']);
    final now = DateTime.now();
    final currentPreset = () {
      if (currentExpiry == null) {
        return _ShareExpiryPreset.never;
      }
      final delta = currentExpiry.difference(now).inDays;
      if (delta <= 1) {
        return _ShareExpiryPreset.oneDay;
      }
      if (delta <= 7) {
        return _ShareExpiryPreset.oneWeek;
      }
      return _ShareExpiryPreset.oneMonth;
    }();
    final selected = await showDialog<_ShareExpiryPreset>(
      context: context,
      builder: (context) {
        var local = currentPreset;
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Edit share expiration'),
            content: DropdownButtonFormField<_ShareExpiryPreset>(
              initialValue: local,
              decoration: const InputDecoration(
                labelText: 'Expires',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              items: const [
                DropdownMenuItem(
                  value: _ShareExpiryPreset.never,
                  child: Text('Never'),
                ),
                DropdownMenuItem(
                  value: _ShareExpiryPreset.oneDay,
                  child: Text('In 1 day'),
                ),
                DropdownMenuItem(
                  value: _ShareExpiryPreset.oneWeek,
                  child: Text('In 1 week'),
                ),
                DropdownMenuItem(
                  value: _ShareExpiryPreset.oneMonth,
                  child: Text('In 1 month'),
                ),
              ],
              onChanged: (value) {
                if (value == null) {
                  return;
                }
                setDialogState(() => local = value);
              },
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, local),
                child: const Text('Update'),
              ),
            ],
          ),
        );
      },
    );
    if (selected == null) {
      return;
    }
    final expiresAt = switch (selected) {
      _ShareExpiryPreset.never => null,
      _ShareExpiryPreset.oneDay => now.add(const Duration(days: 1)),
      _ShareExpiryPreset.oneWeek => now.add(const Duration(days: 7)),
      _ShareExpiryPreset.oneMonth => now.add(const Duration(days: 30)),
    };
    Map<String, dynamic> updated;
    try {
      updated = await nav.updateShare(
        shareId: shareId,
        expires: expiresAt,
        clearExpires: expiresAt == null,
      );
    } catch (error) {
      if (mounted) {
        setState(() => status = 'Could not update share expiration: $error');
      }
      return;
    }
    await music.upsertRemoteShare(widget.profileId, {
      ...share,
      ..._mapRemoteShare(updated),
    });
    remoteShares = await music.remoteShares(widget.profileId);
    if (mounted) {
      setState(() => status = 'Share expiration updated.');
    }
  }

  Future<void> _openAlbumContext(MusicTrack track) async {
    query.text = track.album;
    _setSection(_MusicSection.albums);
  }

  Future<void> _openArtistContext(MusicTrack track) async {
    query.text = track.artist;
    _setSection(_MusicSection.artists);
  }

  Future<void> _presentPlayerSheetIfNeeded() async {
    if (!mounted || playerSheetOpen) {
      return;
    }
    final compact = MediaQuery.sizeOf(context).width < 1100;
    if (!compact || activeTrack == null) {
      return;
    }
    playerSheetOpen = true;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          FractionallySizedBox(heightFactor: 0.94, child: _livePlayerSheet()),
    );
    if (mounted) {
      setState(() => playerSheetOpen = false);
    } else {
      playerSheetOpen = false;
    }
  }

  Future<void> _togglePin({required String type, required String value}) async {
    final target = switch (type) {
      'album' => pinnedAlbums,
      'artist' => pinnedArtists,
      'playlist' => pinnedPlaylists,
      _ => pinnedAlbums,
    };
    if (target.contains(value)) {
      target.remove(value);
      await _announceAction('Unpinned $value');
    } else {
      target.add(value);
      await _announceAction('Pinned $value');
    }
    if (mounted) {
      setState(() {});
    }
    unawaited(_persistUiState());
  }

  Future<void> _openHomeCustomization() async {
    final choices = <String>{...homeSectionOrder};
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Customize home'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in const [
                  'recents',
                  'favorites',
                  'mostPlayed',
                  'pinned',
                ])
                  CheckboxListTile(
                    value: choices.contains(item),
                    title: Text(item),
                    onChanged: (value) {
                      setLocal(() {
                        if (value == true) {
                          choices.add(item);
                        } else {
                          choices.remove(item);
                        }
                      });
                    },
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
                homeSectionOrder
                  ..clear()
                  ..addAll(choices);
                if (homeSectionOrder.isEmpty) {
                  homeSectionOrder.add('recents');
                }
                Navigator.pop(context);
              },
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (mounted) {
      setState(() {});
    }
    unawaited(_persistUiState());
  }

  Future<void> _toggleTrackSelection(MusicTrack track) async {
    if (selectedTrackIds.contains(track.id)) {
      selectedTrackIds.remove(track.id);
    } else {
      selectedTrackIds.add(track.id);
    }
    if (mounted) {
      setState(() {});
    }
    await HapticFeedback.selectionClick();
  }

  Future<void> _addSelectedToQueue(List<MusicTrack> universe) async {
    final tracks = universe
        .where((item) => selectedTrackIds.contains(item.id))
        .toList();
    if (tracks.isEmpty) {
      return;
    }
    await _addTracksLast(tracks, sourceLabel: 'Multi-select add');
    selectedTrackIds.clear();
    if (mounted) {
      setState(() => multiSelectMode = false);
    }
    await _announceAction('Added ${tracks.length} selected tracks to queue.');
  }

  Future<void> _removeFirstQueuedTrackById(String trackId) async {
    final index = activeQueue.indexWhere((item) => item.track.id == trackId);
    if (index < 0) {
      return;
    }
    await _removeQueueEntryAt(index);
  }

  void _setSection(_MusicSection next) {
    if (!mounted) {
      return;
    }
    setState(() => section = next);
    if (next == _MusicSection.favorites) {
      unawaited(_refreshFavoritesFromServerIfConnected(silent: false));
    }
    unawaited(HapticFeedback.selectionClick());
    unawaited(_persistUiState());
  }


  // ---- Discover ------------------------------------------------------------
  List<MusicTrack>? _discoverNew;
  List<MusicTrack>? _discoverMissed;
  bool _discoverLoading = false;
  String? _moodBusy;

  static const _moods = <(String, IconData, List<String>, int?)>[
    ('Chill', Icons.spa_outlined, ['Chill', 'Ambient', 'Lo-Fi', 'Acoustic', 'Jazz', 'Soul'], null),
    ('Focus', Icons.center_focus_strong_outlined, ['Instrumental', 'Classical', 'Ambient', 'Electronic', 'Soundtrack'], null),
    ('Workout', Icons.fitness_center, ['Hip-Hop', 'Rock', 'Electronic', 'Dance', 'Metal', 'Rap'], null),
    ('Party', Icons.celebration_outlined, ['Dance', 'Pop', 'Hip-Hop', 'R&B', 'Funk'], null),
    ('Late night', Icons.nightlight_outlined, ['R&B', 'Soul', 'Jazz', 'Blues', 'Trip Hop'], null),
    ('Throwback', Icons.history, ['Rock', 'Pop', 'Soul', 'Funk', 'Disco'], 2005),
  ];

  Future<void> _loadDiscover({bool force = false}) async {
    final nav = client;
    if (nav == null || _discoverLoading) return;
    if (!force && _discoverNew != null) return;
    setState(() => _discoverLoading = true);
    List<MusicTrack> fresh = const [];
    List<MusicTrack> missed = const [];
    try {
      fresh = await nav.newestSongs(albums: 10);
    } catch (_) {}
    try {
      final pool = await nav.randomSongs(limit: 60);
      missed = [
        for (final track in pool)
          if ((playCounts[track.id] ?? 0) == 0) track,
      ];
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _discoverNew = fresh;
      _discoverMissed = missed.take(14).toList();
      _discoverLoading = false;
    });
  }

  /// A mood mix: tries each genre for the mood until the library has enough
  /// songs, falls back to a random mix, then plays it.
  Future<void> _playMood(
    String label,
    List<String> genres,
    int? beforeYear,
  ) async {
    final nav = client;
    if (nav == null || _moodBusy != null) return;
    setState(() => _moodBusy = label);
    var songs = <MusicTrack>[];
    try {
      for (final genre in genres) {
        final found = await nav.randomSongs(
          limit: 30,
          genre: genre,
          toYear: beforeYear,
        );
        final known = {for (final song in songs) song.id};
        songs = [
          ...songs,
          for (final song in found)
            if (!known.contains(song.id)) song,
        ];
        if (songs.length >= 30) break;
      }
      if (songs.length < 10) {
        songs = [...songs, ...await nav.randomSongs(limit: 30)];
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() => _moodBusy = null);
    if (songs.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Could not build that mix right now.')),
      );
      return;
    }
    songs = songs.take(40).toList()..shuffle();
    await _playFromList(songs, 0);
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text('$label mix · ${songs.length} songs'),
        action: SnackBarAction(
          label: 'Save as playlist',
          onPressed: () => unawaited(_saveMoodPlaylist(label, songs)),
        ),
      ),
    );
  }

  Future<void> _saveMoodPlaylist(String label, List<MusicTrack> songs) async {
    final nav = client;
    if (nav == null) return;
    try {
      await nav.createPlaylist('$label mix', [for (final s in songs) s.id]);
      playlists = await music.playlists(widget.profileId);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('Saved "$label mix" to Playlists.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Could not save the playlist.')),
        );
      }
    }
  }

  Widget _discoverShelfTitle(String title, {String? subtitle}) => Padding(
    padding: const EdgeInsets.only(top: 22, bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              subtitle,
              style: TextStyle(color: _MusicPaint.onSurface70),
            ),
          ),
      ],
    ),
  );

  Widget _discoverTrackRow(List<MusicTrack> tracks, bool compact) {
    final width = compact ? 150.0 : 180.0;
    return SizedBox(
      height: width + 64,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: tracks.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final track = tracks[index];
          return SizedBox(
            width: width,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => unawaited(_playFromList(tracks, index)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: width,
                    height: width,
                    child: _coverArt(track, radius: 12),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    track.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: _MusicPaint.onSurface70,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _discoverBody(bool compact) {
    if (_discoverNew == null && !_discoverLoading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadDiscover());
      });
    }
    final tracks = librarySongs.isNotEmpty ? librarySongs : _libraryTracks;
    final byArtist = <String, int>{};
    var totalPlays = 0;
    for (final track in tracks) {
      final count = playCounts[track.id] ?? 0;
      if (count <= 0 || track.artist.trim().isEmpty) continue;
      totalPlays += count;
      byArtist[track.artist] = (byArtist[track.artist] ?? 0) + count;
    }
    final topArtists = byArtist.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final yours = [
      for (final list in playlists)
        if (list.tracks.isNotEmpty) list,
    ]..sort((a, b) => b.createdAtUtc.compareTo(a.createdAtUtc));
    final fresh = _discoverNew ?? const <MusicTrack>[];
    final missed = _discoverMissed ?? const <MusicTrack>[];
    return ListView(
      key: const PageStorageKey('discover-list'),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Discover',
                style: TextStyle(fontSize: 34, fontWeight: FontWeight.w800),
              ),
            ),
            IconButton(
              tooltip: 'Refresh',
              onPressed: _discoverLoading
                  ? null
                  : () => unawaited(_loadDiscover(force: true)),
              icon: _discoverLoading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
            ),
          ],
        ),
        Text(
          'New arrivals, mixes for your mood and songs you have not heard yet.',
          style: TextStyle(color: _MusicPaint.onSurface70),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ActionChip(
              avatar: const Icon(Icons.music_note_rounded, size: 18),
              label: const Text('Songs'),
              onPressed: () => _setSection(_MusicSection.songs),
            ),
            ActionChip(
              avatar: const Icon(Icons.album_outlined, size: 18),
              label: const Text('Albums'),
              onPressed: () => _setSection(_MusicSection.albums),
            ),
            ActionChip(
              avatar: const Icon(Icons.person_outline, size: 18),
              label: const Text('Artists'),
              onPressed: () => _setSection(_MusicSection.artists),
            ),
            ActionChip(
              avatar: const Icon(Icons.queue_music, size: 18),
              label: const Text('Playlists'),
              onPressed: () => _setSection(_MusicSection.playlists),
            ),
          ],
        ),
        _discoverShelfTitle(
          'Mix for your mood',
          subtitle: 'Pick one and it starts playing. Save it if you like it.',
        ),
        Wrap(
          key: const ValueKey('music-mood-chips'),
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final mood in _moods)
              FilledButton.tonalIcon(
                onPressed: _moodBusy == null
                    ? () => unawaited(_playMood(mood.$1, mood.$3, mood.$4))
                    : null,
                icon: _moodBusy == mood.$1
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(mood.$2),
                label: Text(mood.$1),
              ),
          ],
        ),
        if (fresh.isNotEmpty) ...[
          _discoverShelfTitle(
            'New in your library',
            subtitle: 'The newest albums on your server.',
          ),
          _discoverTrackRow(fresh.take(20).toList(), compact),
        ],
        const SizedBox(height: 22),
        _curatedByMavaeShelf(compact),
        if (yours.isNotEmpty) ...[
          _discoverShelfTitle('Your playlists'),
          SizedBox(
            height: compact ? 210 : 240,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: yours.length.clamp(0, 12),
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final list = yours[index];
                final size = compact ? 150.0 : 180.0;
                return SizedBox(
                  width: size,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => unawaited(_playFromList(list.tracks, 0)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: size,
                          height: size,
                          child: _coverArt(list.tracks.first, radius: 12),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          list.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          '${list.tracks.length} songs',
                          style: TextStyle(
                            fontSize: 12,
                            color: _MusicPaint.onSurface70,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        if (missed.isNotEmpty) ...[
          _discoverShelfTitle(
            'You may have missed',
            subtitle: 'Songs in your library you have never played.',
          ),
          _discoverTrackRow(missed, compact),
        ],
        if (topArtists.isNotEmpty) ...[
          _discoverShelfTitle(
            'Your listening',
            subtitle: '$totalPlays plays across ${byArtist.length} artists.',
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in topArtists.take(8))
                Chip(
                  avatar: const Icon(Icons.person_outline, size: 16),
                  label: Text('${entry.key} · ${entry.value}'),
                ),
            ],
          ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  /// The "Curated by Mavae" shelf on Music's home: her playlists, newest
  /// first, and a card to ask her for a new one.
  Widget _curatedByMavaeShelf(bool compact) {
    final cardWidth = compact ? 200.0 : 250.0;
    final mine = [
      for (final list in curated)
        if (list.tracks.isNotEmpty) list,
    ];
    return Column(
      key: const ValueKey('music-curated-by-mavae'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Row(
          children: [
            MavaeMark(size: 30),
            SizedBox(width: 10),
            Text(
              mavaeCuratedPrefix,
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Playlists Mavae makes from your own listening history.',
          style: TextStyle(color: _MusicPaint.onSurface70),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: compact ? 250 : 290,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: mine.length + 1,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              if (index == mine.length) {
                return SizedBox(
                  width: cardWidth,
                  child: Card(
                    child: InkWell(
                      key: const ValueKey('music-curate-new'),
                      onTap: _mavaeCurating
                          ? null
                          : () => unawaited(_askMavaeToCurate()),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            MavaeMark(size: 64, animate: _mavaeCurating),
                            const SizedBox(height: 14),
                            Text(
                              _mavaeCurating
                                  ? 'Mavae is listening through your history…'
                                  : 'Ask Mavae for a new playlist',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }
              final list = mine[index];
              final art = list.tracks.first;
              return SizedBox(
                width: cardWidth,
                child: Tooltip(
                  message: list.blurb,
                  child: Card(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => unawaited(() async {
                        await _playFromList(list.tracks, 0);
                        queueContextLabel = list.name;
                      }()),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                _coverArt(art, radius: 0),
                                const Positioned(
                                  left: 10,
                                  top: 10,
                                  child: MavaeMark(size: 34),
                                ),
                              ],
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  list.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  '$mavaeCuratedPrefix · ${list.tracks.length} songs',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: _MusicPaint.onSurface70,
                                    fontSize: 12,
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
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _withKeyboardShortcuts(Widget child) {
    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.space): _PlayPauseIntent(),
        SingleActivator(LogicalKeyboardKey.mediaPlayPause): _PlayPauseIntent(),
        SingleActivator(LogicalKeyboardKey.arrowRight, alt: true):
            _NextIntent(),
        SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
            _PreviousIntent(),
        SingleActivator(LogicalKeyboardKey.f2): _AskMavaeIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _AskMavaeIntent: CallbackAction<_AskMavaeIntent>(
            onInvoke: (_) => unawaited(MavaeAccess.show()),
          ),
          _PlayPauseIntent: _UnlessTyping<_PlayPauseIntent>(
            () => unawaited(_togglePlayPause()),
          ),
          _NextIntent: CallbackAction<_NextIntent>(
            onInvoke: (_) => unawaited(_playNextTrackInQueue()),
          ),
          _PreviousIntent: CallbackAction<_PreviousIntent>(
            onInvoke: (_) => unawaited(_playPreviousTrackInQueue()),
          ),
        },
        child: Focus(autofocus: true, child: child),
      ),
    );
  }

  Future<void> _toggleFavorite(MusicTrack track) async {
    final next = !_isFavorite(track.id);
    final nav = client;
    if (nav != null) {
      try {
        await nav.setSongFavorite(track.id, next);
        await _syncFavoritesFromServer(nav);
      } catch (_) {
        if (mounted) {
          setState(() {
            status = 'Could not update favorite on Navidrome.';
          });
        }
        return;
      }
    }
    await music.setFavorite(widget.profileId, track, next);
    favorites = await music.favorites(widget.profileId);
    await _syncProfileState();
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _exitToAppHome() async {
    if (!mounted) {
      return;
    }
    await Navigator.of(context).maybePop();
  }

  Future<void> _createStation(MusicTrack seed) async {
    final nav = client;
    if (nav == null) {
      if (mounted) {
        setState(() => status = 'Connect to Navidrome to start a radio.');
      }
      return;
    }
    final custom = stationName.text.trim();
    final label = custom.isEmpty ? 'Song Radio · ${seed.title}' : custom;
    setState(() => status = 'Building station from ${seed.title}...');
    try {
      final queue = await nav.stationFromSeed(seed, limit: 500);
      final station = MusicStation(
        id: const Uuid().v4(),
        name: label,
        seedTrackId: seed.id,
        seedTitle: seed.title,
        createdAtUtc: DateTime.now().toUtc(),
        queue: queue,
      );
      await music.upsertStation(widget.profileId, station);
      stations = await music.stations(widget.profileId);
      unawaited(_syncProfileState());
      if (!mounted) {
        return;
      }
      setState(() {
        stationName.clear();
        status = 'Radio started: ${station.name} (${queue.length + 1} songs)';
      });
      // Actually start playing the radio: seed song first, then the station.
      queueContextLabel = label;
      await _playTrack(
        seed,
        queue: _entriesFromTracks(
          [seed, ...queue],
          type: _QueueEntryType.recommendation,
          sourceLabel: label,
        ),
        queueIndex: 0,
        queueSourceLabel: label,
      );
    } catch (error) {
      AppLog.warn(
        LogCategory.playback,
        'Song radio failed.',
        details: {'trackId': seed.id, 'error': '$error'},
      );
      if (mounted) {
        setState(() => status = 'Could not start radio: $error');
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Could not start song radio.')),
        );
      }
    }
  }

  Future<void> _createPlaylistFromName() async {
    final name = playlistName.text.trim();
    if (name.isEmpty) {
      return;
    }
    final playlist = MusicPlaylist(
      id: const Uuid().v4(),
      name: name,
      createdAtUtc: DateTime.now().toUtc(),
      tracks: const [],
    );
    await music.upsertPlaylist(widget.profileId, playlist);
    playlists = await music.playlists(widget.profileId);
    await _syncProfileState();
    if (mounted) {
      setState(() {
        playlistName.clear();
      });
      _setSection(_MusicSection.playlists);
    }
  }

  Future<void> _addTrackToPlaylist(
    MusicTrack track,
    MusicPlaylist playlist,
  ) async {
    final next = [
      track,
      ...playlist.tracks.where((item) => item.id != track.id),
    ];
    await music.upsertPlaylist(
      widget.profileId,
      MusicPlaylist(
        id: playlist.id,
        name: playlist.name,
        createdAtUtc: playlist.createdAtUtc,
        tracks: next,
      ),
    );
    playlists = await music.playlists(widget.profileId);
    await _syncProfileState();
    if (mounted) {
      setState(() => status = 'Added to ${playlist.name}');
    }
  }

  Future<void> _pickPlaylistForTrack(MusicTrack track) async {
    if (playlists.isEmpty) {
      await addToMixedPlaylist(
        context,
        profileId: widget.profileId,
        item: HubItem.song(track),
      );
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add to playlist'),
        content: SizedBox(
          width: math.min(360, MediaQuery.sizeOf(context).width - 48),
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                key: const ValueKey('music-mixed-playlist'),
                leading: const Icon(Icons.playlist_add_circle_outlined),
                title: const Text('Mixed playlist...'),
                subtitle: const Text('Mix with videos, shows and podcasts'),
                onTap: () {
                  Navigator.pop(context);
                  unawaited(
                    addToMixedPlaylist(
                      this.context,
                      profileId: widget.profileId,
                      item: HubItem.song(track),
                    ),
                  );
                },
              ),
              const Divider(),
              for (final list in playlists)
                ListTile(
                  leading: const Icon(Icons.queue_music),
                  title: Text(list.name),
                  onTap: () {
                    Navigator.pop(context);
                    unawaited(_addTrackToPlaylist(track, list));
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _exportPlaylist(MusicPlaylist playlist) async {
    final file = await music.exportPlaylistAsM3u(
      widget.profileId,
      playlistId: playlist.id,
    );
    await _appendActivity(
      type: 'playlist_export',
      targetType: 'playlist',
      targetId: playlist.id,
      visibility: 'private',
      metadata: {'path': file.path},
    );
    if (mounted) {
      setState(() => status = 'Exported ${playlist.name} to ${file.path}');
    }
  }

  Future<void> _togglePlaylistPublic(MusicPlaylist playlist) async {
    final current = await music.isPlaylistPublic(widget.profileId, playlist.id);
    await music.setPlaylistPublic(
      widget.profileId,
      playlistId: playlist.id,
      isPublic: !current,
    );
    await _appendActivity(
      type: 'playlist_visibility',
      targetType: 'playlist',
      targetId: playlist.id,
      visibility: 'private',
      metadata: {'public': !current},
    );
    if (mounted) {
      setState(() {
        status = !current
            ? '${playlist.name} is now public.'
            : '${playlist.name} is now private.';
      });
    }
  }

  Future<void> _configureCollaborativePlaylist(MusicPlaylist playlist) async {
    final editors = await _promptForText(
      title: 'Collaborative playlist editors',
      label: 'Comma-separated user IDs',
      helper: 'Example: profile-2, profile-9',
    );
    if (editors == null) {
      return;
    }
    final ids = editors
        .split(',')
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toSet()
        .toList();
    await music.setCollaborativePlaylist(
      widget.profileId,
      playlistId: playlist.id,
      enabled: ids.isNotEmpty,
      editorUserIds: ids,
    );
    await _appendActivity(
      type: 'collaborative_playlist_update',
      targetType: 'playlist',
      targetId: playlist.id,
      visibility: 'private',
      metadata: {'editorCount': ids.length},
    );
    if (mounted) {
      setState(
        () => status = 'Updated collaborative editors for ${playlist.name}.',
      );
    }
  }

  Future<void> _inviteUserToSharedQueue() async {
    if (activeSharedQueueId.trim().isEmpty) {
      if (mounted) {
        setState(() => status = 'Create or join a shared queue first.');
      }
      return;
    }
    final userId = await _promptForText(
      title: 'Invite to queue',
      label: 'User ID',
      helper: 'Example: profile-2',
    );
    if (userId == null) {
      return;
    }
    await music.inviteToQueue(
      widget.profileId,
      queueId: activeSharedQueueId,
      invitedUserId: userId,
      role: 'listener',
    );
    await _appendActivity(
      type: 'queue_invite',
      targetType: 'shared_queue',
      targetId: activeSharedQueueId,
      visibility: 'private',
      metadata: {'invitedUserId': userId},
    );
    if (mounted) {
      setState(() => status = 'Invitation sent to $userId.');
    }
  }

  Future<void> _onTrackAction(MusicTrack track, _TrackAction action) async {
    switch (action) {
      case _TrackAction.playNow:
        if (mounted) {
          setState(() => status = 'Queue replaced with selected track.');
        }
        await _playTrack(track);
        break;
      case _TrackAction.playNext:
        await _playNext(track);
        break;
      case _TrackAction.playLast:
        await _playLast(track);
        break;
      case _TrackAction.addToQueue:
        await _addTracksLast([track], sourceLabel: 'Add to queue');
        break;
      case _TrackAction.share:
        await _shareTrack(track);
        break;
      case _TrackAction.comment:
        await _commentOnTarget(
          targetType: 'track',
          targetId: track.id,
          label: track.title,
        );
        break;
      case _TrackAction.report:
        await _reportTarget(
          targetType: 'track',
          targetId: track.id,
          label: track.title,
        );
        break;
      case _TrackAction.toggleFavorite:
        await _toggleFavorite(track);
        break;
      case _TrackAction.startRadio:
        await _createStation(track);
        break;
      case _TrackAction.addToPlaylist:
        await _pickPlaylistForTrack(track);
        break;
      case _TrackAction.download:
        await _downloadTrack(track);
        break;
    }
  }

  Future<void> _removeStation(MusicStation station) async {
    await music.removeStation(widget.profileId, station.id);
    await _syncProfileState();
    stations = await music.stations(widget.profileId);
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _seekRelative(int seconds) async {
    final activePlayer = player;
    if (activePlayer == null || duration <= Duration.zero) {
      return;
    }
    final target = (position + Duration(seconds: seconds)).inMilliseconds.clamp(
      0,
      duration.inMilliseconds,
    );
    await activePlayer.seek(Duration(milliseconds: target));
    unawaited(_savePlaybackSession());
  }

  /// Plays the current queue entry, from the saved position when the queue
  /// was restored from an earlier session.
  Future<void> _resumeActiveTrack() async {
    final track = activeTrack;
    if (track == null) {
      return;
    }
    await _playTrack(
      _withFreshStream(track),
      queue: activeQueue,
      queueIndex: activeQueueIndex,
      startAt: resumePosition,
    );
  }

  MusicTrack _withFreshStream(MusicTrack track) {
    final nav = client;
    if (nav == null) {
      return track;
    }
    return MusicTrack(
      id: track.id,
      title: track.title,
      artist: track.artist,
      album: track.album,
      genre: track.genre,
      year: track.year,
      durationSeconds: track.durationSeconds,
      coverArtId: track.coverArtId,
      streamUrl: nav.streamUri(track.id).toString(),
    );
  }

  Future<void> _togglePlayPause() async {
    final track = activeTrack;
    if (track == null) {
      // Nothing queued yet: Play starts the songs on screen.
      final tracks = _libraryTracks;
      if (tracks.isNotEmpty) {
        await _playFromList(tracks, 0);
      }
      return;
    }
    final activePlayer = player;
    if (activePlayer == null || loadedTrackId != track.id) {
      // The queue came from a saved session (or the track changed) but the
      // player has nothing loaded, so play() alone would do nothing.
      await _resumeActiveTrack();
      return;
    }
    if (playing) {
      MusicAudioFocus.instance.listenerTookControl();
      await activePlayer.pause();
      DeviceConnection.instance.setMediaActive('music', false);
      _logPlaybackAnalytics('music.playback.paused');
      unawaited(_savePlaybackSession());
      AudioBackgroundService.instance.updatePlayback(
        playing: false,
        position: position,
        duration: duration,
        buffering: trackLoading || playbackBuffering,
      );
      unawaited(_announceAction('Playback paused.'));
      final track = activeTrack;
      if (track != null) {
        unawaited(
          widgetService.update(
            title: track.title,
            artist: track.artist,
            playing: false,
          ),
        );
      }
    } else {
      if (!await MusicAudioFocus.instance.acquire('resume')) {
        if (mounted) {
          setState(() {
            playbackError =
                'Music can\'t start while a call is using your phone\'s audio.';
          });
        }
        return;
      }
      await activePlayer.play();
      DeviceConnection.instance.setMediaActive('music', true);
      _logPlaybackAnalytics(
        'music.playback.resumed',
        details: _playerSnapshot(),
      );
      AudioBackgroundService.instance.updatePlayback(
        playing: true,
        position: position,
        duration: duration,
        buffering: trackLoading || playbackBuffering,
      );
      unawaited(_announceAction('Playback resumed.'));
      final track = activeTrack;
      if (track != null) {
        unawaited(
          widgetService.update(
            title: track.title,
            artist: track.artist,
            playing: true,
          ),
        );
      }
    }
    unawaited(_savePlaybackSession());
  }

  Future<void> _pausePlayback({String reason = 'manual'}) async {
    final activePlayer = player;
    if (activePlayer == null) {
      return;
    }
    // A pause from the listener (screen, notification, headset, car) must
    // not be undone when a short interruption ends.
    MusicAudioFocus.instance.listenerTookControl();
    try {
      await activePlayer.pause();
      DeviceConnection.instance.setMediaActive('music', false);
      _logPlaybackAnalytics(
        'music.playback.paused',
        details: {'reason': reason},
      );
      AudioBackgroundService.instance.updatePlayback(
        playing: false,
        position: position,
        duration: duration,
        buffering: trackLoading || playbackBuffering,
      );
      unawaited(_savePlaybackSession());
    } catch (_) {}
  }

  /// "Play" from the notification, a headset, Bluetooth or the car. It only
  /// ever resumes what is already queued here: it never pauses music that is
  /// playing and never starts something new by itself, so a play key meant
  /// for another music app cannot start MILLITOP TV.
  Future<void> _playFromMediaSession() async {
    final track = activeTrack;
    if (track == null) {
      _logPlaybackAnalytics(
        'music.media_session.play_ignored',
        details: {'reason': 'nothing_queued'},
      );
      return;
    }
    if (playing && loadedTrackId == track.id) {
      _logPlaybackAnalytics(
        'music.media_session.play_ignored',
        details: {'reason': 'already_playing'},
      );
      return;
    }
    _logPlaybackAnalytics('music.media_session.play');
    await _togglePlayPause();
  }

  /// "Stop" from the notification, Bluetooth or the car pauses and keeps
  /// the queue. Some cars send Stop when they switch source, and that used
  /// to wipe the queue that had been built up.
  Future<void> _stopFromMediaSession() async {
    _logPlaybackAnalytics('music.media_session.stop');
    await _pausePlayback(reason: 'media_session_stop');
    unawaited(MusicAudioFocus.instance.release('media_session_stop'));
  }

  Future<void> _setVolume(double value) async {
    final activePlayer = player;
    if (activePlayer == null) {
      return;
    }
    await activePlayer.setVolume(value.clamp(0, 100));
  }

  String _clock(Duration value) {
    final total = value.inSeconds.clamp(0, 359999);
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  String _durationLabel(int seconds) {
    final safe = seconds < 0 ? 0 : seconds;
    final m = safe ~/ 60;
    final s = (safe % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _metadata(MusicTrack track) {
    final bits = <String>[
      track.album,
      if (track.year != null) '${track.year}',
      if (track.genre != null && track.genre!.trim().isNotEmpty) track.genre!,
    ];
    return bits.join(' • ');
  }

  String _sourceLabelForTrack(MusicTrack track) {
    final entry = downloadIndex[track.id];
    if (entry == null) {
      return 'Source: Streamed • Remote';
    }
    final exists = !kIsWeb && File(entry.filePath).existsSync();
    final mb = entry.sizeBytes <= 0
        ? ''
        : ' • ${(entry.sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    if (exists) {
      return 'Source: Downloaded • Local$mb';
    }
    return 'Source: Cached metadata only$mb';
  }

  String _audioFormatLabel(MusicTrack track) {
    final entry = downloadIndex[track.id];
    final source = entry != null ? entry.filePath : (track.streamUrl ?? '');
    final lower = source.toLowerCase();
    String format = 'Unknown format';
    if (lower.contains('.flac')) {
      format = 'FLAC';
    } else if (lower.contains('.mp3')) {
      format = 'MP3';
    } else if (lower.contains('.aac') || lower.contains('.m4a')) {
      format = 'AAC';
    } else if (lower.contains('.ogg') || lower.contains('.opus')) {
      format = 'Ogg/Opus';
    } else if (lower.contains('.wav')) {
      format = 'WAV';
    } else if (lower.isNotEmpty) {
      format = 'Container stream';
    }
    final size = entry == null || entry.sizeBytes <= 0
        ? ''
        : ' • ${(entry.sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '$format$size';
  }

  String _outputDeviceLabel() {
    if (DeviceConnection.instance.isConnected) {
      return 'Output: Household connected device';
    }
    return 'Output: System default device';
  }

  bool _reducedMotionActive(BuildContext context) {
    return reducedMotionOverride ||
        MediaQuery.maybeOf(context)?.disableAnimations == true;
  }

  double _animationTurnsMultiplier(BuildContext context) {
    if (_reducedMotionActive(context)) {
      return 0;
    }
    return switch (animationIntensity) {
      _AnimationIntensity.off => 0,
      _AnimationIntensity.low => 0.4,
      _AnimationIntensity.normal => 1,
      _AnimationIntensity.high => 1.8,
    };
  }

  Color _artworkDerivedColor(MusicTrack track) {
    final hash = track.id.codeUnits.fold<int>(
      0,
      (sum, value) => (sum * 31 + value) & 0xFFFFFFFF,
    );
    final hue = (hash % 360).toDouble();
    return HSVColor.fromAHSV(1, hue, 0.55, 0.9).toColor();
  }

  List<Color> _panelColors(MusicTrack track) {
    final accent = _artworkDerivedColor(track);
    switch (nowPlayingTheme) {
      case _NowPlayingTheme.neon:
        return [
          accent.withOpacity(0.35),
          _MusicPaint.blend(_MusicPaint.panel, _MusicPaint.overlayOpaque, 0.7),
        ];
      case _NowPlayingTheme.warm:
        return [
          _MusicPaint.blend(_MusicPaint.warning, _MusicPaint.panel, 0.55),
          _MusicPaint.blend(_MusicPaint.panel, _MusicPaint.overlayOpaque, 0.84),
        ];
      case _NowPlayingTheme.midnight:
        return [
          _MusicPaint.blend(_MusicPaint.panel, _MusicPaint.accent, 0.22),
          _MusicPaint.blend(_MusicPaint.panel, _MusicPaint.overlayOpaque, 0.82),
        ];
      case _NowPlayingTheme.auto:
        return [
          accent.withOpacity(0.22),
          _MusicPaint.blend(_MusicPaint.panel, _MusicPaint.overlayOpaque, 0.8),
        ];
    }
  }

  Future<void> _announceAction(String message) async {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
    final direction = Directionality.of(context);
    SemanticsService.announce(message, direction);
  }

  Widget _visualizerWidget(BuildContext context) {
    final turns = _animationTurnsMultiplier(context);
    if (!visualizerEnabled || turns <= 0 || !playing) {
      return const SizedBox.shrink();
    }
    return SizedBox(
      height: 46,
      child: AnimatedBuilder(
        animation: vinylController!,
        builder: (context, _) {
          final t = (vinylController?.value ?? 0) * math.pi * 2;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: List.generate(16, (index) {
              final wave = (math.sin(t * (1.2 + (index * 0.14))) + 1) * 0.5;
              final h = 8 + (wave * 30 * turns.clamp(0.2, 2.0));
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1),
                  child: Container(
                    height: h,
                    decoration: BoxDecoration(
                      color: _MusicPaint.accent.withOpacity(0.75),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              );
            }),
          );
        },
      ),
    );
  }

  double _playbackProgressRatio() {
    if (duration.inMilliseconds <= 0) {
      return 0;
    }
    return (position.inMilliseconds / duration.inMilliseconds).clamp(0, 1);
  }

  Widget _vinylDeck(
    BuildContext context,
    MusicTrack track, {
    required double size,
    bool includeVisualizer = false,
    bool immersive = false,
  }) {
    final progress = _playbackProgressRatio();
    final recordSize = size * 0.86;
    final tonearmProgress = playing
        ? (duration.inMilliseconds > 0 ? progress.clamp(0.0, 1.0) : 0.05)
        : 0.0;
    final tonearmAngle = playing
        ? Tween<double>(begin: -18, end: 16).transform(tonearmProgress)
        : -28.0;
    return GestureDetector(
      onTap: () => unawaited(_openImmersiveListeningMode()),
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            AnimatedBuilder(
              animation: vinylController!,
              builder: (context, _) => Transform.rotate(
                angle: (vinylController?.value ?? 0) * math.pi * 2,
                child: Container(
                  width: recordSize,
                  height: recordSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        _MusicPaint.blend(
                          _MusicPaint.panel,
                          _MusicPaint.onSurface,
                          0.5,
                        ),
                        _MusicPaint.blend(
                          _MusicPaint.panel,
                          _MusicPaint.overlayOpaque,
                          0.75,
                        ),
                      ],
                    ),
                    border: Border.all(
                      color: _MusicPaint.blend(
                        _MusicPaint.panel,
                        _MusicPaint.onSurface,
                        0.42,
                      ),
                      width: 2,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CustomPaint(painter: _NowPlayingVinylGroovesPainter()),
                      Center(
                        child: ClipOval(
                          child: SizedBox(
                            width: recordSize * 0.42,
                            height: recordSize * 0.42,
                            child: _coverArt(track, radius: recordSize),
                          ),
                        ),
                      ),
                      Center(
                        child: Container(
                          width: recordSize * 0.065,
                          height: recordSize * 0.065,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _MusicPaint.blend(
                              _MusicPaint.onSurface,
                              _MusicPaint.accent,
                              0.05,
                            ),
                            border: Border.all(
                              color: _MusicPaint.overlaySoft,
                              width: 1.4,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: recordSize * 0.02,
              right: recordSize * 0.14,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: tonearmAngle),
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                builder: (context, angle, child) => Transform.rotate(
                  angle: angle * math.pi / 180,
                  alignment: Alignment.topRight,
                  child: child,
                ),
                child: SizedBox(
                  width: recordSize * (immersive ? 0.41 : 0.38),
                  height: recordSize * (immersive ? 0.60 : 0.55),
                  child: CustomPaint(painter: _NowPlayingTonearmPainter()),
                ),
              ),
            ),
            if (includeVisualizer)
              Positioned(
                left: 14,
                right: 14,
                bottom: 10,
                child: _visualizerWidget(context),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _searchImmersiveSongs(String text) async {
    final wanted = text.trim();
    if (wanted.length < 2) {
      if (mounted) {
        setState(() {
          immersiveSearchResults = [];
          immersiveSearchLoading = false;
        });
      }
      return;
    }
    // Instant matches from the device first; the server adds the rest.
    final local = _localSearchIndex().search(wanted, limit: 24);
    final nav = client;
    setState(() {
      immersiveSearchResults = local;
      immersiveSearchLoading = nav != null;
    });
    if (nav == null) {
      return;
    }
    try {
      final results = await nav.searchSongs(wanted, limit: 24);
      if (!mounted || immersiveSearch.text.trim() != wanted) {
        return;
      }
      final seen = {for (final track in local) track.id};
      setState(
        () => immersiveSearchResults = [
          ...local,
          for (final track in results)
            if (seen.add(track.id)) track,
        ],
      );
    } catch (_) {
      // The device results stay on screen.
    } finally {
      if (mounted && immersiveSearch.text.trim() == wanted) {
        setState(() => immersiveSearchLoading = false);
      }
    }
  }

  Future<void> _openNowPlayingOptionsMenu() async {
    final track = activeTrack;
    if (track == null || !mounted) {
      return;
    }
    final upNext = _upcomingEntries;
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (context) => Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: const EdgeInsets.only(top: 84, right: 12, left: 12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460, maxHeight: 720),
            child: Material(
              color: _MusicPaint.blend(
                _MusicPaint.panel,
                _MusicPaint.accent,
                0.2,
              ),
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: StatefulBuilder(
                builder: (context, setLocal) => SafeArea(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Now Playing Options',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Text('Display'),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SegmentedButton<_NowPlayingPane>(
                            segments: const [
                              ButtonSegment(
                                value: _NowPlayingPane.vinyl,
                                label: Text('Vinyl'),
                              ),
                              ButtonSegment(
                                value: _NowPlayingPane.lyrics,
                                label: Text('Lyrics'),
                              ),
                              ButtonSegment(
                                value: _NowPlayingPane.visualizer,
                                label: Text('Visualizer'),
                              ),
                              ButtonSegment(
                                value: _NowPlayingPane.vinylVisualizer,
                                label: Text('Vinyl+Vis'),
                              ),
                              ButtonSegment(
                                value: _NowPlayingPane.artworkVisualizer,
                                label: Text('Art+Vis'),
                              ),
                            ],
                            selected: {nowPlayingPane},
                            onSelectionChanged: (value) {
                              setState(() => nowPlayingPane = value.first);
                              setLocal(() {});
                            },
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Text('Mode'),
                        SegmentedButton<_NowPlayingMode>(
                          segments: const [
                            ButtonSegment(
                              value: _NowPlayingMode.standard,
                              label: Text('Standard'),
                            ),
                            ButtonSegment(
                              value: _NowPlayingMode.ipod,
                              label: Text('iPod'),
                            ),
                            ButtonSegment(
                              value: _NowPlayingMode.minimal,
                              label: Text('Minimal'),
                            ),
                            ButtonSegment(
                              value: _NowPlayingMode.drive,
                              label: Text('Drive'),
                            ),
                          ],
                          selected: {nowPlayingMode},
                          onSelectionChanged: (value) {
                            setState(() => nowPlayingMode = value.first);
                            setLocal(() {});
                          },
                        ),
                        const SizedBox(height: 8),
                        DropdownButton<_NowPlayingTheme>(
                          value: nowPlayingTheme,
                          isExpanded: true,
                          onChanged: (value) {
                            if (value == null) {
                              return;
                            }
                            setState(() => nowPlayingTheme = value);
                            setLocal(() {});
                          },
                          items: const [
                            DropdownMenuItem(
                              value: _NowPlayingTheme.auto,
                              child: Text('Theme: artwork-derived'),
                            ),
                            DropdownMenuItem(
                              value: _NowPlayingTheme.midnight,
                              child: Text('Theme: midnight'),
                            ),
                            DropdownMenuItem(
                              value: _NowPlayingTheme.neon,
                              child: Text('Theme: neon'),
                            ),
                            DropdownMenuItem(
                              value: _NowPlayingTheme.warm,
                              child: Text('Theme: warm'),
                            ),
                          ],
                        ),
                        DropdownButton<_AnimationIntensity>(
                          value: animationIntensity,
                          isExpanded: true,
                          onChanged: (value) {
                            if (value == null) {
                              return;
                            }
                            setState(() => animationIntensity = value);
                            setLocal(() {});
                          },
                          items: const [
                            DropdownMenuItem(
                              value: _AnimationIntensity.off,
                              child: Text('Animation: off'),
                            ),
                            DropdownMenuItem(
                              value: _AnimationIntensity.low,
                              child: Text('Animation: low'),
                            ),
                            DropdownMenuItem(
                              value: _AnimationIntensity.normal,
                              child: Text('Animation: normal'),
                            ),
                            DropdownMenuItem(
                              value: _AnimationIntensity.high,
                              child: Text('Animation: high'),
                            ),
                          ],
                        ),
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Reduced motion'),
                          value: reducedMotionOverride,
                          onChanged: (value) {
                            setState(() => reducedMotionOverride = value);
                            setLocal(() {});
                          },
                        ),
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Visualizer'),
                          value: visualizerEnabled,
                          onChanged: (value) {
                            setState(() => visualizerEnabled = value);
                            setLocal(() {});
                          },
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => unawaited(_createStation(track)),
                              icon: const Icon(Icons.radio),
                              label: const Text('Start radio'),
                            ),
                            OutlinedButton.icon(
                              onPressed: upNext.isEmpty
                                  ? null
                                  : () => unawaited(_clearUpcomingQueue()),
                              icon: const Icon(Icons.clear_all),
                              label: const Text('Clear upcoming'),
                            ),
                            OutlinedButton.icon(
                              onPressed: removedQueueUndo.isEmpty
                                  ? null
                                  : () => unawaited(_undoRemoveQueueEntry()),
                              icon: const Icon(Icons.undo),
                              label: const Text('Undo remove'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => unawaited(_shareTrack(track)),
                              icon: const Icon(Icons.share),
                              label: const Text('Share'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () =>
                                  unawaited(_pickPlaylistForTrack(track)),
                              icon: const Icon(Icons.playlist_add),
                              label: const Text('Add to playlist'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => unawaited(_downloadTrack(track)),
                              icon: const Icon(Icons.download),
                              label: const Text('Download'),
                            ),
                            OutlinedButton.icon(
                              onPressed: activeQueue.isEmpty
                                  ? null
                                  : () async {
                                      final name =
                                          'Queue ${DateTime.now().toLocal().toIso8601String().substring(0, 19)}';
                                      final list = MusicPlaylist(
                                        id: const Uuid().v4(),
                                        name: name,
                                        createdAtUtc: DateTime.now().toUtc(),
                                        tracks: activeQueue
                                            .map((e) => e.track)
                                            .toList(),
                                      );
                                      await music.upsertPlaylist(
                                        widget.profileId,
                                        list,
                                      );
                                      playlists = await music.playlists(
                                        widget.profileId,
                                      );
                                      if (mounted) {
                                        setState(
                                          () => status =
                                              'Saved queue as playlist.',
                                        );
                                      }
                                    },
                              icon: const Icon(Icons.playlist_add),
                              label: const Text('Save queue'),
                            ),
                            OutlinedButton.icon(
                              onPressed: activeQueue.isEmpty
                                  ? null
                                  : () =>
                                        unawaited(_saveCurrentAsNamedSession()),
                              icon: const Icon(Icons.bookmark_add_outlined),
                              label: const Text('Save session'),
                            ),
                            OutlinedButton.icon(
                              onPressed: savedQueueSessions.isEmpty
                                  ? null
                                  : () => unawaited(_loadSavedSessionChooser()),
                              icon: const Icon(Icons.history),
                              label: const Text('Load session'),
                            ),
                            OutlinedButton.icon(
                              onPressed: activeQueue.isEmpty
                                  ? null
                                  : () => unawaited(
                                      _createSharedQueueFromCurrent(),
                                    ),
                              icon: const Icon(Icons.group_add_outlined),
                              label: const Text('Share queue'),
                            ),
                            OutlinedButton.icon(
                              onPressed: sharedQueues.isEmpty
                                  ? null
                                  : () => unawaited(_joinSharedQueueChooser()),
                              icon: const Icon(Icons.groups_outlined),
                              label: const Text('Join shared'),
                            ),
                            OutlinedButton.icon(
                              onPressed: activeQueue.isEmpty
                                  ? null
                                  : () => unawaited(
                                      _handoffSessionToAnotherDevice(),
                                    ),
                              icon: const Icon(Icons.send_to_mobile_outlined),
                              label: const Text('Continue on device'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () =>
                                  unawaited(_continueSessionFromCode()),
                              icon: const Icon(Icons.mobile_friendly_outlined),
                              label: const Text('Resume by code'),
                            ),
                            OutlinedButton.icon(
                              onPressed: activeTrack == null
                                  ? null
                                  : () => unawaited(
                                      _feedRecommendationsIfNeeded(),
                                    ),
                              icon: const Icon(Icons.auto_awesome_outlined),
                              label: const Text('Auto recommendations'),
                            ),
                            OutlinedButton.icon(
                              onPressed: activeTrack == null
                                  ? null
                                  : () => unawaited(
                                      showPlayInRoomsSheet(
                                        context,
                                        tracks: [
                                          for (final e in activeQueue) e.track,
                                        ],
                                        index: activeQueueIndex,
                                        position: position,
                                      ),
                                    ),
                              icon: const Icon(Icons.speaker_group_rounded),
                              label: const Text('Play in rooms'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => unawaited(
                                _discoverSpeakersAndRegisterDestinations(),
                              ),
                              icon: const Icon(Icons.speaker_group_outlined),
                              label: const Text('Discover speakers'),
                            ),
                            OutlinedButton.icon(
                              onPressed: playbackDestinations.isEmpty
                                  ? null
                                  : () async {
                                      final selectedDestinationId =
                                          playbackDestinations
                                              .firstWhere(
                                                (item) => item.selected,
                                                orElse: () =>
                                                    playbackDestinations.first,
                                              )
                                              .id;
                                      final selectedId = await showDialog<String>(
                                        context: context,
                                        builder: (context) => AlertDialog(
                                          title: const Text(
                                            'Playback destination',
                                          ),
                                          content: SizedBox(
                                            width: 420,
                                            child: ListView(
                                              shrinkWrap: true,
                                              children: [
                                                for (final destination
                                                    in playbackDestinations)
                                                  RadioListTile<String>(
                                                    value: destination.id,
                                                    groupValue:
                                                        selectedDestinationId,
                                                    title: Text(
                                                      destination.name,
                                                    ),
                                                    subtitle: Text(
                                                      '${destination.type} • ${destination.host}:${destination.port}',
                                                    ),
                                                    onChanged: (value) =>
                                                        Navigator.pop(
                                                          context,
                                                          value,
                                                        ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(context),
                                              child: const Text('Cancel'),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (selectedId == null ||
                                          selectedId.trim().isEmpty) {
                                        return;
                                      }
                                      await _selectPlaybackDestination(
                                        selectedId,
                                      );
                                      if (mounted) {
                                        setLocal(() {});
                                      }
                                    },
                              icon: const Icon(Icons.output_outlined),
                              label: const Text('Select output'),
                            ),
                            OutlinedButton.icon(
                              onPressed: () =>
                                  unawaited(_toggleRemoteControlMode()),
                              icon: Icon(
                                remoteControlMode
                                    ? Icons.settings_remote
                                    : Icons.settings_remote_outlined,
                              ),
                              label: Text(
                                remoteControlMode
                                    ? 'Disable remote mode'
                                    : 'Enable remote mode',
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: () =>
                                  unawaited(showStartWatchParty(context)),
                              icon: const Icon(Icons.group_add_outlined),
                              label: const Text('Start listening party'),
                            ),
                            OutlinedButton.icon(
                              onPressed: groupSessions.isEmpty
                                  ? null
                                  : () => unawaited(_resumeGroupSession()),
                              icon: const Icon(Icons.group_work_outlined),
                              label: const Text('Resume group session'),
                            ),
                          ],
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

  Future<void> _openImmersiveListeningMode() async {
    final track = activeTrack;
    if (track == null || !mounted) {
      return;
    }
    immersiveSearch.clear();
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (context) => Dialog.fullscreen(
        child: StatefulBuilder(
          builder: (context, setLocal) => Scaffold(
            appBar: AppBar(
              title: const Text('Immersive Listening'),
              actions: [
                const WatchPartyIconButton(),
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
                IconButton(
                  tooltip: 'Options',
                  onPressed: () => unawaited(_openNowPlayingOptionsMenu()),
                  icon: const Icon(Icons.tune),
                ),
              ],
            ),
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: Column(
                      children: [
                        _vinylDeck(
                          context,
                          activeTrack ?? track,
                          size: 440,
                          includeVisualizer: true,
                          immersive: true,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              onPressed: () =>
                                  unawaited(_playPreviousTrackInQueue()),
                              icon: const Icon(Icons.skip_previous, size: 34),
                            ),
                            IconButton(
                              onPressed: () => unawaited(_togglePlayPause()),
                              icon: Icon(
                                playing
                                    ? Icons.pause_circle_filled
                                    : Icons.play_circle_fill,
                                size: 58,
                              ),
                            ),
                            IconButton(
                              onPressed: () =>
                                  unawaited(_playNextTrackInQueue()),
                              icon: const Icon(Icons.skip_next, size: 34),
                            ),
                          ],
                        ),
                        Slider(
                          value: duration.inMilliseconds <= 0
                              ? 0
                              : position.inMilliseconds
                                    .clamp(0, duration.inMilliseconds)
                                    .toDouble(),
                          min: 0,
                          max: duration.inMilliseconds <= 0
                              ? 1
                              : duration.inMilliseconds.toDouble(),
                          onChanged:
                              duration.inMilliseconds <= 0 || player == null
                              ? null
                              : (value) => unawaited(
                                  player!.seek(
                                    Duration(milliseconds: value.toInt()),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Queue',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Expanded(
                          child: ListView(
                            children: [
                              for (final item
                                  in activeQueue
                                      .skip(
                                        (activeQueueIndex + 1).clamp(
                                          0,
                                          activeQueue.length,
                                        ),
                                      )
                                      .take(20))
                                ListTile(
                                  dense: true,
                                  title: Text(
                                    item.track.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    item.track.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: IconButton(
                                    tooltip: 'Play next',
                                    onPressed: () => unawaited(
                                      _playTrack(
                                        item.track,
                                        queue: activeQueue,
                                        queueIndex: activeQueue.indexOf(item),
                                      ),
                                    ),
                                    icon: const Icon(Icons.play_arrow),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: immersiveSearch,
                          decoration: const InputDecoration(
                            hintText: 'Search songs to add to queue',
                            prefixIcon: Icon(Icons.search),
                          ),
                          onChanged: (value) {
                            unawaited(_searchImmersiveSongs(value));
                            setLocal(() {});
                          },
                        ),
                        if (immersiveSearchLoading)
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: LinearProgressIndicator(minHeight: 2),
                          ),
                        if (immersiveSearchResults.isNotEmpty)
                          SizedBox(
                            height: 180,
                            child: ListView.builder(
                              itemCount: immersiveSearchResults.length,
                              itemBuilder: (context, index) {
                                final song = immersiveSearchResults[index];
                                return ListTile(
                                  dense: true,
                                  title: Text(
                                    song.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    song.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: IconButton(
                                    tooltip: 'Add to queue',
                                    onPressed: () => unawaited(
                                      _addTracksLast([
                                        song,
                                      ], sourceLabel: 'Immersive add'),
                                    ),
                                    icon: const Icon(Icons.add),
                                  ),
                                );
                              },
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
    );
  }

  Widget _lyricsWidget() {
    if (loadingLyrics) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: LinearProgressIndicator(minHeight: 2),
      );
    }
    if (timedLyrics.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Synced lyrics',
            style: TextStyle(color: _MusicPaint.onSurface70),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 220,
            child: ListView.builder(
              itemCount: timedLyrics.length,
              itemBuilder: (context, index) {
                final line = timedLyrics[index];
                final text = line['text']?.toString() ?? '';
                final timeMs =
                    int.tryParse(line['timeMs']?.toString() ?? '') ?? 0;
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Text(
                    _clock(Duration(milliseconds: timeMs)),
                    style: TextStyle(
                      fontSize: 11,
                      color: _MusicPaint.onSurface54,
                    ),
                  ),
                  title: Text(text),
                  onTap: () => unawaited(_seekToLyric(timeMs)),
                );
              },
            ),
          ),
        ],
      );
    }
    if (plainLyrics.trim().isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Lyrics', style: TextStyle(color: _MusicPaint.onSurface70)),
          const SizedBox(height: 6),
          Text(plainLyrics, style: TextStyle(color: _MusicPaint.onSurface70)),
        ],
      );
    }
    return Text(
      'Lyrics unavailable for this track.',
      style: TextStyle(color: _MusicPaint.onSurface60),
    );
  }

  String? _coverArtUrl(MusicTrack track) {
    final nav = client;
    final art = track.coverArtId;
    if (nav == null || art == null || art.trim().isEmpty) {
      return null;
    }
    return nav.coverArtUri(art).toString();
  }

  Widget _coverArt(MusicTrack track, {double radius = 12}) {
    final url = _coverArtUrl(track);
    if (url == null) {
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              _MusicPaint.blend(_MusicPaint.accent, _MusicPaint.panel, 0.5),
              _MusicPaint.blend(
                _MusicPaint.panel,
                _MusicPaint.overlayOpaque,
                0.65,
              ),
            ],
          ),
        ),
        child: Center(
          child: Icon(Icons.music_note_rounded, color: _MusicPaint.onSurface70),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: NetImage(
        url,
        // Keyed by the art itself and never "gapless": the previous song's
        // cover must not stay up while the new one loads.
        key: ValueKey(url),
        fit: BoxFit.cover,
        gaplessPlayback: false,
        filterQuality: FilterQuality.medium,
        frameBuilder: (context, child, frame, synchronous) => synchronous
            ? child
            : AnimatedOpacity(
                opacity: frame == null ? 0 : 1,
                duration: const Duration(milliseconds: 180),
                child: child,
              ),
      ),
    );
  }

  Widget _setupView() {
    if (setupServer.text.trim().isEmpty) {
      setupServer.text = config?.baseUrl ?? 'https://';
    }
    if (setupUser.text.trim().isEmpty) {
      setupUser.text = config?.username ?? '';
    }
    if (setupPass.text.trim().isEmpty) {
      setupPass.text = config?.password ?? '';
    }
    bool busy = false;
    String localError = '';
    return StatefulBuilder(
      builder: (context, setLocal) => Center(
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Card(
              color: _MusicPaint.blend(
                _MusicPaint.panel,
                _MusicPaint.overlayOpaque,
                0.58,
              ),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Connect Navidrome',
                      style: TextStyle(
                        fontSize: 34,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Sign in once and MILLITOP will sync songs, playlists, favorites, stations, and playback parity across household devices.',
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: setupServer,
                      autocorrect: false,
                      enabled: !busy,
                      decoration: const InputDecoration(
                        labelText: 'Navidrome server origin',
                        hintText: 'https://music.yourdomain.com',
                      ),
                    ),
                    const SizedBox(height: 10),
                    AutofillGroup(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            controller: setupUser,
                            enabled: !busy,
                            autocorrect: false,
                            autofillHints: const [AutofillHints.username],
                            textInputAction: TextInputAction.next,
                            decoration: const InputDecoration(
                              labelText: 'Username',
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            controller: setupPass,
                            enabled: !busy,
                            obscureText: true,
                            autofillHints: const [AutofillHints.password],
                            decoration: const InputDecoration(
                              labelText: 'Password',
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (localError.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        localError,
                        style: TextStyle(color: _MusicPaint.warning),
                      ),
                    ],
                    const SizedBox(height: 14),
                    FilledButton.icon(
                      onPressed: busy
                          ? null
                          : () async {
                              setLocal(() {
                                busy = true;
                                localError = '';
                              });
                              try {
                                await _saveSetup(
                                  setupServer.text,
                                  setupUser.text,
                                  setupPass.text,
                                );
                                TextInput.finishAutofillContext();
                              } catch (e) {
                                setLocal(() {
                                  localError = e.toString().replaceFirst(
                                    'FormatException: ',
                                    '',
                                  );
                                });
                              } finally {
                                setLocal(() => busy = false);
                              }
                            },
                      icon: const Icon(Icons.link),
                      label: Text(busy ? 'Connecting...' : 'Connect music'),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: busy
                              ? null
                              : () => unawaited(_exitToAppHome()),
                          icon: const Icon(Icons.arrow_back),
                          label: const Text('Back to home'),
                        ),
                        OutlinedButton.icon(
                          onPressed: busy
                              ? null
                              : () => unawaited(_disconnectMusicProfile()),
                          icon: const Icon(Icons.link_off),
                          label: const Text('Disconnect saved login'),
                        ),
                        TextButton(
                          onPressed: busy
                              ? null
                              : () => unawaited(
                                  _disconnectMusicProfile(hideMusicApp: true),
                                ),
                          child: const Text('Disconnect and hide Music app'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Hidden Music can be restored later from App settings.',
                      style: TextStyle(color: Colors.white70),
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

  int _sortedSongsKey = 0;
  List<MusicTrack> _sortedSongsCache = const [];

  /// The Songs list, filtered and sorted. Sorting thousands of songs on
  /// every repaint froze the screen, so the result is kept until the
  /// library, the filter, the sort or the favourites change.
  List<MusicTrack> _sortedSongs(List<MusicTrack> tracks) {
    final key = Object.hash(
      identityHashCode(tracks),
      tracks.length,
      songsFilter,
      songsSort,
      songsFilter == _SongsFilter.favorites ? favorites.length : 0,
      songsFilter == _SongsFilter.favorites ? identityHashCode(favorites) : 0,
      songsFilter == _SongsFilter.mostPlayed || songsSort == _SongsSort.plays
          ? identityHashCode(playCounts)
          : 0,
    );
    if (key == _sortedSongsKey && _sortedSongsCache.isNotEmpty) {
      return _sortedSongsCache;
    }
    final filtered = switch (songsFilter) {
      _SongsFilter.favorites =>
        tracks.where((item) => _isFavorite(item.id)).toList(),
      _SongsFilter.mostPlayed =>
        tracks.where((item) => (playCounts[item.id] ?? 0) > 0).toList(),
      _SongsFilter.all => [...tracks],
    };
    String Function(MusicTrack)? text;
    switch (songsSort) {
      case _SongsSort.artist:
        text = (track) => track.artist;
      case _SongsSort.album:
        text = (track) => track.album;
      case _SongsSort.title:
        text = (track) => track.title;
      case _SongsSort.plays:
        filtered.sort(
          (a, b) => (playCounts[b.id] ?? 0).compareTo(playCounts[a.id] ?? 0),
        );
    }
    if (text != null) {
      final keyed = [
        for (final track in filtered) (text(track).toLowerCase(), track),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      filtered
        ..clear()
        ..addAll(keyed.map((item) => item.$2));
    }
    _sortedSongsKey = key;
    _sortedSongsCache = filtered;
    return filtered;
  }

  /// Search results, in best-match order, with one-tap queue buttons.
  Widget _searchResultsView() {
    final results = searchResults;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
          child: Row(
            children: [
              Text(
                results.isEmpty
                    ? (searchingServer ? 'Searching…' : 'No songs found')
                    : '${results.length} ${results.length == 1 ? 'song' : 'songs'}',
                style: TextStyle(color: _MusicPaint.onSurface70),
              ),
              if (searchingServer) ...[
                const SizedBox(width: 10),
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                if (results.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Checking the server for more…',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: _MusicPaint.onSurface70),
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),
        Expanded(
          child: results.isEmpty && !searchingServer
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Nothing in your music matches “${query.text.trim()}”. '
                      'Check the spelling or try fewer words.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView.builder(
                  key: const PageStorageKey('search-list'),
                  itemCount: results.length,
                  itemBuilder: (context, index) => _trackTile(
                    results[index],
                    quickQueue: true,
                    onTap: () => unawaited(_playSearchResult(results, index)),
                  ),
                ),
        ),
      ],
    );
  }

  /// Plays a search result without throwing away a queue that has been
  /// built up: the song goes in right after the current one and starts.
  Future<void> _playSearchResult(List<MusicTrack> results, int index) async {
    final track = results[index];
    if (activeQueue.isEmpty || !_canManageSharedQueue()) {
      await _playFromList(results, index);
      return;
    }
    final at = (activeQueueIndex + 1).clamp(0, activeQueue.length);
    final next = [...activeQueue]
      ..insert(
        at,
        _QueueEntry(
          entryId: const Uuid().v4(),
          track: track,
          type: _QueueEntryType.manual,
          sourceLabel: 'Search',
        ),
      );
    if (shuffleEnabled && stableShuffleOrder.length == activeQueue.length) {
      // Keep the shuffled order of everything else; this song plays now.
      stableShuffleOrder = shuffleOrderAfterInsert(
        stableShuffleOrder,
        at: at,
        count: 1,
        currentIndex: activeQueueIndex,
        playNext: true,
      );
    }
    await _playTrack(track, queue: next, queueIndex: at);
  }

  Future<void> _queueFromSearch(MusicTrack track, {required bool next}) async {
    if (next) {
      await _playNext(track);
    } else {
      await _addTracksLast([track], sourceLabel: 'Add to queue');
    }
    if (!mounted) {
      return;
    }
    AppLog.event(
      'music.search.queued',
      props: {
        'profileId': widget.profileId,
        'trackId': track.id,
        'next': next,
        'queueLength': activeQueue.length,
      },
    );
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(milliseconds: 1400),
          content: Text(
            next
                ? 'Playing next: ${track.title}'
                : 'Added to queue: ${track.title}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
  }

  Widget _trackTile(
    MusicTrack track, {
    VoidCallback? onTap,
    bool quickQueue = false,
  }) {
    final selected = selectedTrackIds.contains(track.id);
    final tile = ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      leading: SizedBox(
        width: 48,
        height: 48,
        child: _coverArt(track, radius: 8),
      ),
      title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${track.artist} • ${_metadata(track)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (multiSelectMode)
            Checkbox(
              value: selected,
              onChanged: (_) => unawaited(_toggleTrackSelection(track)),
            ),
          if (_hasDownload(track.id))
            Padding(
              padding: EdgeInsets.only(right: 6),
              child: Icon(
                Icons.download_done_rounded,
                size: 18,
                color: _MusicPaint.accent,
              ),
            ),
          if (quickQueue && !multiSelectMode) ...[
            IconButton(
              tooltip: 'Play next',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.queue_play_next),
              onPressed: () => unawaited(_queueFromSearch(track, next: true)),
            ),
            IconButton(
              tooltip: 'Add to queue',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.playlist_add),
              onPressed: () => unawaited(_queueFromSearch(track, next: false)),
            ),
          ] else
            Text(_durationLabel(track.durationSeconds)),
          PopupMenuButton<_TrackAction>(
            tooltip: 'More',
            onSelected: (action) => unawaited(_onTrackAction(track, action)),
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: _TrackAction.playNow,
                child: Text('Play now'),
              ),
              const PopupMenuItem(
                value: _TrackAction.playNext,
                child: Text('Play next'),
              ),
              const PopupMenuItem(
                value: _TrackAction.playLast,
                child: Text('Play last'),
              ),
              const PopupMenuItem(
                value: _TrackAction.addToQueue,
                child: Text('Add to queue'),
              ),
              const PopupMenuItem(
                value: _TrackAction.share,
                child: Text('Share'),
              ),
              const PopupMenuItem(
                value: _TrackAction.comment,
                child: Text('Comment'),
              ),
              const PopupMenuItem(
                value: _TrackAction.report,
                child: Text('Report'),
              ),
              PopupMenuItem(
                value: _TrackAction.toggleFavorite,
                child: Text(
                  _isFavorite(track.id) ? 'Remove favorite' : 'Add favorite',
                ),
              ),
              const PopupMenuItem(
                value: _TrackAction.startRadio,
                child: Text('Start song radio'),
              ),
              const PopupMenuItem(
                value: _TrackAction.addToPlaylist,
                child: Text('Add to playlist...'),
              ),
              PopupMenuItem(
                value: _TrackAction.download,
                child: Text(
                  _hasDownload(track.id)
                      ? 'Re-download for repair'
                      : 'Download offline',
                ),
              ),
            ],
            icon: const Icon(Icons.more_vert),
          ),
        ],
      ),
      onTap: multiSelectMode
          ? () => unawaited(_toggleTrackSelection(track))
          : onTap ?? () => unawaited(_playTrack(track)),
      onLongPress: () {
        setState(() {
          multiSelectMode = true;
          selectedTrackIds.add(track.id);
        });
        unawaited(HapticFeedback.mediumImpact());
      },
    );
    if (multiSelectMode) {
      return tile;
    }
    return Dismissible(
      key: ValueKey('track-${track.id}-${track.title}'),
      direction: DismissDirection.horizontal,
      background: Container(
        color: _MusicPaint.blend(_MusicPaint.warning, _MusicPaint.accent, 0.55),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Icon(Icons.favorite, color: _MusicPaint.onSurface),
      ),
      secondaryBackground: Container(
        color: _MusicPaint.blend(_MusicPaint.accent, _MusicPaint.panel, 0.35),
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Icon(Icons.queue_music, color: _MusicPaint.onSurface),
      ),
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          final wasFavorite = _isFavorite(track.id);
          await _toggleFavorite(track);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  wasFavorite ? 'Removed favorite' : 'Added favorite',
                ),
                action: SnackBarAction(
                  label: 'Undo',
                  onPressed: () => unawaited(_toggleFavorite(track)),
                ),
              ),
            );
          }
        } else {
          await _playNext(track);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: const Text('Added to play next'),
                action: SnackBarAction(
                  label: 'Undo',
                  onPressed: () =>
                      unawaited(_removeFirstQueuedTrackById(track.id)),
                ),
              ),
            );
          }
        }
        await HapticFeedback.lightImpact();
        return false;
      },
      child: tile,
    );
  }

  Widget _nowPlayingPanel() {
    final track = activeTrack;
    final upNext = _upcomingEntries;
    final played = playedQueueHistory.reversed.take(8).toList();
    final panelGradient = track == null
        ? <Color>[
            _MusicPaint.blend(
              _MusicPaint.panel,
              _MusicPaint.overlayOpaque,
              0.8,
            ),
            _MusicPaint.blend(
              _MusicPaint.panel,
              _MusicPaint.overlayOpaque,
              0.8,
            ),
          ]
        : _panelColors(track);
    final titleSize = switch (nowPlayingMode) {
      _NowPlayingMode.drive => 38.0,
      _NowPlayingMode.minimal => 26.0,
      _NowPlayingMode.ipod => 24.0,
      _NowPlayingMode.standard => 30.0,
    };
    final artistSize = switch (nowPlayingMode) {
      _NowPlayingMode.drive => 22.0,
      _NowPlayingMode.minimal => 14.0,
      _NowPlayingMode.ipod => 16.0,
      _NowPlayingMode.standard => 18.0,
    };
    final artHeight = switch (nowPlayingMode) {
      _NowPlayingMode.drive => 300.0,
      _NowPlayingMode.minimal => 210.0,
      _NowPlayingMode.ipod => 240.0,
      _NowPlayingMode.standard => 260.0,
    };
    final minimalMode = nowPlayingMode == _NowPlayingMode.minimal;
    final driveMode = nowPlayingMode == _NowPlayingMode.drive;
    return Container(
      width: 360,
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: panelGradient,
        ),
        border: Border(
          left: BorderSide(
            color: _MusicPaint.blend(
              _MusicPaint.panel,
              _MusicPaint.onSurface,
              0.25,
            ),
          ),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: track == null
            ? Center(
                child: Text(
                  'Start playback to open your now playing panel.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _MusicPaint.onSurface60),
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'NOW PLAYING',
                    style: TextStyle(color: _MusicPaint.onSurface60),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: double.infinity,
                            height: artHeight,
                            child: switch (nowPlayingPane) {
                              _NowPlayingPane.vinyl => _vinylDeck(
                                context,
                                track,
                                size: artHeight * 0.95,
                              ),
                              _NowPlayingPane.visualizer => Column(
                                children: [
                                  const Spacer(),
                                  _visualizerWidget(context),
                                  const Spacer(),
                                ],
                              ),
                              _NowPlayingPane.vinylVisualizer => _vinylDeck(
                                context,
                                track,
                                size: artHeight * 0.95,
                                includeVisualizer: true,
                              ),
                              _NowPlayingPane.artworkVisualizer => Stack(
                                fit: StackFit.expand,
                                children: [
                                  _coverArt(track),
                                  Align(
                                    alignment: Alignment.bottomCenter,
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: _visualizerWidget(context),
                                    ),
                                  ),
                                ],
                              ),
                              _NowPlayingPane.lyrics => Container(
                                color: _MusicPaint.overlayOpaque,
                                padding: const EdgeInsets.all(12),
                                child: SingleChildScrollView(
                                  child: _lyricsWidget(),
                                ),
                              ),
                              _NowPlayingPane.artwork => GestureDetector(
                                onTap: () =>
                                    unawaited(_openImmersiveListeningMode()),
                                child: _coverArt(track),
                              ),
                            },
                          ),
                          const SizedBox(height: 10),
                          Text(
                            track.title,
                            style: TextStyle(
                              fontSize: titleSize,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            track.artist,
                            style: TextStyle(
                              color: _MusicPaint.onSurface70,
                              fontSize: artistSize,
                            ),
                          ),
                          if (!minimalMode)
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                TextButton(
                                  onPressed: () =>
                                      unawaited(_openAlbumContext(track)),
                                  child: Text('Album: ${track.album}'),
                                ),
                                TextButton(
                                  onPressed: () =>
                                      unawaited(_openArtistContext(track)),
                                  child: Text('Artist: ${track.artist}'),
                                ),
                              ],
                            ),
                          if (!minimalMode) ...[
                            Text(
                              _sourceLabelForTrack(track),
                              style: TextStyle(
                                color: _MusicPaint.onSurface54,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              _outputDeviceLabel(),
                              style: TextStyle(
                                color: _MusicPaint.onSurface54,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              'Download: ${_hasDownload(track.id) ? 'Available offline' : 'Not downloaded'}',
                              style: TextStyle(
                                color: _MusicPaint.onSurface54,
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              'Audio: ${_audioFormatLabel(track)}',
                              style: TextStyle(
                                color: _MusicPaint.onSurface54,
                                fontSize: 12,
                              ),
                            ),
                          ],
                          const SizedBox(height: 8),
                          Slider(
                            value: duration.inMilliseconds <= 0
                                ? 0
                                : position.inMilliseconds
                                      .clamp(0, duration.inMilliseconds)
                                      .toDouble(),
                            min: 0,
                            max: duration.inMilliseconds <= 0
                                ? 1
                                : duration.inMilliseconds.toDouble(),
                            onChanged:
                                duration.inMilliseconds <= 0 || player == null
                                ? null
                                : (value) => unawaited(
                                    player!.seek(
                                      Duration(milliseconds: value.toInt()),
                                    ),
                                  ),
                            onChangeEnd: (_) =>
                                unawaited(_savePlaybackSession()),
                          ),
                          Row(
                            children: [
                              Text(
                                _clock(position),
                                style: const TextStyle(fontSize: 11),
                              ),
                              const Spacer(),
                              Text(
                                _clock(duration),
                                style: const TextStyle(fontSize: 11),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                IconButton(
                                  onPressed: () =>
                                      unawaited(_playPreviousTrackInQueue()),
                                  icon: Icon(
                                    Icons.skip_previous,
                                    size: driveMode ? 36 : 24,
                                  ),
                                ),
                                IconButton(
                                  onPressed: () =>
                                      unawaited(_togglePlayPause()),
                                  icon: Icon(
                                    playing
                                        ? Icons.pause_circle_filled
                                        : Icons.play_circle_fill,
                                    size: driveMode ? 54 : 36,
                                  ),
                                ),
                                IconButton(
                                  onPressed: () =>
                                      unawaited(_playNextTrackInQueue()),
                                  icon: Icon(
                                    Icons.skip_next,
                                    size: driveMode ? 36 : 24,
                                  ),
                                ),
                                IconButton(
                                  onPressed: () =>
                                      unawaited(_seekRelative(-10)),
                                  icon: const Icon(Icons.replay_10),
                                ),
                                IconButton(
                                  onPressed: () => unawaited(_seekRelative(10)),
                                  icon: const Icon(Icons.forward_10),
                                ),
                                IconButton(
                                  tooltip: 'Stop playback',
                                  onPressed: () =>
                                      unawaited(_clearQueueAndStop()),
                                  icon: const Icon(Icons.stop_circle_outlined),
                                ),
                                CastButton(requestBuilder: _castRequest),
                                PlayOnButton(requestBuilder: _playOnRequest),
                                IconButton(
                                  tooltip: 'Favorite',
                                  onPressed: () =>
                                      unawaited(_toggleFavorite(track)),
                                  icon: Icon(
                                    _isFavorite(track.id)
                                        ? Icons.favorite
                                        : Icons.favorite_border,
                                  ),
                                ),
                                PopupMenuButton<String>(
                                  tooltip: 'Now playing actions',
                                  onSelected: (value) async {
                                    switch (value) {
                                      case 'options':
                                        await _openNowPlayingOptionsMenu();
                                        break;
                                      case 'share':
                                        await _shareTrack(track);
                                        break;
                                      case 'playlist':
                                        await _pickPlaylistForTrack(track);
                                        break;
                                      case 'radio':
                                        await _createStation(track);
                                        break;
                                      case 'download':
                                        await _downloadTrack(track);
                                        break;
                                      case 'comment':
                                        await _commentOnTarget(
                                          targetType: 'track',
                                          targetId: track.id,
                                          label: track.title,
                                        );
                                        break;
                                      case 'report':
                                        await _reportTarget(
                                          targetType: 'track',
                                          targetId: track.id,
                                          label: track.title,
                                        );
                                        break;
                                      case 'invite':
                                        await _inviteUserToSharedQueue();
                                        break;
                                      case 'social':
                                        await _openSocialCenter();
                                        break;
                                      case 'sleep30':
                                        await _startSleepTimer(30);
                                        break;
                                      case 'sleep60':
                                        await _startSleepTimer(60);
                                        break;
                                      case 'sleepOff':
                                        await _cancelSleepTimer();
                                        break;
                                    }
                                  },
                                  itemBuilder: (context) => const [
                                    PopupMenuItem(
                                      value: 'options',
                                      child: Text('Now Playing options'),
                                    ),
                                    PopupMenuDivider(),
                                    PopupMenuItem(
                                      value: 'share',
                                      child: Text('Share track'),
                                    ),
                                    PopupMenuItem(
                                      value: 'playlist',
                                      child: Text('Add to playlist'),
                                    ),
                                    PopupMenuItem(
                                      value: 'radio',
                                      child: Text('Start radio'),
                                    ),
                                    PopupMenuItem(
                                      value: 'download',
                                      child: Text('Download / repair'),
                                    ),
                                    PopupMenuItem(
                                      value: 'comment',
                                      child: Text('Comment'),
                                    ),
                                    PopupMenuItem(
                                      value: 'report',
                                      child: Text('Report'),
                                    ),
                                    PopupMenuItem(
                                      value: 'invite',
                                      child: Text('Invite to shared queue'),
                                    ),
                                    PopupMenuItem(
                                      value: 'social',
                                      child: Text('Open social center'),
                                    ),
                                    PopupMenuDivider(),
                                    PopupMenuItem(
                                      value: 'sleep30',
                                      child: Text('Sleep timer 30 min'),
                                    ),
                                    PopupMenuItem(
                                      value: 'sleep60',
                                      child: Text('Sleep timer 60 min'),
                                    ),
                                    PopupMenuItem(
                                      value: 'sleepOff',
                                      child: Text('Cancel sleep timer'),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (nowPlayingMode == _NowPlayingMode.ipod)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Container(
                                height: 84,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(18),
                                  color: _MusicPaint.overlayLight,
                                  border: Border.all(
                                    color: _MusicPaint.onSurface.withAlpha(51),
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceEvenly,
                                  children: [
                                    IconButton(
                                      onPressed: () => unawaited(
                                        _playPreviousTrackInQueue(),
                                      ),
                                      icon: const Icon(Icons.skip_previous),
                                    ),
                                    IconButton(
                                      onPressed: () =>
                                          unawaited(_togglePlayPause()),
                                      icon: Icon(
                                        playing
                                            ? Icons.pause_circle_filled
                                            : Icons.play_circle_fill,
                                        size: 34,
                                      ),
                                    ),
                                    IconButton(
                                      onPressed: () =>
                                          unawaited(_playNextTrackInQueue()),
                                      icon: const Icon(Icons.skip_next),
                                    ),
                                    IconButton(
                                      tooltip: 'Immersive',
                                      onPressed: () => unawaited(
                                        _openImmersiveListeningMode(),
                                      ),
                                      icon: const Icon(Icons.graphic_eq),
                                    ),
                                    CastButton(requestBuilder: _castRequest),
                                    PlayOnButton(requestBuilder: _playOnRequest),
                                  ],
                                ),
                              ),
                            ),
                          ListenableBuilder(
                            listenable: SleepMode.instance,
                            builder: (context, _) {
                              final deadline = SleepMode.instance.deadline;
                              if (deadline == null) {
                                return const SizedBox.shrink();
                              }
                              return Text(
                                'Sleep timer: ${_clock(SleepMode.instance.remaining)} remaining',
                                style: TextStyle(
                                  color: _MusicPaint.onSurface60,
                                  fontSize: 11,
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'UP NEXT',
                            style: TextStyle(color: _MusicPaint.onSurface60),
                          ),
                          if (queueContextLabel.trim().isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Source context: $queueContextLabel (snapshot retained)',
                                style: TextStyle(
                                  color: _MusicPaint.onSurface54,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          if (shuffleEnabled && stableShuffleOrder.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'Shuffle order: ${stableShuffleOrder.take(12).map((item) => item + 1).join(' · ')}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _MusicPaint.accent,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          const SizedBox(height: 8),
                          if (upNext.isEmpty)
                            Text(
                              'Queue is empty.',
                              style: TextStyle(color: _MusicPaint.onSurface60),
                            )
                          else
                            SizedBox(
                              height: 400,
                              child: ReorderableListView.builder(
                                buildDefaultDragHandles: false,
                                padding: const EdgeInsets.only(right: 28),
                                itemCount: upNext.length,
                                onReorderItem: (oldIndex, newIndex) =>
                                    unawaited(_reorderUpcoming(oldIndex, newIndex)),
                                itemBuilder: (context, index) {
                                  final item = upNext[index];
                                  final globalIndex = activeQueue.indexWhere(
                                    (entry) => entry.entryId == item.entryId,
                                  );
                                  final shared = sharedQueues.firstWhere(
                                    (entry) =>
                                        entry['id']?.toString() ==
                                        activeSharedQueueId,
                                    orElse: () => const <String, dynamic>{},
                                  );
                                  final votesRaw = shared['votes'];
                                  final voteScore = votesRaw is Map
                                      ? (int.tryParse(
                                              votesRaw[item.entryId]
                                                      ?.toString() ??
                                                  '0',
                                            ) ??
                                            0)
                                      : 0;
                                  return ListTile(
                                    key: ValueKey(item.entryId),
                                    contentPadding: const EdgeInsets.only(
                                      right: 8,
                                    ),
                                    leading: SizedBox(
                                      width: 42,
                                      height: 42,
                                      child: _coverArt(item.track, radius: 8),
                                    ),
                                    title: Text(
                                      item.track.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(
                                      '${item.track.artist} • ${item.type.name}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (activeSharedQueueId
                                            .trim()
                                            .isNotEmpty) ...[
                                          IconButton(
                                            tooltip: 'Vote up',
                                            onPressed: () => unawaited(
                                              _voteQueueEntry(item, 1),
                                            ),
                                            icon: const Icon(
                                              Icons.thumb_up_alt_outlined,
                                              size: 18,
                                            ),
                                          ),
                                          Text(
                                            '$voteScore',
                                            style: const TextStyle(
                                              fontSize: 11,
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Vote down',
                                            onPressed: () => unawaited(
                                              _voteQueueEntry(item, -1),
                                            ),
                                            icon: const Icon(
                                              Icons.thumb_down_alt_outlined,
                                              size: 18,
                                            ),
                                          ),
                                        ],
                                        Text(
                                          _durationLabel(
                                            item.track.durationSeconds,
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'Remove from queue',
                                          onPressed: () => unawaited(
                                            _removeQueueEntryAt(globalIndex),
                                          ),
                                          icon: const Icon(Icons.close),
                                        ),
                                        ReorderableDragStartListener(
                                          index: index,
                                          child: const Padding(
                                            padding: EdgeInsets.only(left: 8),
                                            child: Icon(Icons.drag_indicator),
                                          ),
                                        ),
                                      ],
                                    ),
                                    onTap: () => unawaited(
                                      _playTrack(
                                        item.track,
                                        queue: activeQueue,
                                        queueIndex: globalIndex,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          if (played.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Text(
                              'PLAYED',
                              style: TextStyle(color: _MusicPaint.onSurface60),
                            ),
                            const SizedBox(height: 6),
                            for (final item in played)
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: SizedBox(
                                  width: 30,
                                  height: 30,
                                  child: _coverArt(item.track, radius: 6),
                                ),
                                title: Text(
                                  item.track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  item.track.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _centerContent(bool compact) {
    if (query.text.trim().length >= 2) {
      // The search box is on every tab, so its results are too.
      return _searchResultsView();
    }
    final tracks = librarySongs.isNotEmpty ? librarySongs : _libraryTracks;
    switch (section) {
      case _MusicSection.discover:
        return _discoverBody(compact);
      case _MusicSection.songs:
        final filtered = _sortedSongs(tracks);
        return Column(
          children: [
            Row(
              children: [
                SegmentedButton<_SongsFilter>(
                  segments: const [
                    ButtonSegment(value: _SongsFilter.all, label: Text('All')),
                    ButtonSegment(
                      value: _SongsFilter.favorites,
                      label: Text('Favorites'),
                    ),
                    ButtonSegment(
                      value: _SongsFilter.mostPlayed,
                      label: Text('Most played'),
                    ),
                  ],
                  selected: {songsFilter},
                  onSelectionChanged: (value) =>
                      setState(() => songsFilter = value.first),
                ),
                const Spacer(),
                DropdownButton<_SongsSort>(
                  value: songsSort,
                  onChanged: (value) {
                    if (value == null) {
                      return;
                    }
                    setState(() => songsSort = value);
                  },
                  items: const [
                    DropdownMenuItem(
                      value: _SongsSort.title,
                      child: Text('Sort: title'),
                    ),
                    DropdownMenuItem(
                      value: _SongsSort.artist,
                      child: Text('Sort: artist'),
                    ),
                    DropdownMenuItem(
                      value: _SongsSort.album,
                      child: Text('Sort: album'),
                    ),
                    DropdownMenuItem(
                      value: _SongsSort.plays,
                      child: Text('Sort: plays'),
                    ),
                  ],
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: filtered.isEmpty
                      ? null
                      : () => unawaited(_playShuffled(filtered)),
                  icon: const Icon(Icons.shuffle),
                  label: const Text('Shuffle all'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    setState(() {
                      multiSelectMode = !multiSelectMode;
                      if (!multiSelectMode) {
                        selectedTrackIds.clear();
                      }
                    });
                  },
                  icon: Icon(
                    multiSelectMode
                        ? Icons.check_box
                        : Icons.check_box_outline_blank,
                  ),
                  label: Text(multiSelectMode ? 'Selecting' : 'Select'),
                ),
                if (multiSelectMode) ...[
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: selectedTrackIds.isEmpty
                        ? null
                        : () => unawaited(_addSelectedToQueue(filtered)),
                    icon: const Icon(Icons.queue_music),
                    label: const Text('Queue selected'),
                  ),
                ],
              ],
            ),
            if (loadingLibrary)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    SizedBox(width: 8),
                    Text('Loading full library...'),
                  ],
                ),
              ),
            Expanded(
              child: ListView.builder(
                key: const PageStorageKey('songs-list'),
                itemCount: filtered.length,
                itemBuilder: (context, index) => _trackTile(
                  filtered[index],
                  onTap: () => unawaited(_playFromList(filtered, index)),
                ),
              ),
            ),
          ],
        );
      case _MusicSection.albums:
        final entries = _albums.entries.toList()
          ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
        return GridView.builder(
          key: const PageStorageKey('albums-grid'),
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: compact ? 240 : 280,
            childAspectRatio: 0.9,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
          ),
          itemCount: entries.length,
          itemBuilder: (context, index) {
            final albumTracks = entries[index].value;
            return Card(
              child: InkWell(
                onTap: () => unawaited(_playFromList(albumTracks, 0)),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: SizedBox(
                          width: double.infinity,
                          child: _coverArt(albumTracks.first),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        entries[index].key,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        '${albumTracks.first.artist} • ${albumTracks.length} songs',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: _MusicPaint.onSurface70),
                      ),
                      Row(
                        children: [
                          TextButton(
                            onPressed: () =>
                                unawaited(_playFromList(albumTracks, 0)),
                            child: const Text('Play'),
                          ),
                          TextButton(
                            onPressed: () => unawaited(
                              _addTracksNext(
                                albumTracks,
                                sourceLabel: 'Album: ${entries[index].key}',
                              ),
                            ),
                            child: const Text('Play next'),
                          ),
                          TextButton(
                            onPressed: () =>
                                unawaited(_playShuffled(albumTracks)),
                            child: const Text('Shuffle'),
                          ),
                          IconButton(
                            tooltip: 'Share album',
                            onPressed: () => unawaited(
                              _shareAlbum(entries[index].key, albumTracks),
                            ),
                            icon: const Icon(Icons.share_outlined),
                          ),
                          IconButton(
                            tooltip: pinnedAlbums.contains(entries[index].key)
                                ? 'Unpin album'
                                : 'Pin album',
                            onPressed: () => unawaited(
                              _togglePin(
                                type: 'album',
                                value: entries[index].key,
                              ),
                            ),
                            icon: Icon(
                              pinnedAlbums.contains(entries[index].key)
                                  ? Icons.push_pin
                                  : Icons.push_pin_outlined,
                            ),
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
      case _MusicSection.artists:
        final entries = _artists.entries.toList()
          ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
        return ListView(
          key: const PageStorageKey('artists-list'),
          children: [
            for (final entry in entries)
              ListTile(
                leading: CircleAvatar(
                  child: Text(entry.key.substring(0, 1).toUpperCase()),
                ),
                title: Text(entry.key),
                subtitle: Text('${entry.value.length} songs'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Shuffle artist',
                      onPressed: () => unawaited(_playShuffled(entry.value)),
                      icon: const Icon(Icons.shuffle),
                    ),
                    IconButton(
                      tooltip: pinnedArtists.contains(entry.key)
                          ? 'Unpin artist'
                          : 'Pin artist',
                      onPressed: () => unawaited(
                        _togglePin(type: 'artist', value: entry.key),
                      ),
                      icon: Icon(
                        pinnedArtists.contains(entry.key)
                            ? Icons.push_pin
                            : Icons.push_pin_outlined,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Share artist',
                      onPressed: () =>
                          unawaited(_shareArtist(entry.key, entry.value)),
                      icon: const Icon(Icons.share_outlined),
                    ),
                  ],
                ),
                onTap: () => unawaited(_playFromList(entry.value, 0)),
              ),
          ],
        );
      case _MusicSection.playlists:
        return ListView(
          key: const PageStorageKey('playlists-list'),
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: playlistName,
                      decoration: const InputDecoration(
                        hintText: 'Create playlist',
                        prefixIcon: Icon(Icons.playlist_add),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => unawaited(_createPlaylistFromName()),
                    child: const Text('Create'),
                  ),
                ],
              ),
            ),
            if (playlists.isEmpty)
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text('No playlists yet. Create one above.'),
              )
            else
              for (final list in playlists)
                Card(
                  child: ExpansionTile(
                    leading: isMavaeCurated(list.name)
                        ? const MavaeMark(size: 30)
                        : const Icon(Icons.queue_music),
                    title: Text(
                      isMavaeCurated(list.name)
                          ? mavaeCuratedTitle(list.name)
                          : list.name,
                    ),
                    subtitle: Text(
                      isMavaeCurated(list.name)
                          ? '$mavaeCuratedPrefix · ${list.tracks.length} tracks'
                          : '${list.tracks.length} tracks',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Play playlist',
                          onPressed: list.tracks.isEmpty
                              ? null
                              : () => unawaited(_playFromList(list.tracks, 0)),
                          icon: const Icon(Icons.play_arrow),
                        ),
                        IconButton(
                          tooltip: 'Shuffle playlist',
                          onPressed: list.tracks.isEmpty
                              ? null
                              : () => unawaited(_playShuffled(list.tracks)),
                          icon: const Icon(Icons.shuffle),
                        ),
                        IconButton(
                          tooltip: 'Add playlist next',
                          onPressed: list.tracks.isEmpty
                              ? null
                              : () => unawaited(
                                  _addTracksNext(
                                    list.tracks,
                                    sourceLabel: 'Playlist: ${list.name}',
                                  ),
                                ),
                          icon: const Icon(Icons.queue_play_next_outlined),
                        ),
                        IconButton(
                          tooltip: 'Delete playlist',
                          onPressed: () async {
                            await music.removePlaylist(
                              widget.profileId,
                              list.id,
                            );
                            playlists = await music.playlists(widget.profileId);
                            await _syncProfileState();
                            if (mounted) {
                              setState(() {});
                            }
                          },
                          icon: const Icon(Icons.delete_outline),
                        ),
                        IconButton(
                          tooltip: pinnedPlaylists.contains(list.name)
                              ? 'Unpin playlist'
                              : 'Pin playlist',
                          onPressed: () => unawaited(
                            _togglePin(type: 'playlist', value: list.name),
                          ),
                          icon: Icon(
                            pinnedPlaylists.contains(list.name)
                                ? Icons.push_pin
                                : Icons.push_pin_outlined,
                          ),
                        ),
                        PopupMenuButton<String>(
                          tooltip: 'Playlist actions',
                          onSelected: (value) async {
                            switch (value) {
                              case 'share':
                                await _sharePlaylist(list);
                                break;
                              case 'export':
                                await _exportPlaylist(list);
                                break;
                              case 'public':
                                await _togglePlaylistPublic(list);
                                break;
                              case 'collab':
                                await _configureCollaborativePlaylist(list);
                                break;
                              case 'comment':
                                await _commentOnTarget(
                                  targetType: 'playlist',
                                  targetId: list.id,
                                  label: list.name,
                                );
                                break;
                              case 'report':
                                await _reportTarget(
                                  targetType: 'playlist',
                                  targetId: list.id,
                                  label: list.name,
                                );
                                break;
                            }
                          },
                          itemBuilder: (context) => const [
                            PopupMenuItem(
                              value: 'share',
                              child: Text('Share playlist'),
                            ),
                            PopupMenuItem(
                              value: 'export',
                              child: Text('Export playlist (.m3u)'),
                            ),
                            PopupMenuItem(
                              value: 'public',
                              child: Text('Toggle public/private'),
                            ),
                            PopupMenuItem(
                              value: 'collab',
                              child: Text('Collaborative editors'),
                            ),
                            PopupMenuDivider(),
                            PopupMenuItem(
                              value: 'comment',
                              child: Text('Comment'),
                            ),
                            PopupMenuItem(
                              value: 'report',
                              child: Text('Report'),
                            ),
                          ],
                        ),
                      ],
                    ),
                    children: [
                      for (var i = 0; i < list.tracks.length; i++)
                        _trackTile(
                          list.tracks[i],
                          onTap: () => unawaited(_playFromList(list.tracks, i)),
                        ),
                    ],
                  ),
                ),
          ],
        );
      case _MusicSection.favorites:
        return favorites.isEmpty
            ? const Center(
                child: Text('No favorites yet. Tap hearts to save songs.'),
              )
            : ListView.builder(
                key: const PageStorageKey('favorites-list'),
                itemCount: favorites.length,
                itemBuilder: (context, index) => _trackTile(
                  favorites[index],
                  onTap: () => unawaited(_playFromList(favorites, index)),
                ),
              );
      case _MusicSection.radio:
        return ListView(
          key: const PageStorageKey('radio-list'),
          children: [
            if (stations.isEmpty)
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text(
                  'No stations yet. Use "Start song radio" to create one.',
                ),
              ),
            for (final station in stations)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.radio),
                  title: Text(station.name),
                  subtitle: Text(
                    '${station.seedTitle} • ${station.queue.length} tracks',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Shuffle station',
                        onPressed: station.queue.isEmpty
                            ? null
                            : () => unawaited(_playShuffled(station.queue)),
                        icon: const Icon(Icons.shuffle),
                      ),
                      IconButton(
                        onPressed: () => unawaited(_removeStation(station)),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                  onTap: () => unawaited(_playFromList(station.queue, 0)),
                ),
              ),
            const SizedBox(height: 16),
            const Text(
              'Most played',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            if (mostPlayed.isEmpty)
              const Text('Play songs to build most-played recommendations.')
            else
              for (final item in mostPlayed)
                ListTile(
                  leading: SizedBox(
                    width: 42,
                    height: 42,
                    child: _coverArt(item, radius: 8),
                  ),
                  title: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${item.artist} • ${playCounts[item.id] ?? 0} plays',
                  ),
                  trailing: Text(_durationLabel(item.durationSeconds)),
                  onTap: () => unawaited(_playTrack(item)),
                ),
          ],
        );
      case _MusicSection.home:
        return ListView(
          key: const PageStorageKey('home-list'),
          children: [
            Text(
              'Your music.\nRediscovered.',
              style: TextStyle(
                fontSize: compact ? 34 : 52,
                fontWeight: FontWeight.w800,
                height: 1,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              'Fresh connections from your own collection.',
              style: TextStyle(color: _MusicPaint.onSurface70),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => unawaited(_openHomeCustomization()),
                  icon: const Icon(Icons.tune),
                  label: const Text('Customize home'),
                ),
                if (homeSectionOrder.contains('pinned'))
                  const Chip(label: Text('Pinned section enabled')),
              ],
            ),
            const SizedBox(height: 14),
            Card(
              color: _MusicPaint.blend(
                _MusicPaint.panel,
                _MusicPaint.overlayOpaque,
                0.62,
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    SizedBox(
                      width: compact ? 100 : 180,
                      height: compact ? 80 : 120,
                      child: picks.isEmpty
                          ? const SizedBox.shrink()
                          : _coverArt(picks.first, radius: 10),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Start with a favorite.',
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text('A station built from your library.'),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            children: [
                              FilledButton.icon(
                                onPressed: picks.isEmpty
                                    ? null
                                    : () => unawaited(
                                        _createStation(picks.first),
                                      ),
                                icon: const Icon(Icons.radio),
                                label: const Text('Start radio'),
                              ),
                              OutlinedButton(
                                onPressed: () =>
                                    _setSection(_MusicSection.songs),
                                child: const Text('Pick a song'),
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
            const SizedBox(height: 18),
            _curatedByMavaeShelf(compact),
            if (homeSectionOrder.contains('mostPlayed')) ...[
              const SizedBox(height: 14),
              const Text(
                'Made from your library',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 220,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: picks.length.clamp(0, 12),
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, index) => SizedBox(
                    width: compact ? 170 : 220,
                    child: Card(
                      child: InkWell(
                        onTap: () => unawaited(_playFromList(picks, index)),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: SizedBox(
                                  width: double.infinity,
                                  child: _coverArt(picks[index], radius: 10),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                picks[index].title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                picks[index].artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _MusicPaint.onSurface70,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
            if (homeSectionOrder.contains('pinned')) ...[
              const SizedBox(height: 12),
              const Text(
                'Pinned',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              if (pinnedAlbums.isEmpty &&
                  pinnedArtists.isEmpty &&
                  pinnedPlaylists.isEmpty)
                const Text(
                  'Pin albums, artists, or playlists from their lists.',
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final value in pinnedAlbums)
                      ActionChip(
                        label: Text('Album: $value'),
                        onPressed: () =>
                            unawaited(_togglePin(type: 'album', value: value)),
                      ),
                    for (final value in pinnedArtists)
                      ActionChip(
                        label: Text('Artist: $value'),
                        onPressed: () =>
                            unawaited(_togglePin(type: 'artist', value: value)),
                      ),
                    for (final value in pinnedPlaylists)
                      ActionChip(
                        label: Text('Playlist: $value'),
                        onPressed: () => unawaited(
                          _togglePin(type: 'playlist', value: value),
                        ),
                      ),
                  ],
                ),
            ],
            if (homeSectionOrder.contains('recents')) ...[
              const SizedBox(height: 12),
              const Text(
                'Recently played',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              if (recent.isEmpty)
                const Text('Nothing in recently played yet.')
              else
                SizedBox(
                  key: const ValueKey('music-recently-played'),
                  height: compact ? 210 : 240,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: recent.length.clamp(0, 16),
                    separatorBuilder: (_, __) => const SizedBox(width: 12),
                    itemBuilder: (context, index) {
                      final item = recent[index];
                      return SizedBox(
                        width: compact ? 150 : 180,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => unawaited(_playFromList(recent, index)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AspectRatio(
                                aspectRatio: 1,
                                child: _coverArt(item, radius: 12),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                item.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _MusicPaint.onSurface70,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ],
        );
    }
  }

  Widget _sidebar(MillitopLayoutPreset preset) {
    final tokens = context.millitopTheme;
    final compactRail = preset == MillitopLayoutPreset.haloSplit;
    Widget navItem(String label, IconData icon, _MusicSection value) {
      final selected = value == section;
      return Tooltip(
        message: label,
        child: ListTile(
          dense: true,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          selected: selected,
          selectedColor: _MusicPaint.onSurface,
          selectedTileColor: tokens.selectedSurface,
          leading: Icon(icon, size: 20),
          title: compactRail ? null : Text(label),
          onTap: () => _setSection(value),
        ),
      );
    }

    return Container(
      width: compactRail ? 92 : 220,
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
      decoration: BoxDecoration(
        border: Border(right: BorderSide(color: tokens.softBorder)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: compactRail
                ? const Icon(Icons.multitrack_audio, size: 28)
                : const Text(
                    'navidrome',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                  ),
          ),
          ListTile(
            dense: true,
            leading: const Icon(Icons.arrow_back),
            title: compactRail ? null : const Text('Back to app home'),
            onTap: () => unawaited(_exitToAppHome()),
          ),
          const SizedBox(height: 8),
          navItem('Listen now', Icons.play_circle_outline, _MusicSection.home),
          navItem('Discover', Icons.explore_outlined, _MusicSection.discover),
          navItem('Radio', Icons.radio_outlined, _MusicSection.radio),
          const SizedBox(height: 12),
          if (!compactRail)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                'LIBRARY',
                style: TextStyle(color: _MusicPaint.onSurface60),
              ),
            ),
          navItem('Songs', Icons.music_note_rounded, _MusicSection.songs),
          navItem('Albums', Icons.album_outlined, _MusicSection.albums),
          navItem('Artists', Icons.person_outline, _MusicSection.artists),
          navItem('Playlists', Icons.queue_music, _MusicSection.playlists),
          navItem('Favorites', Icons.favorite_outline, _MusicSection.favorites),
          if (MavaeAccess.available)
            ListTile(
              key: const ValueKey('music-ask-mavae'),
              leading: const MavaeMark(size: 24),
              title: compactRail ? null : const Text('Ask Mavae'),
              onTap: () => unawaited(MavaeAccess.show()),
            ),
          const Spacer(),
          ListTile(
            leading: const Icon(Icons.people_alt_outlined),
            title: compactRail ? null : const Text('Social center'),
            onTap: () => unawaited(_openSocialCenter()),
          ),
          ListTile(
            leading: const Icon(Icons.dynamic_feed_outlined),
            title: compactRail ? null : const Text('Activity feed'),
            onTap: () => unawaited(_openFeedPanel()),
          ),
          ListTile(
            leading: const Icon(Icons.admin_panel_settings_outlined),
            title: compactRail ? null : const Text('Moderation'),
            onTap: () => unawaited(_openModerationPanel()),
          ),
        ],
      ),
    );
  }

  Widget _bottomPlayerBar() {
    final track = activeTrack;
    if (track == null) {
      return const SizedBox.shrink();
    }
    return Container(
      height: 88,
      decoration: BoxDecoration(
        color: _MusicPaint.blend(
          _MusicPaint.panel,
          _MusicPaint.overlayOpaque,
          0.6,
        ),
        border: Border(
          top: BorderSide(
            color: _MusicPaint.blend(
              _MusicPaint.panel,
              _MusicPaint.onSurface,
              0.28,
            ),
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          SizedBox(width: 54, height: 54, child: _coverArt(track, radius: 8)),
          const SizedBox(width: 10),
          SizedBox(
            width: (MediaQuery.sizeOf(context).width * 0.12).clamp(
              110.0,
              220.0,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _MusicPaint.onSurface70),
                ),
                Text(
                  _sourceLabelForTrack(track),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _MusicPaint.onSurface54,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Favorite',
            onPressed: () => unawaited(_toggleFavorite(track)),
            icon: Icon(
              _isFavorite(track.id) ? Icons.favorite : Icons.favorite_border,
            ),
          ),
          IconButton(
            tooltip: shuffleEnabled ? 'Shuffle on' : 'Shuffle off',
            onPressed: _toggleShuffleMode,
            icon: Icon(
              Icons.shuffle,
              color: shuffleEnabled ? _MusicPaint.accent : null,
            ),
          ),
          IconButton(
            tooltip: 'Repeat: ${repeatMode.name}',
            onPressed: _cycleRepeatMode,
            icon: Icon(
              repeatMode == _RepeatMode.one ? Icons.repeat_one : Icons.repeat,
              color: repeatMode == _RepeatMode.off ? null : _MusicPaint.accent,
            ),
          ),
          if (MavaeAccess.available)
            IconButton(
              tooltip: 'Ask Mavae',
              onPressed: () => unawaited(MavaeAccess.show()),
              icon: const MavaeMark(size: 24),
            ),
          CastButton(requestBuilder: _castRequest),
          PlayOnButton(requestBuilder: _playOnRequest),
          const Spacer(),
          IconButton(
            onPressed: () => unawaited(_playPreviousTrackInQueue()),
            icon: const Icon(Icons.skip_previous),
          ),
          IconButton(
            onPressed: () => unawaited(_seekRelative(-10)),
            icon: const Icon(Icons.replay_10),
          ),
          IconButton(
            onPressed: () => unawaited(_togglePlayPause()),
            icon: Icon(
              playing ? Icons.pause_circle_filled : Icons.play_circle_fill,
              size: 38,
            ),
          ),
          IconButton(
            onPressed: () => unawaited(_seekRelative(10)),
            icon: const Icon(Icons.forward_10),
          ),
          IconButton(
            onPressed: () => unawaited(_playNextTrackInQueue()),
            icon: const Icon(Icons.skip_next),
          ),
          IconButton(
            tooltip: 'Stop playback',
            onPressed: () => unawaited(_clearQueueAndStop()),
            icon: const Icon(Icons.stop_circle_outlined),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: (MediaQuery.sizeOf(context).width * 0.20).clamp(
              180.0,
              360.0,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (trackLoading)
                  const LinearProgressIndicator(minHeight: 2)
                else if (playbackError.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      playbackError,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: _MusicPaint.warning,
                      ),
                    ),
                  ),
                Slider(
                  value: duration.inMilliseconds <= 0
                      ? 0
                      : position.inMilliseconds
                            .clamp(0, duration.inMilliseconds)
                            .toDouble(),
                  min: 0,
                  max: duration.inMilliseconds <= 0
                      ? 1
                      : duration.inMilliseconds.toDouble(),
                  onChanged: duration.inMilliseconds <= 0 || player == null
                      ? null
                      : (value) => unawaited(
                          player!.seek(Duration(milliseconds: value.toInt())),
                        ),
                  onChangeEnd: (value) => unawaited(_savePlaybackSession()),
                ),
                Row(
                  children: [
                    Text(
                      _clock(position),
                      style: const TextStyle(fontSize: 12),
                    ),
                    const Spacer(),
                    Text(
                      _clock(duration),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Spacer(),
          const Icon(Icons.volume_up_rounded),
          SizedBox(
            width: (MediaQuery.sizeOf(context).width * 0.06).clamp(60.0, 120.0),
            child: Slider(
              value: volume.clamp(0, 100),
              min: 0,
              max: 100,
              onChanged: player == null
                  ? null
                  : (value) => unawaited(_setVolume(value)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _mobilePlayerSheet() {
    final track = activeTrack;
    if (track == null) {
      return const SizedBox.shrink();
    }
    return SingleChildScrollView(
      child: Container(
        color: _MusicPaint.blend(
          _MusicPaint.panel,
          _MusicPaint.overlayOpaque,
          0.76,
        ),
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 24),
        child: Column(
          children: [
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, box) {
                final size = box.maxWidth.isFinite
                    ? box.maxWidth.clamp(200.0, 340.0)
                    : 300.0;
                return Center(
                  child: _vinylDeck(context, track, size: size),
                );
              },
            ),
            const SizedBox(height: 14),
            Text(
              track.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
            ),
            Text(
              track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _MusicPaint.onSurface70, fontSize: 18),
            ),
            TextButton(
              onPressed: () => unawaited(_openAlbumContext(track)),
              child: Text(track.album),
            ),
            const SizedBox(height: 4),
            Text(
              _sourceLabelForTrack(track),
              style: TextStyle(color: _MusicPaint.onSurface54, fontSize: 14),
            ),
            Text(
              _outputDeviceLabel(),
              style: TextStyle(color: _MusicPaint.onSurface54, fontSize: 12),
            ),
            Slider(
              value: duration.inMilliseconds <= 0
                  ? 0
                  : position.inMilliseconds
                        .clamp(0, duration.inMilliseconds)
                        .toDouble(),
              min: 0,
              max: duration.inMilliseconds <= 0
                  ? 1
                  : duration.inMilliseconds.toDouble(),
              onChanged: duration.inMilliseconds <= 0 || player == null
                  ? null
                  : (value) => unawaited(
                      player!.seek(Duration(milliseconds: value.toInt())),
                    ),
              onChangeEnd: (value) => unawaited(_savePlaybackSession()),
            ),
            Row(
              children: [
                Text(_clock(position), style: const TextStyle(fontSize: 12)),
                const Spacer(),
                Text(_clock(duration), style: const TextStyle(fontSize: 12)),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  onPressed: () => unawaited(_playPreviousTrackInQueue()),
                  icon: const Icon(Icons.skip_previous, size: 34),
                ),
                const SizedBox(width: 12),
                IconButton(
                  onPressed: () => unawaited(_togglePlayPause()),
                  icon: Icon(
                    playing
                        ? Icons.pause_circle_filled
                        : Icons.play_circle_fill,
                    size: 72,
                  ),
                ),
                const SizedBox(width: 12),
                IconButton(
                  onPressed: () => unawaited(_playNextTrackInQueue()),
                  icon: const Icon(Icons.skip_next, size: 34),
                ),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Favorite',
                  onPressed: () => unawaited(_toggleFavorite(track)),
                  icon: Icon(
                    _isFavorite(track.id)
                        ? Icons.favorite
                        : Icons.favorite_border,
                  ),
                ),
                IconButton(
                  onPressed: _toggleShuffleMode,
                  icon: Icon(
                    Icons.shuffle,
                    color: shuffleEnabled ? _MusicPaint.accent : null,
                  ),
                ),
                IconButton(
                  onPressed: _cycleRepeatMode,
                  icon: Icon(
                    repeatMode == _RepeatMode.one
                        ? Icons.repeat_one
                        : Icons.repeat,
                    color: repeatMode == _RepeatMode.off
                        ? null
                        : _MusicPaint.accent,
                  ),
                ),
                CastButton(requestBuilder: _castRequest),
                PlayOnButton(requestBuilder: _playOnRequest),
                PopupMenuButton<String>(
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'share', child: Text('Share')),
                    PopupMenuItem(
                      value: 'playlist',
                      child: Text('Add to playlist'),
                    ),
                    PopupMenuItem(
                      value: 'download',
                      child: Text('Download offline'),
                    ),
                    PopupMenuItem(value: 'comment', child: Text('Comment')),
                    PopupMenuItem(value: 'report', child: Text('Report')),
                    PopupMenuItem(
                      value: 'social',
                      child: Text('Open social center'),
                    ),
                  ],
                  onSelected: (value) async {
                    switch (value) {
                      case 'share':
                        await _shareTrack(track);
                        break;
                      case 'playlist':
                        await _pickPlaylistForTrack(track);
                        break;
                      case 'download':
                        await _downloadTrack(track);
                        break;
                      case 'comment':
                        await _commentOnTarget(
                          targetType: 'track',
                          targetId: track.id,
                          label: track.title,
                        );
                        break;
                      case 'report':
                        await _reportTarget(
                          targetType: 'track',
                          targetId: track.id,
                          label: track.title,
                        );
                        break;
                      case 'social':
                        await _openSocialCenter();
                        break;
                    }
                  },
                ),
              ],
            ),
            if (trackLoading)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: LinearProgressIndicator(minHeight: 2),
              ),
            if (playbackError.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  playbackError,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _MusicPaint.warning),
                ),
              ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: () => unawaited(_createStation(track)),
              icon: const Icon(Icons.radio),
              label: const Text('Start song radio'),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => Dialog.fullscreen(
                      child: Scaffold(
                        appBar: AppBar(title: const Text('Lyrics')),
                        body: Padding(
                          padding: const EdgeInsets.all(16),
                          child: SingleChildScrollView(child: _lyricsWidget()),
                        ),
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.fullscreen),
                  label: const Text('Lyrics full-screen'),
                ),
                OutlinedButton.icon(
                  onPressed: () => unawaited(_startSleepTimer(30)),
                  icon: const Icon(Icons.bedtime_outlined),
                  label: const Text('Sleep 30m'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Queue (${(activeQueue.length - activeQueueIndex - 1).clamp(0, 999)} up next)',
                style: TextStyle(color: _MusicPaint.onSurface70),
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 200,
              child: ListView(
                children: [
                  for (final item
                      in activeQueue
                          .skip(
                            (activeQueueIndex + 1).clamp(0, activeQueue.length),
                          )
                          .take(8))
                    ListTile(
                      dense: true,
                      leading: SizedBox(
                        width: 34,
                        height: 34,
                        child: _coverArt(item.track, radius: 6),
                      ),
                      title: Text(
                        item.track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        item.track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => unawaited(
                        _playTrack(
                          item.track,
                          queue: activeQueue,
                          queueIndex: activeQueue.indexOf(item),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _mobileScaffold() {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final bodyPadding = screenWidth >= 700 ? 18.0 : 12.0;
    Widget? playerStrip;
    if (activeTrack != null) {
      playerStrip = Material(
        color: _MusicPaint.blend(
          _MusicPaint.panel,
          _MusicPaint.overlayOpaque,
          0.64,
        ),
        child: ListTile(
          dense: true,
          leading: SizedBox(
            width: 42,
            height: 42,
            child: _coverArt(activeTrack!, radius: 8),
          ),
          title: Text(
            activeTrack!.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            activeTrack!.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: screenWidth < 500
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: playing ? 'Pause' : 'Play',
                      onPressed: () => unawaited(_togglePlayPause()),
                      icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                    ),
                    PopupMenuButton<int>(
                      tooltip: 'Playback actions',
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: -1, child: Text('Previous')),
                        PopupMenuItem(value: 1, child: Text('Next')),
                        PopupMenuItem(value: 0, child: Text('Stop playback')),
                      ],
                      onSelected: (value) {
                        if (value == -1) {
                          unawaited(_playPreviousTrackInQueue());
                        } else if (value == 1) {
                          unawaited(_playNextTrackInQueue());
                        } else {
                          unawaited(_clearQueueAndStop());
                        }
                      },
                    ),
                  ],
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Previous',
                      onPressed: () => unawaited(_playPreviousTrackInQueue()),
                      icon: const Icon(Icons.skip_previous),
                    ),
                    IconButton(
                      onPressed: () => unawaited(_togglePlayPause()),
                      icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                    ),
                    IconButton(
                      tooltip: 'Next',
                      onPressed: () => unawaited(_playNextTrackInQueue()),
                      icon: const Icon(Icons.skip_next),
                    ),
                    IconButton(
                      tooltip: 'Stop playback',
                      onPressed: () => unawaited(_clearQueueAndStop()),
                      icon: const Icon(Icons.stop_circle_outlined),
                    ),
                  ],
                ),
          onTap: () async {
            if (playerSheetOpen) {
              return;
            }
            playerSheetOpen = true;
            await showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => FractionallySizedBox(
                heightFactor: 0.94,
                child: _livePlayerSheet(),
              ),
            );
            if (mounted) {
              setState(() => playerSheetOpen = false);
            } else {
              playerSheetOpen = false;
            }
          },
        ),
      );
    }
    return _withKeyboardShortcuts(
      Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back to app home',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => unawaited(_exitToAppHome()),
          ),
          title: const Text('navidrome'),
          actions: [
            if (MavaeAccess.available)
              IconButton(
                key: const ValueKey('music-ask-mavae-mobile'),
                tooltip: 'Ask Mavae',
                onPressed: () => unawaited(MavaeAccess.show()),
                icon: const MavaeMark(size: 26),
              ),
            const WatchPartyIconButton(),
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
            IconButton(
              tooltip: 'Social center',
              onPressed: config == null
                  ? null
                  : () => unawaited(_openSocialCenter()),
              icon: const Icon(Icons.people_alt_outlined),
            ),
            IconButton(
              tooltip: 'Disconnect music profile',
              onPressed: config == null
                  ? null
                  : () => unawaited(_disconnectMusicProfile()),
              icon: const Icon(Icons.person_outline),
            ),
          ],
        ),
        body: SafeArea(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : error.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Text(error),
                  ),
                )
              : config == null
              ? _setupView()
              : Padding(
                  padding: EdgeInsets.all(bodyPadding),
                  child: Column(
                    children: [
                      TextField(
                        controller: query,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: 'Search your music',
                        ),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: PageStorage(
                          bucket: pageStorage,
                          child: _centerContent(true),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
        bottomNavigationBar: loading || config == null
            ? null
            : SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (playerStrip != null) playerStrip,
                    BottomNavigationBar(
                      type: BottomNavigationBarType.fixed,
                      showUnselectedLabels: true,
                      currentIndex: [
                        _MusicSection.home,
                        _MusicSection.discover,
                        _MusicSection.radio,
                        _MusicSection.favorites,
                      ].indexOf(section).clamp(0, 3),
                      onTap: (value) {
                        final sections = [
                          _MusicSection.home,
                          _MusicSection.discover,
                          _MusicSection.radio,
                          _MusicSection.favorites,
                        ];
                        _setSection(sections[value]);
                      },
                      items: const [
                        BottomNavigationBarItem(
                          icon: Icon(Icons.play_circle_outline),
                          label: 'Listen now',
                        ),
                        BottomNavigationBarItem(
                          icon: Icon(Icons.explore_outlined),
                          label: 'Discover',
                        ),
                        BottomNavigationBarItem(
                          icon: Icon(Icons.radio_outlined),
                          label: 'Radio',
                        ),
                        BottomNavigationBarItem(
                          icon: Icon(Icons.favorite_outline),
                          label: 'Library',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!ServiceFeatures.instance.musicOn) {
      return const FeatureOffScreen(name: 'Music');
    }
    final compact = MediaQuery.sizeOf(context).width < 1100;
    final preset = context.millitopTheme.layoutPreset;
    if (compact) {
      return _mobileScaffold();
    }
    final contentPane = Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
      child: Column(
        children: [
          TextField(
            controller: query,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Search your music',
            ),
          ),
          if (status.isNotEmpty) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                status,
                style: TextStyle(color: _MusicPaint.onSurface70),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Expanded(
            child: PageStorage(
              bucket: pageStorage,
              child: _centerContent(false),
            ),
          ),
        ],
      ),
    );

    Widget desktopBody;
    switch (preset) {
      case MillitopLayoutPreset.commandDeck:
        desktopBody = Row(
          children: [
            _nowPlayingPanel(),
            Expanded(child: contentPane),
            _sidebar(preset),
          ],
        );
        break;
      case MillitopLayoutPreset.haloSplit:
        desktopBody = Row(
          children: [
            _sidebar(preset),
            Expanded(
              child: Column(
                children: [
                  SizedBox(height: 300, child: _nowPlayingPanel()),
                  Expanded(child: contentPane),
                ],
              ),
            ),
          ],
        );
        break;
      case MillitopLayoutPreset.emberStack:
        desktopBody = Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  _sidebar(preset),
                  Expanded(child: contentPane),
                ],
              ),
            ),
            SizedBox(height: 250, child: _nowPlayingPanel()),
          ],
        );
        break;
      case MillitopLayoutPreset.streamRail:
      case MillitopLayoutPreset.cinematicTopBar:
        desktopBody = Row(
          children: [
            _sidebar(preset),
            Expanded(child: contentPane),
            _nowPlayingPanel(),
          ],
        );
        break;
    }

    return _withKeyboardShortcuts(
      Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : error.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Text(
                      error,
                      style: TextStyle(color: _MusicPaint.warning),
                    ),
                  ),
                )
              : config == null
              ? _setupView()
              : Column(
                  children: [
                    Expanded(child: desktopBody),
                    _bottomPlayerBar(),
                  ],
                ),
        ),
      ),
    );
  }
}
