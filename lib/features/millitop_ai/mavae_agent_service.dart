import 'dart:math' show max;
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import '../../services/live_tv_now_playing.dart';
import '../../services/live_tv_control.dart';
import 'mavae_game_finder.dart';
import 'mavae_manual.dart';
import '../../services/device_connection.dart';
import '../../services/home_preferences.dart';
import '../../services/household_billing.dart';
import '../../services/billing_models.dart';
import '../../services/music_search.dart';
import '../../services/music_service.dart';
import '../../services/mavae_music_curator.dart';
import '../../profiles/household_store.dart';
import '../../services/live_tv_playlist.dart';
import '../../services/live_tv_source.dart';
import '../../services/adult_content.dart';
import '../../services/sleep_mode.dart';
import '../../services/sleep_sounds_controller.dart';
import '../../services/support_requests.dart';
import 'ai_models.dart';
import 'ai_service.dart';
import 'backend_ai_service.dart';
import 'mavae_catalog_service.dart';
import 'mavae_drive.dart';
import 'mavae_lessons.dart';

typedef BillingSnapshotLoader =
    Future<AccountSnapshot?> Function(int profileId);
typedef SupportRequestListLoader = Future<SupportRequestPage> Function();
typedef MusicLibraryLoader = Future<List<MusicTrack>> Function(int profileId);
typedef MusicConfigLoader = Future<MusicServerConfig?> Function(int profileId);
typedef LiveTvSourcesLoader =
    Future<List<LiveTvSource>> Function(int profileId);
typedef LiveTvPlaylistLoader = Future<LiveTvPlaylist> Function(LiveTvSource);
/// Makes a playlist for a listener from their own Navidrome history.
typedef PlaylistCurator =
    Future<CuratedPlaylist> Function(
      int profileId,
      String requestText, {
      String? listenerName,
    });

/// The household's profiles (id and name), to curate "for Rachel".
typedef HouseholdProfilesLoader =
    Future<List<({int id, String name})>> Function();

typedef SportsLookupSender =
    Future<Map<String, dynamic>> Function(Map<String, dynamic> payload);

/// Household logins for this device: account details (members when the
/// device is signed in as the owner) and sending an invite.
typedef HouseholdAccountLoader = Future<Map<String, dynamic>> Function();
typedef HouseholdInviter =
    Future<Map<String, dynamic>> Function(String email, {String? name});

/// Schedules a DVR recording (arguments of a confirmed record_program
/// proposal plus the connection it was proposed on).
typedef DvrScheduler =
    Future<void> Function(
      int profileId,
      String connectionKey,
      Map<String, dynamic> args,
    );

class _ChannelLookupOutcome {
  const _ChannelLookupOutcome({required this.cards, required this.failed});
  final List<AiMediaMatch> cards;
  final List<String> failed;
}

class MavaeAgentService implements AiService {
  MavaeAgentService({
    required this.profileId,
    AiSender? planSend,
    AiService? chat,
    MavaeCatalogService? catalogService,
    BillingSnapshotLoader? billingSnapshotLoader,
    SupportRequestListLoader? supportRequestListLoader,
    MusicLibraryLoader? musicLibraryLoader,
    MusicConfigLoader? musicConfigLoader,
    LiveTvSourcesLoader? liveTvSourcesLoader,
    LiveTvPlaylistLoader? liveTvPlaylistLoader,
    SportsLookupSender? sportsSend,
    MavaeGameFinder? gameFinder,
    DvrScheduler? dvrScheduler,
    HouseholdAccountLoader? householdAccount,
    HouseholdInviter? householdInviter,
    MavaeLessonsClient? lessons,
    bool Function()? homeHubEnabled,
    PlaylistCurator? playlistCurator,
    HouseholdProfilesLoader? householdProfiles,
  }) : _planSend = planSend,
       _playlistCurator = playlistCurator ?? _defaultCurator,
       _householdProfiles = householdProfiles ?? _defaultHouseholdProfiles,
       _homeHubEnabled = homeHubEnabled ?? (() => DeviceConnection.instance.homeHubEnabled),
       // Lessons come from the dashboard; tests that fake the planner opt in.
       _lessons = lessons ?? (planSend == null ? DeviceMavaeLessonsClient() : null),
       _householdAccount =
           householdAccount ?? DeviceConnection.instance.account,
       _householdInviter =
           householdInviter ?? DeviceConnection.instance.inviteMember,
       _dvrScheduler = dvrScheduler ?? _defaultDvrScheduler,
       _gameFinderOverride = gameFinder,
       _chat = chat ?? BackendAiService.pairedDevice(),
       _billingSnapshotLoader =
           billingSnapshotLoader ?? _defaultBillingSnapshotLoader,
       _supportRequestListLoader =
           supportRequestListLoader ?? (() => SupportRequestsService().list()),
       _musicLibraryLoader =
           musicLibraryLoader ?? MusicService().loadLibraryCache,
       _musicConfigLoader = musicConfigLoader ?? MusicService().config,
       _liveTvSourcesLoader =
           liveTvSourcesLoader ?? HomePreferences().liveTvSources,
       _liveTvPlaylistLoader =
           liveTvPlaylistLoader ?? const LiveTvPlaylistService().loadFromSource,
       _sportsSend = sportsSend,
       catalog =
           catalogService ??
           MavaeCatalogService(
             profileId: profileId,
             fallback: chat ?? BackendAiService.pairedDevice(),
           );
  final int profileId;
  // Mavae in the person's own Drive (see mavae_drive.dart).
  late final MavaeDrive _drive = MavaeDrive(profileId: profileId);
  final AiSender? _planSend;
  final AiService _chat;
  final MavaeCatalogService catalog;
  final BillingSnapshotLoader _billingSnapshotLoader;
  final SupportRequestListLoader _supportRequestListLoader;
  final MusicLibraryLoader _musicLibraryLoader;
  final MusicConfigLoader _musicConfigLoader;
  final LiveTvSourcesLoader _liveTvSourcesLoader;
  final LiveTvPlaylistLoader _liveTvPlaylistLoader;
  final SportsLookupSender? _sportsSend;
  final MavaeGameFinder? _gameFinderOverride;
  final DvrScheduler _dvrScheduler;
  final HouseholdAccountLoader _householdAccount;
  final HouseholdInviter _householdInviter;
  final MavaeLessonsClient? _lessons;
  final bool Function() _homeHubEnabled;
  final PlaylistCurator _playlistCurator;
  final HouseholdProfilesLoader _householdProfiles;
  String _lessonBlock = '';
  bool _redoing = false;

  static const inviteMemberTool = 'invite_household_member';

  /// Home Hub pages people ask for by name.
  static const _hubPages = <String, (String, String)>{
    'calendar': ('/calendar', 'Calendar'),
    'chores': ('/chores', 'Chores'),
    'shopping': ('/shopping', 'Shopping'),
    'grocery': ('/shopping', 'Shopping'),
    'meal plan': ('/meal-planner', 'Meal planner'),
    'recipes': ('/recipes', 'Recipes'),
    'gold star': ('/gold-stars', 'Gold Star Club'),
    'agenda': ('/daily-agenda', 'Daily agenda'),
  };

  /// "Take me to the Home Hub", "open my calendar": a Go to Home Hub button
  /// (signed in automatically). How-to questions go to the manual.
  AiReply? _homeHubReply(String lowered) {
    if (!_homeHubEnabled()) return null; // only households that use Home Hub
    if (!RegExp(r'\b(open|go to|goto|take me to|launch|switch to|bring up|show)\b').hasMatch(lowered) ||
        mavaeLooksLikeHowTo(lowered)) {
      return null;
    }
    final aboutHub = RegExp(r'\b(home ?hub|the hub|family hub)\b').hasMatch(lowered);
    String? page;
    String? label;
    for (final entry in _hubPages.entries) {
      if (lowered.contains(entry.key)) {
        (page, label) = entry.value;
        break;
      }
    }
    if (!aboutHub && page == null) return null;
    final button = page == null ? 'Go to Home Hub' : 'Open $label in Home Hub';
    return AiReply(
      text: page == null
          ? 'Here you go — Home Hub opens signed in as you.'
          : 'That lives in Home Hub. It opens signed in as you.',
      media: [
        AiMediaMatch(
          sourceId: 'app',
          sourceName: 'MILLITOP Home Hub',
          mediaId: page == null ? MavaeScreens.homeHub : '${MavaeScreens.homeHub}:$page',
          title: button,
          mediaType: 'screen',
          cachedAt: DateTime.now(),
        ),
      ],
    );
  }
  static final _emailPattern = RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}');

  // Same cues as the dashboard's studyIntent (hub-mavae-routes.mjs).
  static final _storyCue = RegExp(
    r'\b(?:tell|make up|telling)\b(?:\s+\w+){0,3}\s+(?:a |another |some )?(?:bedtime |short |long )?(?:story|stories|fairy tale)\b|\bread(?:ing)?\b(?:\s+\w+){0,3}\s+(?:a |another |some )(?:bedtime )?(?:story|stories|book)\b|\bstory ?time\b',
    caseSensitive: false,
  );
  static final _learnCue = RegExp(
    r'\b(teach (me|us|him|her|them)|tutor (me|us|him|her|them)|help (me|us|him|her|them) (learn|study)|i want to learn|make (me |us )?(a |an )?(quiz|test|class|course|syllabus|lesson plan)|plan (a |an )?(class|course|lesson|syllabus))\b',
    caseSensitive: false,
  );

  /// "Tell me a story about…", "read me a bedtime story", "teach me fractions":
  /// opens her stories or classes, starting from what was asked.
  static AiReply? studyReply(String userText) {
    final story = _storyCue.hasMatch(userText);
    if (!story && !_learnCue.hasMatch(userText)) return null;
    return AiReply(
      text: story
          ? "I'd love to! Tell me what the story should be about and how long, or pick one we've already started."
          : "Let's learn together! Tell me the subject and level and I'll plan the class, then teach it at your pace.",
      media: [
        AiMediaMatch(
          sourceId: 'app',
          sourceName: 'Mavae',
          mediaId: story ? MavaeScreens.stories : MavaeScreens.learn,
          title: story ? 'Open stories' : 'Open Learn',
          mediaType: 'screen',
          overview: userText.length > 600 ? userText.substring(0, 600) : userText,
          cachedAt: DateTime.now(),
        ),
      ],
    );
  }

  /// "Invite jane@x.com", "add bob@x.com to my account", "who's on my
  /// account?". How-to questions go to the manual instead.
  Future<AiReply?> _householdReply(String userText, String key) async {
    final lowered = userText.toLowerCase();
    final email = _emailPattern.firstMatch(userText)?.group(0);
    final wantsInvite = email != null &&
        RegExp(r'\b(add|invite|share|give|send|let)\b').hasMatch(lowered);
    final aboutAccount = RegExp(r'\b(account|household|logins?|sign in|log in|access)\b').hasMatch(lowered);
    final wantsList = aboutAccount && RegExp(
      r"\b(who('s| is| has)? (on|in|can (sign|log) in|has access)|list (the )?(users|members|people)|(users|members|people) (on|in) (my|our|the) account)",
    ).hasMatch(lowered);
    if (!wantsInvite && !wantsList) return null;

    Map<String, dynamic> account;
    try {
      account = await _householdAccount();
    } catch (_) {
      return const AiReply(
        text: "I can't reach your household account right now. Check that this "
            'device is online and signed in, then ask me again.',
      );
    }
    final member = account['member'] is Map
        ? Map<String, dynamic>.from(account['member'] as Map)
        : null;
    final household = account['household'] is Map
        ? '${(account['household'] as Map)['name'] ?? 'your household'}'
        : 'your household';
    if (member == null) {
      return const AiReply(
        text: "This device was connected before email sign-in, so I can't tell "
            'who you are. Open More → This device (or the Connected button), sign '
            'out, and sign in with the account owner’s email. Then ask me again.',
      );
    }
    final owner = member['role'] == 'owner';

    if (wantsList) {
      if (!owner) {
        return AiReply(
          text: 'You’re signed in as ${member['email']}, a member of $household. '
              'Only the account owner can see and manage everyone who signs in.',
        );
      }
      final people = account['members'] is List
          ? [for (final m in account['members'] as List) if (m is Map) m]
          : const <Map>[];
      if (people.isEmpty) {
        return AiReply(text: 'Nobody else can sign in to $household yet. Say “invite” and their email to add someone.');
      }
      final lines = [
        'People who can sign in to $household:',
        for (final m in people)
          '• ${m['name'] != null ? '${m['name']} · ' : ''}${m['email']} — '
              '${m['role'] == 'owner' ? 'account owner' : switch (m['status']) {
                  'active' => 'signed up',
                  'invited' => 'invite sent',
                  _ => 'invite expired',
                }}',
        'To add someone, say “invite” and their email. To remove someone, use Account → Household logins.',
      ];
      return AiReply(text: lines.join('\n'));
    }

    if (!owner) {
      return const AiReply(
        text: 'Only the account owner can invite people. Ask them to invite this '
            'email from Account → Household logins, or to ask me.',
      );
    }
    final address = email!.toLowerCase();
    return AiReply(
      text: 'I can invite $address to $household. They’ll get an email to choose a '
          'password, then they can sign in on any TV, PC or phone and see '
          'everything except billing. Shall I send it?',
      proposal: AiActionProposal(
        tool: inviteMemberTool,
        arguments: {'email': address},
        summary: 'Invite $address to $household. They can sign in on any device '
            'and see everything except billing.',
        connectionKey: key,
        stateKey: 'household',
      ),
    );
  }

  Future<String> _executeInvite(AiActionProposal proposal) async {
    if (_consumed.contains(proposal) ||
        DateTime.now().difference(proposal.createdAt) >
            const Duration(minutes: 30) ||
        DeviceConnection.instance.connectionKey != proposal.connectionKey) {
      throw StateError('That offer expired or was already used. Ask again.');
    }
    _consumed.add(proposal);
    final email = proposal.arguments['email'] as String;
    final result = await _householdInviter(email);
    if (result['emailSent'] == true) {
      return 'Done — I sent an invite to $email. Once they choose a password '
          'they can sign in on any device. You’ll see them under Account → '
          'Household logins.';
    }
    final link = result['inviteUrl'];
    return 'I added $email, but the email didn’t go out. Send them this link '
        'instead (it works once, for 7 days): $link';
  }

  static Future<void> _defaultDvrScheduler(
    int profileId,
    String connectionKey,
    Map<String, dynamic> args,
  ) => LiveTvControlService().scheduleDvr(
    expectedConnection: connectionKey,
    profileId: profileId,
    sourceId: args['sourceId'] as String,
    channelId: args['channelId'] as String,
    channelName: args['channelName'] as String,
    title: args['title'] as String,
    startUtc: DateTime.parse(args['startUtc'] as String),
    endUtc: DateTime.parse(args['endUtc'] as String),
    streamUrl: (args['streamUrl'] as String?) ?? '',
  );

  Future<String> _executeRecording(AiActionProposal proposal) async {
    if (_consumed.contains(proposal) ||
        DateTime.now().difference(proposal.createdAt) >
            const Duration(minutes: 30) ||
        DeviceConnection.instance.connectionKey != proposal.connectionKey) {
      throw StateError('That offer expired or was already used. Ask again.');
    }
    _consumed.add(proposal);
    final args = proposal.arguments;
    final start = DateTime.parse(args['startUtc'] as String);
    await _dvrScheduler(profileId, proposal.connectionKey, args);
    return 'Done — I’ll record “${args['title']}” on ${args['channelName']} '
        '${_dayLabel(start, DateTime.now())} at '
        '${MavaeGameFinder.clockLabel(start.add(const Duration(minutes: 5)))}. '
        'It will be in Recordings.';
  }
  late final MavaeGameFinder _gameFinder =
      _gameFinderOverride ??
      MavaeGameFinder(
        sources: _liveTvSourcesLoader,
        channels: (source) async =>
            (await _liveTvPlaylistLoader(source)).channels,
        guide: LiveTvNowPlayingService.instance.quickProgramsFor,
      );
  final Set<AiActionProposal> _consumed = {};
  bool _executing = false;
  String? _lastPresentedChannelAlias;
  List<AiMediaMatch> _lastPresentedChannelMatches = const [];

  String _messageTextWithContext(AiMessage message) {
    if (message.media.isEmpty) {
      return message.text;
    }
    final context = message.media
        .take(5)
        .map(
          (item) =>
              '${item.title}${item.year == null ? '' : ' (${item.year})'} [${item.mediaType}]',
        )
        .join('; ');
    return '${message.text}\nContext results: $context';
  }

  String? _catalogFollowUpTitle(List<AiMessage> history) {
    if (history.length < 2) {
      return null;
    }
    final latest = history.last;
    if (latest.role != AiRole.user) {
      return null;
    }
    final previous = history[history.length - 2];
    if (previous.role != AiRole.assistant) {
      return null;
    }
    final previousText = previous.text.toLowerCase();
    if (!previousText.contains('catalog') ||
        (!previousText.contains('specific title') &&
            !previousText.contains('search') &&
            !previousText.contains('title'))) {
      return null;
    }
    return mavaeTitleQuery(latest.text) ?? _cleanFollowUpTitle(latest.text);
  }

  String? _cleanFollowUpTitle(String text) {
    final compact = text.trim();
    if (compact.length < 2 || compact.length > 200) {
      return null;
    }
    final normalized = compact.toLowerCase();
    if (normalized.startsWith('i gave you a title')) {
      final stripped = compact
          .replaceFirst(
            RegExp(
              r'''^i\s+gave\s+you\s+a\s+title\s*(?:it(?:'s|s|\s+is))?\s*''',
              caseSensitive: false,
            ),
            '',
          )
          .trim();
      return stripped.isEmpty ? null : stripped;
    }
    return null;
  }

  static Map<String, dynamic> validatePlan(Map<String, dynamic> value) {
    final kind = value['kind'];
    final tool = value['tool'];
    final message = value['message'];
    final rawArgs = value['arguments'];
    if (!['chat', 'clarify', 'tool'].contains(kind) ||
        message is! String ||
        message.trim().isEmpty ||
        message.length > 1500 ||
        rawArgs is! Map ||
        value.keys.toSet().difference({
          'kind',
          'tool',
          'message',
          'arguments',
        }).isNotEmpty) {
      throw const FormatException('Invalid plan.');
    }
    final args = Map<String, dynamic>.from(rawArgs);
    bool exact(Set<String> keys) =>
        args.length == keys.length && args.keys.every(keys.contains);
    bool query() =>
        args['query'] is String &&
        (args['query'] as String).trim().isNotEmpty &&
        (args['query'] as String).length <= 200;
    var valid = false;
    if (kind != 'tool') {
      valid = tool == 'none' && args.isEmpty;
    } else {
      switch (tool) {
        case 'search_media':
          valid =
              exact({'query', 'mediaType'}) &&
              query() &&
              ['movie', 'series', 'all'].contains(args['mediaType']);
          break;
        case 'search_music':
          valid =
              exact({'query', 'category'}) &&
              query() &&
              ['track', 'artist', 'album', 'all'].contains(args['category']);
          break;
        case 'search_channels':
          valid = exact({'query'}) && query();
          break;
        case 'sleep_status':
        case 'preview_cancel_sleep_timer':
          valid = args.isEmpty;
          break;
        case 'drive_link':
        case 'drive_search':
        case 'drive_about':
        case 'drive_play':
        case 'preview_drive_note':
        case 'preview_drive_playlist':
          valid = MavaeDrive.validate(tool, args);
          break;
        case 'preview_sleep_timer':
          valid =
              exact({'operation', 'minutes'}) &&
              ['start', 'extend'].contains(args['operation']) &&
              args['minutes'] is int &&
              (args['minutes'] as int) >= 1 &&
              (args['minutes'] as int) <= 720;
          break;
        case 'preview_sleep_sounds':
          valid =
              exact({'operation'}) &&
              ['start', 'stop', 'pause', 'resume'].contains(args['operation']);
          break;
        case 'preview_sound_layer':
          valid =
              exact({'soundId', 'enabled', 'volume'}) &&
              SleepSoundsController.simpleSoundIds.contains(args['soundId']) &&
              args['enabled'] is bool &&
              args['volume'] is int &&
              (args['volume'] as int) >= 0 &&
              (args['volume'] as int) <= 100;
          break;
      }
    }
    if (!valid) {
      throw const FormatException('Unsupported plan.');
    }
    return {'kind': kind, 'tool': tool, 'message': message, 'arguments': args};
  }

  /// Mavae learns: a correction ("no, I meant…", "remember that…") becomes a
  /// lesson on the dashboard (applied at once for the account owner and
  /// trainers, otherwise waiting for approval). Every other message picks up
  /// the household's taught shortcuts and lessons first.
  @override
  Future<AiReply> reply(AiRequest request) async {
    if (request.profileId != profileId.toString()) {
      throw StateError('Profile changed.');
    }
    final lessons = _lessons;
    final messages = request.messages;
    _lessonBlock = '';
    if (lessons == null || messages.isEmpty || messages.last.role != AiRole.user) {
      return _answer(request);
    }
    final last = messages.last;
    final text = last.text.trim();
    final earlier = messages.sublist(0, messages.length - 1);
    if (!_redoing &&
        mavaeLooksLikeTeaching(
          text,
          afterReply: earlier.any((m) => m.role == AiRole.assistant),
        )) {
      final taught = await lessons.teach(text, earlier);
      if (taught != null) {
        if (taught.redo.isEmpty) return AiReply(text: taught.text);
        _redoing = true;
        try {
          final again = await reply(
            AiRequest(
              profileId: request.profileId,
              messages: [...earlier, AiMessage(role: AiRole.user, text: taught.redo)],
            ),
          );
          return AiReply(
            text: '${taught.text} ${again.text}'.trim(),
            media: again.media,
            proposal: again.proposal,
          );
        } finally {
          _redoing = false;
        }
      }
    }
    final found = await lessons.lessons(text);
    _lessonBlock = found.block;
    final rewritten = mavaeApplyShortcuts(last.text, found.shortcuts);
    if (rewritten == last.text) return _answer(request);
    return _answer(
      AiRequest(
        profileId: request.profileId,
        messages: [
          ...earlier,
          AiMessage(role: last.role, text: rewritten, media: last.media, proposal: last.proposal),
        ],
      ),
    );
  }

  Future<AiReply> _answer(AiRequest request) async {
    final connection = DeviceConnection.instance;
    if (_planSend == null) {
      await connection.start();
    }
    final key = connection.connectionKey;
    final history = request.messages;
    final userText = history.last.text.trim();
    final lowered = userText.toLowerCase();
    final aboutDrive = MavaeDrive.mentionsDrive(lowered);
    if (_wantsResetChannelPreference(lowered)) {
      await _clearChannelPreferences();
      return const AiReply(
        text:
            'Done. I cleared your saved channel preferences for this profile. I will ask again when there are multiple channel matches.',
      );
    }
    final study = studyReply(userText);
    if (study != null) {
      return study;
    }
    final hub = _homeHubReply(lowered);
    if (hub != null) {
      return hub;
    }
    final householdAnswer = await _householdReply(userText, key);
    if (householdAnswer != null) {
      return householdAnswer;
    }
    final help = _helpReply(userText);
    if (help != null) {
      return help;
    }
    final resume = await _continueReply(lowered);
    if (resume != null) {
      return resume;
    }
    if (!aboutDrive && MavaeMusicCurator.isCurationRequest(lowered)) {
      return _curatePlaylist(userText);
    }
    final mood = await _moodReply(lowered);
    if (mood != null) {
      return mood;
    }
    if (_wantsRecommendation(lowered)) {
      return _recommendReply();
    }
    if (_isBillingIntent(lowered)) {
      return _billingStatusReply();
    }
    if (_isSupportRequestIntent(lowered)) {
      return _supportRequestReply(userText);
    }
    final ordinal = await _resolveOrdinalSelection(history);
    if (ordinal != null) {
      return ordinal;
    }
    if (!aboutDrive && _isOpenPresentedChannelIntent(lowered)) {
      if (_lastPresentedChannelMatches.isEmpty) {
        return const AiReply(
          text:
              'I do not have a recent channel selection yet. Ask me to find a channel first.',
        );
      }
      if (_lastPresentedChannelMatches.length > 1) {
        return AiReply(
          text:
              'I still have multiple channel options. Say "play the first one" (or second/third) or tap a result.',
          media: _lastPresentedChannelMatches,
        );
      }
      final only = _lastPresentedChannelMatches.first;
      return AiReply(
        text: 'Got it. Tap Open Live TV source to tune ${only.title}.',
        media: [only],
      );
    }
    final explicitChannelQuery = aboutDrive ? null : _extractExplicitChannelQuery(userText);
    if (explicitChannelQuery != null) {
      return _channels(explicitChannelQuery, explicitPlay: true);
    }
    final explicitMusicQuery = aboutDrive ? null : _extractExplicitMusicQuery(userText);
    if (explicitMusicQuery != null) {
      return _music(explicitMusicQuery, 'any', explicitPlay: true);
    }
    if (!aboutDrive && _isSportsLookupIntent(lowered)) {
      return _sportsLookup(
        query: userText,
        key: key,
        connection: connection,
      );
    }
    final catalogIntent = mavaeCatalogIntent(history.last.text);
    if (!aboutDrive &&
        (catalogIntent.type == CatalogIntentType.explicitAvailability ||
            catalogIntent.type == CatalogIntentType.catalogSearch)) {
      return catalog.search(
        catalogIntent.query,
        mediaType: catalogIntent.mediaType,
        messages: history,
        allowAssumptionPreamble: true,
      );
    }
    if (!aboutDrive && catalogIntent.type == CatalogIntentType.ambiguous) {
      return const AiReply(
        text:
            'I can search your catalog, but I need a specific title, franchise, or character first.',
      );
    }
    final followUpTitle = aboutDrive ? null : _catalogFollowUpTitle(history);
    if (followUpTitle != null) {
      return catalog.search(
        followUpTitle,
        mediaType: 'all',
        messages: history,
        allowAssumptionPreamble: true,
      );
    }
    var start = history.length > 7 ? history.length - 7 : 0;
    while (start < history.length - 1 &&
        (history.skip(start).any((m) => m.text.length > 12000) ||
            history.skip(start).fold<int>(0, (n, m) => n + m.text.length) >
                40000)) {
      start += 2;
    }
    final sent = history.skip(start).toList();
    final sentChars = sent.fold<int>(0, (n, m) => n + _messageTextWithContext(m).length);
    String withLessons(String text, bool isLast) {
      // Her lessons ride along with the newest message, within the size limits.
      if (!isLast || _lessonBlock.isEmpty) return text;
      final combined = '$text\n\n$_lessonBlock';
      return combined.length <= 11900 && sentChars + _lessonBlock.length + 2 <= 39800 ? combined : text;
    }

    final payload = <String, dynamic>{
      'task': 'plan',
      'messages': [
        for (var i = 0; i < sent.length; i++)
          {
            'role': sent[i].role.name,
            'text': withLessons(_messageTextWithContext(sent[i]), i == sent.length - 1),
          },
      ],
    };
    final data = _planSend != null
        ? await _planSend(payload)
        : await connection.postDevice(
            '/api/device/ai/chat',
            payload,
            expectedConnection: key,
          );
    final mode = data['mode']?.toString();
    final actionsEnabled = data['actionsEnabled'];
    final rawPlan = data['plan'];
    final planMap = rawPlan is Map<String, dynamic>
        ? rawPlan
        : (rawPlan is Map ? Map<String, dynamic>.from(rawPlan) : null);
    if (planMap == null) {
      final answer = data['answer'];
      if (answer is String &&
          answer.trim().isNotEmpty &&
          answer.length <= 60000) {
        return AiReply(text: answer.trim());
      }
      throw const FormatException('Planner response invalid.');
    }
    final validMode =
        mode == null ||
        mode.isEmpty ||
        mode == 'local_plan' ||
        mode == 'local_chat';
    if (!validMode || (actionsEnabled != null && actionsEnabled is! bool)) {
      throw const FormatException('Planner response invalid.');
    }
    final plan = validatePlan(planMap);
    if (_planSend == null && connection.connectionKey != key) {
      throw StateError('Connection changed.');
    }
    if (plan['kind'] == 'clarify') {
      return AiReply(text: plan['message'] as String);
    }
    if (plan['kind'] == 'chat') {
      // The planner already wrote her answer as Mavae: using it saves a second full model call
      // (about 1.5 s) before she can speak.
      final said = (plan['message'] as String)
          .replaceFirst(RegExp(r'^\s*Mavae\s*:\s*', caseSensitive: false), '')
          .trim();
      if (said.isNotEmpty) return AiReply(text: said);
      return _chat.reply(request);
    }
    final args = plan['arguments'] as Map<String, dynamic>;
    final tool = plan['tool'] as String;
    switch (tool) {
      case 'search_media':
        final found = await catalog.search(
          args['query'] as String,
          mediaType: args['mediaType'] as String,
        );
        if (args['mediaType'] != 'all') return found;
        // A search of everything includes the songs, artists and albums too.
        try {
          final songs = await searchMusic(args['query'] as String);
          if (songs.media.isEmpty) return found;
          return AiReply(
            text: found.text,
            media: [...found.media, ...songs.media],
            proposal: found.proposal,
          );
        } catch (_) {
          return found;
        }
      case 'search_music':
        return _music(args['query'] as String, args['category'] as String);
      case 'search_channels':
        return _channels(args['query'] as String);
      case 'sleep_status':
        return AiReply(text: _sleepStatus());
      case 'drive_link':
      case 'drive_search':
      case 'drive_about':
      case 'drive_play':
        return _drive.run(tool, args, key);
      default:
        return _preview(tool, args, key);
    }
  }

  /// Global search: live channels whose name matches [query].
  static Future<CuratedPlaylist> _defaultCurator(
    int profileId,
    String requestText, {
    String? listenerName,
  }) => MavaeCuratorRunner().curate(
    profileId,
    requestText: requestText,
    listenerName: listenerName,
  );

  static Future<List<({int id, String name})>>
  _defaultHouseholdProfiles() async {
    final store = HouseholdStore.instance;
    await store.initialize();
    return [for (final p in await store.profiles()) (id: p.id, name: p.name)];
  }

  /// Mavae the music curator (thirty years of making mixes): a playlist
  /// from the listener's own Navidrome history, saved to their account.
  /// "...for Rachel" curates from Rachel's history when her profile is on
  /// this device.
  Future<AiReply> _curatePlaylist(String userText) async {
    var target = profileId;
    String? listener;
    final named = RegExp(r'\bfor\s+([a-z][a-z\-]+)', caseSensitive: false)
        .allMatches(userText)
        .map((m) => m.group(1)!.toLowerCase())
        .toSet();
    named.removeAll(const {
      'me', 'us', 'my', 'the', 'a', 'an', 'our', 'tonight', 'today', //
      'work', 'focus', 'sleep', 'dinner',
    });
    if (named.isNotEmpty) {
      try {
        for (final profile in await _householdProfiles()) {
          final first = profile.name.trim().split(RegExp(r'\s+')).first;
          if (named.contains(first.toLowerCase()) && profile.id != profileId) {
            target = profile.id;
            listener = first;
            break;
          }
        }
      } catch (_) {}
    }
    try {
      final made = await _playlistCurator(
        target,
        userText,
        listenerName: listener,
      );
      final whose = listener == null ? 'your' : "$listener's";
      return AiReply(
        text:
            'Here\'s "${made.title}", curated from $whose listening history. '
            '${made.blurb} It\'s saved in $whose Navidrome playlists as '
            '"${made.name}".',
        media: [
          AiMediaMatch(
            sourceId: 'mavae-curator:$target',
            sourceName: mavaeCuratedPrefix,
            mediaId: made.id,
            title: made.name,
            mediaType: 'music-playlist',
            cachedAt: made.createdAtUtc,
            overview: made.blurb,
            genres: {
              for (final t in made.tracks.take(40))
                if ((t.genre ?? '').trim().isNotEmpty) t.genre!.trim(),
            }.take(4).toList(),
          ),
        ],
      );
    } catch (error) {
      return AiReply(
        text:
            'I couldn\'t put that playlist together just now: '
            '${error.toString().replaceFirst('Bad state: ', '')}',
      );
    }
  }

  Future<AiReply> searchChannels(String query) => _channels(query);

  /// "Right now: Chopped (until 3:00 PM), then Beat Bobby Flay." for a
  /// channel found by search, or null when its guide isn't available.
  Future<String?> whatsOnChannel(AiMediaMatch channel) async {
    if (channel.mediaType != 'channel') return null;
    try {
      final sources = await _liveTvSourcesLoader(profileId);
      final source = sources.where((s) => s.id == channel.sourceId).firstOrNull;
      if (source == null) return null;
      final found = await LiveTvNowPlayingService.instance
          .channelForKey(source, channel.mediaId)
          .timeout(const Duration(seconds: 8));
      if (found == null) return null;
      final programs = await LiveTvNowPlayingService.instance
          .programsFor(source, found)
          .timeout(const Duration(seconds: 10));
      final slot = LiveTvNowPlayingService.nowAndNext(programs, DateTime.now());
      final now = slot.now;
      final next = slot.next;
      if (now == null && next == null) return null;
      if (now == null) {
        return 'Next: ${next!.title} at ${MavaeGameFinder.clockLabel(next.start)}.';
      }
      return 'Right now: ${now.title} (until ${MavaeGameFinder.clockLabel(now.end)})'
          '${next == null ? '.' : ', then ${next.title}.'}';
    } catch (_) {
      return null;
    }
  }

  /// Global search: what's on your channels for these keywords, from guide
  /// titles and event channel names ("Duke Basketball" -> FOX, on now).
  Future<AiReply> searchOnTv(String query) async {
    final hits = await _gameFinder.find(
      profileId,
      query,
      requireAll: true,
      limit: 12,
    );
    final now = DateTime.now();
    return AiReply(text: '', media: [for (final hit in hits) hit.toMatch(now)]);
  }

  MusicSearchIndex? _musicIndex;
  DateTime? _musicIndexAt;

  /// Global search: songs, artists and albums in the cached music library.
  /// The library is read and indexed once, then reused, so results come
  /// back with each keystroke instead of after re-reading it from storage.
  Future<AiReply> searchMusic(String query) async {
    var index = _musicIndex;
    final builtAt = _musicIndexAt;
    if (index == null ||
        builtAt == null ||
        DateTime.now().difference(builtAt) > const Duration(minutes: 2)) {
      index = MusicSearchIndex(await _musicLibraryLoader(profileId));
      if (index.length > 0) {
        _musicIndex = index;
        _musicIndexAt = DateTime.now();
      }
    }
    return AiReply(
      text: '',
      media: [
        for (final track in index.search(query, limit: 12))
          _musicMatch(track),
      ],
    );
  }

  static AiMediaMatch _musicMatch(MusicTrack t) => AiMediaMatch(
    sourceId: 'music-cache',
    sourceName: 'Cached music library',
    mediaId: t.id,
    title: t.title,
    mediaType: 'music',
    cachedAt: DateTime.fromMillisecondsSinceEpoch(0),
    year: t.year,
    overview:
        '${t.artist} | ${t.album} | ${t.durationSeconds ~/ 60}:${(t.durationSeconds % 60).toString().padLeft(2, '0')}',
    genres: [if (t.genre != null) t.genre!],
  );

  Future<AiReply> _music(
    String query,
    String category, {
    bool explicitPlay = false,
  }) async {
    final tracks = await _musicLibraryLoader(profileId);
    final config = await _musicConfigLoader(profileId);
    bool matches(MusicTrack t) {
      final haystack = switch (category) {
        'artist' => t.artist,
        'album' => t.album,
        'track' => t.title,
        _ => '${t.title} ${t.artist} ${t.album}',
      };
      return mavaeMatchesTitle(haystack, query);
    }

    final found = tracks.where(matches).toList();
    if (tracks.isEmpty) {
      return const AiReply(
        text:
            'No cached music library is available for this profile. Open Music and load the library, then retry.',
      );
    }
    if (config == null && found.isEmpty) {
      return const AiReply(
        text:
            'I found matches in your cached music library, but the music server is not connected right now. Open Music to reconnect and start playback.',
      );
    }
    if (explicitPlay && found.length == 1) {
      final only = found.first;
      final connectivity = config == null
          ? ' Playback may require reconnecting Music first.'
          : '';
      return AiReply(
        text:
            'I found one strong match: ${only.title} by ${only.artist}. Tap Open Music to start playback.$connectivity',
        media: [
          AiMediaMatch(
            sourceId: 'music-cache',
            sourceName: 'Cached music library',
            mediaId: only.id,
            title: only.title,
            mediaType: 'music',
            cachedAt: DateTime.fromMillisecondsSinceEpoch(0),
            year: only.year,
            overview:
                '${only.artist} • ${only.album.isEmpty ? "Unknown album" : only.album}',
            genres: [
              if (only.genre != null && only.genre!.isNotEmpty) only.genre!,
            ],
          ),
        ],
      );
    }
    return AiReply(
      text:
          'Found ${found.length} matching track(s) in the cached music library: ${found.take(12).map((t) => '${t.title} by ${t.artist}').join('; ')}.',
      media: [for (final t in found.take(12)) _musicMatch(t)],
    );
  }

  Future<AiReply> _channels(String query, {bool explicitPlay = false}) async {
    final lookup = await _findChannelCards(query, limit: 12);
    final cards = lookup.cards;
    final failed = lookup.failed;
    if (cards.isEmpty) {
      return AiReply(
        text:
            'No matching channels were found.${failed.isEmpty ? '' : '\nCould not check: ${failed.join(', ')}.'}',
      );
    }
    if (explicitPlay) {
      final alias = _normalizedSearchAlias(query);
      final preferred = await _preferredChannelMatch(alias, cards);
      if (preferred != null) {
        return AiReply(
          text:
              'Using your saved preference for "$query": ${preferred.title}. Tap Open Live TV source to tune now.',
          media: [preferred],
        );
      }
      if (cards.length == 1) {
        return AiReply(
          text:
              'I found ${cards.first.title}. Tap Open Live TV source to tune now.',
          media: [cards.first],
        );
      }
      _lastPresentedChannelAlias = alias;
      _lastPresentedChannelMatches = cards.take(8).toList();
      return AiReply(
        text:
            'I found ${cards.length} channel matches for "$query". Say "play the first one" or tap a result.',
        media: cards.take(8).toList(),
      );
    }
    return AiReply(
      text:
          'Found ${cards.length} displayed channel match(es): ${cards.map((c) => c.title).join('; ')}. Showing at most 12.'
          '${failed.isEmpty ? '' : '\nCould not check: ${failed.join(', ')}.'}',
      media: cards,
    );
  }

  Future<AiReply> _sportsLookup({
    required String query,
    required String key,
    required DeviceConnection connection,
  }) async {
    // 1. The online schedule (via the dashboard server). A failure here must
    //    not stop Mavae from checking the user's own channels.
    Map<String, dynamic> data = const {};
    var webChecked = true;
    try {
      final sender = _sportsSend;
      final payload = <String, dynamic>{
        'query': query,
        'timeZone': _localTimeZone(),
      };
      data = sender != null
          ? await sender(payload)
          : await connection.postDevice(
              '/api/device/ai/sports',
              payload,
              expectedConnection: key,
            );
    } catch (error) {
      webChecked = false;
      debugPrint('Mavae sports web lookup failed: $error');
    }
    final summary = data['summary']?.toString().trim();
    final eventsRaw = data['events'];
    final events = eventsRaw is List
        ? eventsRaw.cast<dynamic>()
        : const <dynamic>[];
    final sourceTitles = <String>[];
    final sourceRaw = data['sources'];
    if (sourceRaw is List) {
      for (final source in sourceRaw.take(3)) {
        if (source is Map && source['title'] is String) {
          final title = (source['title'] as String).trim();
          if (title.isNotEmpty) {
            sourceTitles.add(title);
          }
        }
      }
    }
    final broadcasters = <String>[];
    final teams = <String>[];
    for (final event in events) {
      if (event is! Map) continue;
      for (final field in ['team', 'opponent']) {
        final value = event[field]?.toString().trim() ?? '';
        if (value.isNotEmpty && !teams.contains(value)) teams.add(value);
      }
      final eventBroadcasters = event['broadcasters'];
      if (eventBroadcasters is! List) continue;
      for (final broadcaster in eventBroadcasters) {
        final value = broadcaster?.toString().trim();
        if (value != null &&
            value.isNotEmpty &&
            !broadcasters.contains(value)) {
          broadcasters.add(value);
        }
      }
    }

    // 2. The user's own channels: team names in channel names (ESPN+ style
    //    event channels) and in the guide for sports channels.
    final now = DateTime.now();
    List<GameHit> gameHits = const [];
    try {
      gameHits = await _gameFinder.find(profileId, query, teams: teams);
    } catch (error) {
      debugPrint('Mavae game finder failed: $error');
    }

    // 3. Channels for the networks the schedule names (ESPN, FOX, ...).
    final matchedChannels = <AiMediaMatch>[
      for (final hit in gameHits) hit.toMatch(now),
    ];
    final seen = <String>{
      for (final match in matchedChannels) '${match.sourceId}|${match.title}',
    };
    for (final broadcaster in broadcasters.take(5)) {
      final result = await _findChannelCards(broadcaster, limit: 4);
      for (final channel in result.cards) {
        if (seen.add('${channel.sourceId}|${channel.title}')) {
          matchedChannels.add(channel);
        }
      }
    }
    if (matchedChannels.isNotEmpty) {
      _lastPresentedChannelAlias = _normalizedSearchAlias(
        broadcasters.isNotEmpty ? broadcasters.first : query,
      );
      _lastPresentedChannelMatches = matchedChannels.take(8).toList();
    }

    final answer = _gameAnswer(
      query: query,
      hits: gameHits,
      events: events,
      now: now,
    );
    final lines = <String>[];
    if (answer != null) {
      lines.add(answer.text);
    } else {
      if (summary != null && summary.isNotEmpty) {
        lines.add(summary);
      } else if (!webChecked) {
        lines.add('I couldn’t reach the online sports schedule right now.');
      }
      if (matchedChannels.isNotEmpty) {
        lines.add(
          'It should be on ${matchedChannels.take(3).map((c) => c.title).join(', ')}.',
        );
      } else {
        lines.add(
          'I couldn’t find it in your channel names or your TV guide yet. '
          'Try the team name on its own, or the network, like “ESPN”.',
        );
      }
    }
    if (sourceTitles.isNotEmpty) {
      lines.add('Sources: ${sourceTitles.join('; ')}.');
    }
    final record = answer?.record;
    return AiReply(
      text: lines.join('\n'),
      media: matchedChannels.take(8).toList(),
      proposal: record == null
          ? null
          : AiActionProposal(
              tool: recordProgramTool,
              arguments: record,
              summary:
                  'Record “${record['title']}” on ${record['channelName']}, '
                  '${_dayLabel(DateTime.parse(record['startUtc'] as String), now)} at '
                  '${MavaeGameFinder.clockLabel(DateTime.parse(record['startUtc'] as String))}. '
                  'It will appear in Recordings.',
              connectionKey: key,
              stateKey: 'dvr',
            ),
    );
  }

  // ---- Watching help: moods, continue, recommendations -------------------

  /// Mood words people say, and the genre/category words that match them.
  static const _moods = <String, List<String>>{
    'funny': ['comedy', 'comedies', 'sitcom', 'stand-up', 'standup', 'funny'],
    'comedy': ['comedy', 'comedies', 'sitcom', 'stand-up', 'standup'],
    'laugh': ['comedy', 'comedies', 'sitcom'],
    'scary': ['horror', 'thriller', 'scary'],
    'horror': ['horror', 'scary'],
    'action': ['action', 'adventure'],
    'exciting': ['action', 'adventure', 'thriller'],
    'romantic': ['romance', 'romantic', 'romcom'],
    'romance': ['romance', 'romantic', 'romcom'],
    'date night': ['romance', 'romantic', 'romcom', 'comedy'],
    'kids': ['family', 'kids', 'animation', 'animated', 'children'],
    'family': ['family', 'kids', 'animation', 'animated'],
    'cartoon': ['animation', 'animated', 'cartoon', 'kids'],
    'animated': ['animation', 'animated'],
    'documentary': ['documentary', 'documentaries', 'docuseries'],
    'true story': ['documentary', 'biography', 'true story'],
    'drama': ['drama'],
    'sad': ['drama'],
    'sci-fi': ['science fiction', 'sci-fi', 'scifi', 'sci fi'],
    'science fiction': ['science fiction', 'sci-fi', 'scifi'],
    'mystery': ['mystery', 'crime', 'detective'],
    'crime': ['crime', 'mystery', 'detective', 'thriller'],
    'thriller': ['thriller', 'suspense'],
    'christmas': ['christmas', 'holiday', 'xmas'],
    'holiday': ['holiday', 'christmas'],
    'western': ['western'],
    'war': ['war'],
    'musical': ['musical', 'music'],
    'anime': ['anime'],
  };

  static final _wantsToWatch = RegExp(
    r"\b(play|put on|watch|show me|find|recommend|suggest|i want|in the mood|give me|something|anything)\b",
  );

  /// Requests that belong to Live TV, Music or Podcasts, not Movies & Series.
  static final _notVod = RegExp(
    r'\b(channel|channels|live|song|songs|music|playlist|album|artist|podcast|radio|sleep|sound|sounds)\b',
  );

  Future<AiReply?> _moodReply(String lowered) async {
    if (!_wantsToWatch.hasMatch(lowered) || _notVod.hasMatch(lowered)) {
      return null;
    }
    final words = <String>{};
    final named = <String>[];
    for (final entry in _moods.entries) {
      if (RegExp('\\b${RegExp.escape(entry.key)}\\b').hasMatch(lowered)) {
        words.addAll(entry.value);
        named.add(entry.key);
      }
    }
    if (words.isEmpty) return null;
    final mediaType = RegExp(r'\b(show|shows|series|episode)\b').hasMatch(lowered)
        ? 'series'
        : RegExp(r'\b(movie|movies|film|films)\b').hasMatch(lowered)
        ? 'movie'
        : 'all';
    final picks = await catalog.pickForMood(
      words.toList(),
      mediaType: mediaType,
      exclude: (await _recentTitles()).toSet(),
    );
    if (picks.isEmpty) {
      return AiReply(
        text: 'I couldn’t find anything ${named.first} in your Movies & Series '
            'right now. If the library hasn’t loaded yet, open Movies & Series '
            'once and ask me again.',
      );
    }
    final first = picks.first;
    final kind = first.mediaType == 'series' ? 'show' : 'movie';
    return AiReply(
      text: 'How about ${first.title}'
          '${first.year == null ? '' : ' (${first.year})'}? It’s a '
          '${named.first == 'funny' ? 'comedy' : named.first} $kind. '
          'Press Play to start it, or pick another below.',
      media: picks,
    );
  }

  static final _continuePattern = RegExp(
    r"^\s*(?:can you\s+|please\s+)?(?:continue|resume|keep watching|finish|pick up|go back to)\b(?:\s+watching)?\s*(.*)$",
  );

  /// "Continue The Bear" / "Resume my movie" / "Keep watching".
  Future<AiReply?> _continueReply(String lowered) async {
    final match = _continuePattern.firstMatch(lowered);
    if (match == null || _notVod.hasMatch(lowered)) return null;
    final wanted = (match.group(1) ?? '')
        .replaceAll(RegExp(r'\b(the show|the movie|the series|my show|my movie|where i left off|please)\b'), '')
        .replaceAll(RegExp(r'[?.!]'), '')
        .trim();
    final recents = await HomePreferences().liveTvRecentMedia(profileId);
    if (recents.isEmpty) {
      return const AiReply(
        text: 'You haven’t started anything in Movies & Series yet, so there’s '
            'nothing to pick up. Ask me for something to watch!',
      );
    }
    final pick = wanted.isEmpty
        ? recents.first
        : recents
              .where((item) => mavaeMatchesTitle(item.title, wanted))
              .firstOrNull;
    if (pick == null) {
      return AiReply(
        text: 'I don’t see “$wanted” in what you’ve been watching. '
            'Here’s what you can pick up:',
        media: [for (final item in recents.take(6)) _recentToMatch(item)],
      );
    }
    final detail = (pick.subtitle ?? '').trim();
    return AiReply(
      text: 'Picking up ${pick.title}${detail.isEmpty ? '' : ' ($detail)'} '
          'where you left off. Press Play.',
      media: [_recentToMatch(pick)],
    );
  }

  AiMediaMatch _recentToMatch(LiveTvRecentMedia item) => AiMediaMatch(
    sourceId: item.sourceId,
    sourceName: item.sourceName ?? '',
    mediaId: item.mediaId,
    title: item.title,
    mediaType: item.mediaType,
    cachedAt: item.watchedAtUtc,
    posterUrl: item.posterUrl,
    overview: item.subtitle,
  );

  Future<List<String>> _recentTitles() async {
    try {
      final recents = await HomePreferences().liveTvRecentMedia(profileId);
      return [for (final item in recents) item.title.toLowerCase()];
    } catch (_) {
      return const [];
    }
  }

  static final _recommendPattern = RegExp(
    r"\b(recommend|suggest|what should i watch|what to watch|something (good|new) to watch|anything good|surprise me|pick something|picked for me|for you)\b",
  );

  bool _wantsRecommendation(String lowered) =>
      _recommendPattern.hasMatch(lowered);

  /// Recommendations from what this profile watched and searched for.
  Future<AiReply> _recommendReply() async {
    final picks = await recommendations();
    if (picks.isEmpty) {
      return const AiReply(
        text: 'Your Movies & Series library hasn’t loaded yet. Open Movies & '
            'Series once and ask me again, and I’ll pick something for you.',
      );
    }
    final names = picks.take(3).map((p) => p.title).join(', ');
    return AiReply(
      text: 'Based on what you’ve been watching and searching for, try $names. '
          'Press Play to start one, or browse the rest below.',
      media: picks,
    );
  }

  /// "Picked for you": also used by Search and Home.
  Future<List<AiMediaMatch>> recommendations({int limit = 10}) async {
    List<String> searches = const [];
    try {
      final prefs = await SharedPreferences.getInstance();
      searches = prefs.getStringList('search.recent.v1.$profileId') ?? const [];
    } catch (_) {}
    return catalog.recommend(
      watchedTitles: await _recentTitles(),
      searches: searches,
      limit: limit,
    );
  }

  /// Tool name for a confirmed DVR schedule proposed by Mavae.
  static const recordProgramTool = 'record_program';

  static const _weekdayNames = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday',
    'Sunday',
  ];
  static const _monthNames = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct',
    'Nov', 'Dec',
  ];

  static DateTime _day(DateTime value) {
    final local = value.toLocal();
    return DateTime(local.year, local.month, local.day);
  }

  static String _dayLabel(DateTime when, DateTime now) {
    final days = _day(when).difference(_day(now)).inDays;
    final local = when.toLocal();
    if (days == 0) return local.hour >= 17 ? 'tonight' : 'today';
    if (days == 1) return 'tomorrow (${_weekdayNames[local.weekday - 1]})';
    if (days > 1 && days < 7) return _weekdayNames[local.weekday - 1];
    return '${_weekdayNames[local.weekday - 1]}, ${_monthNames[local.month - 1]} ${local.day}';
  }

  /// The day the question asks about: 0 = today/tonight, 1 = tomorrow,
  /// 1-7 for a named weekday (days from now), null when no day was named.
  static int? _askedDayOffset(String lowered, DateTime now) {
    if (RegExp(r'\b(tonight|today|this (evening|afternoon|morning)|right now|now)\b')
        .hasMatch(lowered)) {
      return 0;
    }
    if (lowered.contains('tomorrow')) return 1;
    final today = now.toLocal().weekday;
    for (var i = 0; i < _weekdayNames.length; i++) {
      if (lowered.contains(_weekdayNames[i].toLowerCase())) {
        final diff = (i + 1 - today) % 7;
        return diff;
      }
    }
    return null;
  }

  /// Plain-language answer to "Do the Browns play tonight?" built from the
  /// user's own channels and guide (and the online schedule's start times),
  /// plus the details needed to offer a recording.
  ({String text, Map<String, dynamic>? record})? _gameAnswer({
    required String query,
    required List<GameHit> hits,
    required List<dynamic> events,
    required DateTime now,
  }) {
    if (hits.isEmpty) return null;
    final lowered = query.toLowerCase();
    final nowUtc = now.toUtc();

    // Who: the team the user named, in their words.
    final terms = MavaeGameFinder.termsFrom(query)
        .where((t) => !MavaeGameFinder.sportWords.contains(t))
        .toList();
    final teamWord = terms.isEmpty ? 'the game' : terms.first;
    final team = teamWord
        .split(' ')
        .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1))
        .join(' ');
    final plural = team.endsWith('s');
    final subject = terms.isEmpty ? 'The game' : (plural ? 'The $team' : team);
    final play = plural ? 'play' : 'plays';
    final dontPlay = plural ? 'don’t play' : 'doesn’t play';

    // Where: prefer a regular channel over a 4K one for watching/recording.
    final ordered = [...hits]
      ..sort((a, b) {
        final a4k = a.channel.title.toLowerCase().contains('4k') ? 1 : 0;
        final b4k = b.channel.title.toLowerCase().contains('4k') ? 1 : 0;
        return a4k - b4k;
      });
    final best = ordered.first;
    final matchup =
        hits.map((h) => h.matchup).whereType<String>().firstOrNull ?? 'the game';
    final channelNames = ordered.take(2).map((h) => h.channel.title).join(' or ');

    // Live right now?
    final live = ordered.where((h) => h.liveAt(nowUtc)).firstOrNull;
    if (live != null) {
      return (
        text: 'Yes — $matchup is on right now on ${live.channel.title}. '
            'Press Watch to tune in.',
        record: null,
      );
    }

    // When: the online schedule's start time, then a dated guide entry or
    // event channel, then a channel that only names a clock time.
    DateTime? start;
    for (final event in events) {
      if (event is! Map) continue;
      final parsed = DateTime.tryParse(
        event['start_time_local']?.toString() ?? '',
      );
      if (parsed != null && parsed.isAfter(nowUtc.subtract(const Duration(hours: 4)))) {
        start = parsed;
        break;
      }
    }
    final dated = hits
        .where((h) => h.eventStart != null && h.eventDated)
        .where(
          (h) => h.eventStart!.add(const Duration(hours: 4)).isAfter(nowUtc),
        )
        .toList()
      ..sort((a, b) => a.eventStart!.compareTo(b.eventStart!));
    final clockOnly = hits
        .where((h) => h.eventStart != null && !h.eventDated)
        .firstOrNull;
    if (start == null && dated.isNotEmpty) {
      start = dated.first.eventStart;
      // A channel naming the kickoff ("8:20pm") is more precise than a
      // stream window ("19:00:00"): keep the date, use the kickoff time.
      if (clockOnly != null && dated.first.program == null) {
        final kickoff = clockOnly.eventStart!.toLocal();
        final day = start!.toLocal();
        start = DateTime(day.year, day.month, day.day, kickoff.hour, kickoff.minute);
      }
    }
    if (start == null && clockOnly != null) {
      final kickoff = clockOnly.eventStart!;
      if (kickoff.isAfter(nowUtc.subtract(const Duration(hours: 3)))) {
        start = kickoff;
      }
    }

    if (start == null) {
      return (
        text: 'I found $matchup on $channelNames, but the listing doesn’t say '
            'when it starts.',
        record: null,
      );
    }

    final when = '${_dayLabel(start, now)} at ${MavaeGameFinder.clockLabel(start)}';
    final askedOffset = _askedDayOffset(lowered, now);
    final gameOffset = _day(start).difference(_day(now)).inDays;
    final String lead;
    if (askedOffset == null) {
      lead = '$subject $play $matchup $when on $channelNames.';
    } else if (askedOffset == gameOffset) {
      lead = 'Yes — ${subject.replaceFirst('The', 'the')} $play $when: '
          '$matchup on $channelNames.';
    } else {
      final askedLabel = askedOffset == 0
          ? (lowered.contains('tonight') ? 'tonight' : 'today')
          : askedOffset == 1
          ? 'tomorrow'
          : _weekdayNames[(now.toLocal().weekday - 1 + askedOffset) % 7];
      lead = 'No, ${subject.replaceFirst('The', 'the')} $dontPlay $askedLabel. '
          'Their next game is $matchup, $when, on $channelNames.';
    }

    final endUtc = best.program?.end ??
        start.add(const Duration(hours: 3, minutes: 30));
    final canRecord = endUtc.isAfter(nowUtc) &&
        best.channel.streamUrl.trim().isNotEmpty;
    final tvg = best.channel.tvgId?.trim() ?? '';
    return (
      text: canRecord ? '$lead Want me to record it?' : lead,
      record: canRecord
          ? {
              'sourceId': best.source.id,
              'channelId': tvg.isNotEmpty
                  ? 'tvg:$tvg'
                  : 'name:${best.channel.title.toLowerCase()}',
              'channelName': best.channel.title,
              'title': matchup == 'the game' ? best.channel.title : matchup,
              'startUtc': start
                  .subtract(const Duration(minutes: 5))
                  .toUtc()
                  .toIso8601String(),
              'endUtc': endUtc
                  .add(const Duration(minutes: 20))
                  .toUtc()
                  .toIso8601String(),
              'streamUrl': best.channel.streamUrl,
            }
          : null,
    );
  }

  static Future<AccountSnapshot?> _defaultBillingSnapshotLoader(
    int profileId,
  ) async {
    final controller = HouseholdBillingController();
    try {
      await controller.load();
      return controller.snapshot;
    } finally {
      controller.dispose();
    }
  }

  bool _isBillingIntent(String lowered) {
    return lowered.contains('bill') ||
        lowered.contains('invoice') ||
        lowered.contains('balance') ||
        lowered.contains('owe') ||
        lowered.contains('due');
  }

  bool _isSupportRequestIntent(String lowered) {
    return lowered.contains('request') &&
        (lowered.contains('status') ||
            lowered.contains('update') ||
            lowered.contains('added') ||
            lowered.contains('ticket'));
  }

  bool _isSportsLookupIntent(String lowered) {
    final sportsHints = [
      'game',
      'match',
      'tipoff',
      'kickoff',
      'schedule',
      'who do',
      'when do',
      'what channel',
      'sports',
      'tonight',
      'today',
      'nba',
      'nfl',
      'mlb',
      'nhl',
      'ncaa',
      'soccer',
      'football',
      'basketball',
      'baseball',
      'hockey',
    ];
    return sportsHints.any(lowered.contains) && !lowered.contains('song ');
  }

  bool _isOpenPresentedChannelIntent(String lowered) {
    return lowered.contains('open that channel') ||
        lowered.contains('open this channel') ||
        lowered.contains('play that channel');
  }

  static final _explicitHowTo = RegExp(
    r"\b(how (do|can|to|does|should)|where (do|can|is the|are the|are my|is my)|show me how|explain|teach me)\b",
  );

  AiReply? _helpReply(String text) {
    final lowered = text.toLowerCase();
    // Questions about the user's own data (bill, requests, games) go to the
    // tools that look it up, unless they are clearly asking how to do it.
    final asksForData =
        _isBillingIntent(lowered) ||
        _isSupportRequestIntent(lowered) ||
        _isSportsLookupIntent(lowered);
    if (mavaeLooksLikeHowTo(lowered) &&
        (!asksForData || _explicitHowTo.hasMatch(lowered))) {
      final found = mavaeManualLookup(lowered);
      final topic = found?.id == 'homehub' && !_homeHubEnabled() ? null : found;
      if (topic != null) {
        return AiReply(
          text: topic.answer,
          media: [
            if (topic.screen != null)
              AiMediaMatch(
                sourceId: 'app',
                sourceName: 'MILLITOP TV',
                mediaId: topic.screen!,
                title: topic.screenLabel ?? topic.title,
                mediaType: 'screen',
                cachedAt: DateTime.now(),
              ),
          ],
        );
      }
    }
    if (!(lowered.contains('how') ||
        lowered.contains('where') ||
        lowered.contains('help') ||
        lowered.startsWith('open '))) {
      return null;
    }
    if (lowered.contains('music')) {
      return AiReply(
        text:
            'Open Music from the home navigation. After it connects, you can browse artists/albums and start playback. If it says disconnected, reconnect first.',
        media: [_appAction('Music', 'music')],
      );
    }
    if (lowered.contains('guide') || lowered.contains('live tv')) {
      return AiReply(
        text:
            'Open Live TV, then open Guide to browse channels and programs. Use Guide search to filter channels even while EPG is still loading.',
        media: [_appAction('Live TV', 'channel')],
      );
    }
    if (lowered.contains('bill') || lowered.contains('invoice')) {
      return AiReply(
        text:
            'Open Account to view balance and invoices. You can also open Updates to check billing notifications.',
        media: [
          _appAction('Account', 'account'),
          _appAction('Updates', 'updates'),
        ],
      );
    }
    if (lowered.contains('request')) {
      return AiReply(
        text:
            'Open Updates to review your support requests and statuses. If there are multiple requests with similar names, I can help narrow them.',
        media: [_appAction('Updates', 'updates')],
      );
    }
    return null;
  }

  AiMediaMatch _appAction(String title, String type) {
    return AiMediaMatch(
      sourceId: 'app',
      sourceName: 'MILLITOP TV',
      mediaId: type,
      title: title,
      mediaType: type,
      cachedAt: DateTime.now(),
    );
  }

  Future<AiReply> _billingStatusReply() async {
    try {
      final snapshot = await _billingSnapshotLoader(profileId);
      if (snapshot == null) {
        return const AiReply(
          text:
              'I can’t access billing right now. Open Account and retry after it loads.',
        );
      }
      if (!snapshot.linked) {
        return const AiReply(
          text: 'This profile is not linked to a billing account yet.',
        );
      }
      if (snapshot.locked) {
        return AiReply(
          text:
              'Your billing account is locked. Open Account to unlock and view invoice details.',
          media: [_appAction('Account', 'account')],
        );
      }
      if (!snapshot.financialAvailable) {
        return AiReply(
          text:
              'Billing data is currently unavailable for this account. Open Account for status details.',
          media: [_appAction('Account', 'account')],
        );
      }
      final outstanding = snapshot.invoices
          .where((i) => _amountAsDouble(i.remaining) > 0)
          .toList();
      if (outstanding.isEmpty) {
        return AiReply(
          text: 'Your account shows no payable outstanding invoices right now.',
          media: [_appAction('Account', 'account')],
        );
      }
      final summary = outstanding
          .take(5)
          .map((i) {
            final due = i.dueDate ?? 'n/a';
            return '${i.title} — ${i.remaining} ${i.currency.toUpperCase()} due $due';
          })
          .join('; ');
      return AiReply(
        text:
            'I found ${outstanding.length} payable invoice(s): $summary. Open Account for full details.',
        media: [_appAction('Account', 'account')],
      );
    } catch (_) {
      return AiReply(
        text:
            'I could not read billing status right now. Open Account and retry.',
        media: [_appAction('Account', 'account')],
      );
    }
  }

  Future<AiReply> _supportRequestReply(String userText) async {
    final lowered = userText.toLowerCase();
    final tokenized = lowered
        .replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ')
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 3)
        .where(
          (t) => !{
            'status',
            'request',
            'added',
            'update',
            'ticket',
            'for',
            'what',
            'when',
            'where',
            'how',
            'the',
            'this',
            'that',
            'with',
            'have',
          }.contains(t),
        )
        .toSet();
    try {
      final page = await _supportRequestListLoader();
      final items = page.items.where((item) {
        if (tokenized.isEmpty) {
          return true;
        }
        final haystack = '${item.id} ${item.title} ${item.status}'
            .toLowerCase();
        return tokenized.every((token) => haystack.contains(token));
      }).toList();
      if (items.isEmpty) {
        return AiReply(
          text:
              'I did not find a matching support request in your current list.',
          media: [_appAction('Updates', 'updates')],
        );
      }
      final top = items
          .take(4)
          .map((item) {
            final updated = item.updatedAt
                .toLocal()
                .toString()
                .split('.')
                .first;
            return '#${item.id}: ${item.title} — ${item.status} (updated $updated)';
          })
          .join('; ');
      return AiReply(
        text:
            'I found ${items.length} matching request(s): $top. Open Updates for the full request timeline.',
        media: [_appAction('Updates', 'updates')],
      );
    } catch (_) {
      return AiReply(
        text:
            'I could not read support request status right now. Open Updates and retry.',
        media: [_appAction('Updates', 'updates')],
      );
    }
  }

  String? _extractExplicitMusicQuery(String text) {
    final lowered = text.toLowerCase();
    final imperative = RegExp(
      r'^\s*(?:can you\s+|please\s+)?(?:play|listen to)\b',
      caseSensitive: false,
    );
    if (!imperative.hasMatch(text) ||
        lowered.contains('channel') ||
        lowered.contains('live tv') ||
        _looksLikeSportsScheduleQuestion(lowered) ||
        lowered.contains(' tv')) {
      return null;
    }
    final match = RegExp(
      r'^\s*(?:can you\s+|please\s+)?(?:play|listen to)\s+(?:song\s+|track\s+)?(.+)$',
      caseSensitive: false,
    ).firstMatch(text);
    final cleaned = _cleanIntentQuery(match?.group(1));
    if (cleaned == null) {
      return null;
    }
    return cleaned.replaceAll(RegExp(r'\s+by\s+', caseSensitive: false), ' ');
  }

  String? _extractExplicitChannelQuery(String text) {
    final lowered = text.toLowerCase();
    final imperative = RegExp(
      r'^\s*(?:can you\s+|please\s+)?(?:play|watch|tune(?:\s+to)?|switch(?:\s+to)?|open|put on)\b',
      caseSensitive: false,
    );
    if (!imperative.hasMatch(text)) {
      return null;
    }
    final match = RegExp(
      r'^\s*(?:can you\s+|please\s+)?(?:play|watch|tune(?:\s+to)?|switch(?:\s+to)?|open|put on)\s+(?:the\s+)?(?:channel\s+)?(.+)$',
      caseSensitive: false,
    ).firstMatch(text);
    final candidate = _cleanIntentQuery(match?.group(1));
    if (candidate == null) {
      return null;
    }
    final loweredCandidate = candidate.toLowerCase();
    if (lowered.contains('song ') ||
        lowered.contains('track ') ||
        lowered.contains('artist ') ||
        lowered.contains('album ') ||
        loweredCandidate.contains(' by ')) {
      return null;
    }
    return candidate;
  }

  bool _looksLikeSportsScheduleQuestion(String lowered) {
    return (lowered.contains('play today') ||
            lowered.contains('play tonight') ||
            lowered.contains('game today') ||
            lowered.contains('game tonight') ||
            lowered.contains('schedule') ||
            lowered.contains('kickoff') ||
            lowered.contains('tipoff') ||
            lowered.contains('what time')) &&
        (lowered.contains('does ') ||
            lowered.contains('do ') ||
            lowered.contains('?'));
  }

  String? _cleanIntentQuery(String? input) {
    if (input == null) {
      return null;
    }
    final cleaned = input.trim().replaceAll(RegExp(r'[?.!]+$'), '');
    return cleaned.isEmpty ? null : cleaned;
  }

  bool _wantsResetChannelPreference(String lowered) {
    return lowered.contains('reset') &&
        lowered.contains('channel') &&
        lowered.contains('preference');
  }

  Future<AiReply?> _resolveOrdinalSelection(List<AiMessage> history) async {
    final text = history.last.text.toLowerCase();
    final rank = _ordinalRank(text);
    if (rank == null || _lastPresentedChannelMatches.isEmpty) {
      return null;
    }
    if (rank < 1 || rank > _lastPresentedChannelMatches.length) {
      return AiReply(
        text:
            'I only have ${_lastPresentedChannelMatches.length} channel option(s) from your last search. Please pick one of those.',
        media: _lastPresentedChannelMatches,
      );
    }
    final chosen = _lastPresentedChannelMatches[rank - 1];
    if (_lastPresentedChannelAlias != null) {
      await _recordChannelPreference(_lastPresentedChannelAlias!, chosen);
    }
    return AiReply(
      text: 'Got it. Tap Open Live TV source to tune ${chosen.title}.',
      media: [chosen],
    );
  }

  int? _ordinalRank(String text) {
    if (text.contains('first') || text.contains('1st')) return 1;
    if (text.contains('second') || text.contains('2nd')) return 2;
    if (text.contains('third') || text.contains('3rd')) return 3;
    if (text.contains('fourth') || text.contains('4th')) return 4;
    return null;
  }

  String _normalizedSearchAlias(String query) {
    return query
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  String _localTimeZone() {
    final zone = DateTime.now().timeZoneName.trim();
    return zone.isEmpty ? 'UTC' : zone;
  }

  Future<_ChannelLookupOutcome> _findChannelCards(
    String query, {
    required int limit,
  }) async {
    final sources = await _liveTvSourcesLoader(profileId);
    final cards = <AiMediaMatch>[];
    final scores = <AiMediaMatch, int>{};
    final failed = <String>[];
    for (final source in sources) {
      if (AdultContent.isAdultLabel(source.name)) {
        continue;
      }
      try {
        final list = await _liveTvPlaylistLoader(
          source,
        ).timeout(const Duration(seconds: 15));
        for (final channel in list.channels) {
          if (AdultContent.isAdultLabel(channel.group) ||
              AdultContent.isAdultTitle(channel.title)) {
            continue;
          }
          // The channel's own name first; its group only as a fallback.
          final score = max(
            mavaeChannelScore(channel.title, query),
            mavaeMatchesTitle('${channel.title} ${channel.group ?? ''}', query)
                ? 60
                : 0,
          );
          if (score < 60) {
            continue;
          }
          if (cards.length < limit * 4) {
            final channelId = channel.tvgId?.trim().isNotEmpty == true
                ? 'tvg:${channel.tvgId!.trim()}'
                : 'name:${channel.title.toLowerCase()}';
            cards.add(
              AiMediaMatch(
                sourceId: source.id,
                sourceName: source.name,
                mediaId: channelId,
                title: channel.title,
                mediaType: 'channel',
                cachedAt: DateTime.now(),
                posterUrl: channel.logo,
                overview: channel.group,
              ),
            );
            scores[cards.last] = score;
          }
        }
      } catch (_) {
        failed.add(source.name);
      }
    }
    // Best names first: "Food Network" before "Food Network Canada" etc.
    final ranked = [...cards]
      ..sort((a, b) {
        final byScore = (scores[b] ?? 0).compareTo(scores[a] ?? 0);
        return byScore != 0 ? byScore : a.title.length.compareTo(b.title.length);
      });
    return _ChannelLookupOutcome(cards: ranked.take(limit).toList(), failed: failed);
  }

  Future<Map<String, dynamic>> _loadChannelPreferenceStore() async {
    final state = await HomePreferences().liveTvUiState(profileId);
    final raw = state['mavaeChannelPreferences'];
    if (raw is Map<String, dynamic>) {
      return raw;
    }
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    return <String, dynamic>{};
  }

  Future<void> _saveChannelPreferenceStore(Map<String, dynamic> prefs) async {
    final state = await HomePreferences().liveTvUiState(profileId);
    state['mavaeChannelPreferences'] = prefs;
    await HomePreferences().saveLiveTvUiState(profileId, state);
  }

  Future<void> _clearChannelPreferences() async {
    await _saveChannelPreferenceStore(<String, dynamic>{});
  }

  Future<void> _recordChannelPreference(
    String alias,
    AiMediaMatch chosen,
  ) async {
    final prefs = await _loadChannelPreferenceStore();
    final aliasMap = (prefs[alias] is Map)
        ? Map<String, dynamic>.from(prefs[alias] as Map)
        : <String, dynamic>{};
    final key = '${chosen.sourceId}|${chosen.mediaId}';
    final current = (aliasMap[key] as num?)?.toInt() ?? 0;
    aliasMap[key] = current + 1;
    prefs[alias] = aliasMap;
    await _saveChannelPreferenceStore(prefs);
  }

  Future<AiMediaMatch?> _preferredChannelMatch(
    String alias,
    List<AiMediaMatch> matches,
  ) async {
    final prefs = await _loadChannelPreferenceStore();
    final aliasMapRaw = prefs[alias];
    if (aliasMapRaw is! Map) {
      return null;
    }
    final aliasMap = Map<String, dynamic>.from(aliasMapRaw);
    AiMediaMatch? best;
    var bestVotes = 0;
    for (final match in matches) {
      final key = '${match.sourceId}|${match.mediaId}';
      final votes = (aliasMap[key] as num?)?.toInt() ?? 0;
      if (votes > bestVotes) {
        bestVotes = votes;
        best = match;
      }
    }
    return bestVotes >= 2 ? best : null;
  }

  double _amountAsDouble(String amount) {
    final normalized = amount.replaceAll(RegExp(r'[^0-9.\-]'), '');
    return double.tryParse(normalized) ?? 0;
  }

  String _stateKey() {
    final timer = SleepMode.instance;
    final sounds = SleepSoundsController.instance;
    return jsonEncode([
      timer.deadline?.toIso8601String(),
      timer.applying,
      sounds.activeProfileId,
      sounds.state.name,
      sounds.backend.name,
      sounds.soundEnabled,
      sounds.perSoundVolume,
      sounds.volume,
      sounds.selectedPreset,
    ]);
  }

  String _sleepStatus() {
    final timer = SleepMode.instance;
    final sounds = SleepSoundsController.instance;
    final timerText = timer.deadline == null
        ? 'No viewing timer is active.'
        : 'Viewing timer deadline: ${timer.deadline!.toLocal()}. About ${timer.remaining.inMinutes} minutes remain.';
    if (sounds.activeProfileId != null && sounds.activeProfileId != profileId) {
      return '$timerText\nSleep audio belongs to another profile; its mix is not shown.';
    }
    return '$timerText\nSleep sounds: ${sounds.state.name}. Viewing timer expiry leaves sleep sounds unchanged.';
  }

  Future<AiReply> _preview(
    String tool,
    Map<String, dynamic> args,
    String key,
  ) async {
    if (MavaeDrive.isPreview(tool)) {
      return _drive.preview(tool, args, key, _stateKey());
    }
    final sounds = SleepSoundsController.instance;
    if (tool == 'preview_sleep_sounds' || tool == 'preview_sound_layer') {
      if (sounds.running && sounds.activeProfileId != profileId) {
        return const AiReply(
          text:
              'Sleep sounds are active for another profile. Open Sleep Sounds to change the active session.',
        );
      }
      if (!sounds.running) {
        await sounds.loadPreferences(profileId);
      }
    }

    final summary = switch (tool) {
      'preview_sleep_timer' =>
        '${args['operation'] == 'start' ? 'Start/replace the viewing timer with' : 'Extend the active viewing timer by'} ${args['minutes']} minutes. At expiry, end app-owned viewing and request displays off; leave sleep sounds unchanged.',
      'preview_cancel_sleep_timer' =>
        'Cancel the current viewing timer. Leave sleep sounds unchanged.',
      'preview_sleep_sounds' =>
        '${args['operation']} sleep sounds for the current profile. Start uses the currently configured mix.',
      'preview_sound_layer' =>
        'Set ${args['soundId']} ${args['enabled'] == true ? 'enabled' : 'disabled'} at ${args['volume']}%. This changes the current mix; it does not create a future schedule.',
      _ => throw const FormatException('Unsupported action.'),
    };
    final mix = tool == 'preview_sleep_sounds' && args['operation'] == 'start'
        ? '\nEnabled mix: ${sounds.soundEnabled.entries.where((e) => e.value).map((e) => '${e.key} ${sounds.perSoundVolume[e.key]}%').join(', ')}. Master ${sounds.volume}%.'
        : '';
    return AiReply(
      text: 'Review the requested action below. Nothing has changed yet.',
      proposal: AiActionProposal(
        tool: tool,
        arguments: args,
        summary: summary + mix,
        connectionKey: key,
        stateKey: _stateKey(),
      ),
    );
  }

  Future<String> executeConfirmed(AiActionProposal proposal) async {
    if (proposal.tool == recordProgramTool) {
      return _executeRecording(proposal);
    }
    if (proposal.tool == inviteMemberTool) {
      return _executeInvite(proposal);
    }
    if (MavaeDrive.isPreview(proposal.tool)) {
      return _drive.executeConfirmed(proposal);
    }
    if (_executing ||
        _consumed.contains(proposal) ||
        DateTime.now().difference(proposal.createdAt) >
            const Duration(minutes: 5) ||
        DeviceConnection.instance.connectionKey != proposal.connectionKey ||
        _stateKey() != proposal.stateKey) {
      throw StateError(
        'Action expired, changed, or was already applied. Ask again.',
      );
    }
    validatePlan({
      'kind': 'tool',
      'message': 'Validated action preview',
      'tool': proposal.tool,
      'arguments': proposal.arguments,
    });
    _executing = true;
    _consumed.add(proposal);
    try {
      final args = proposal.arguments;
      final timer = SleepMode.instance;
      final sounds = SleepSoundsController.instance;
      if (timer.applying) {
        throw StateError('Viewing timer is finishing. Retry afterward.');
      }
      switch (proposal.tool) {
        case 'preview_sleep_timer':
          final minutes = args['minutes'] as int;
          if (args['operation'] == 'start') {
            await timer.startTimer(minutes);
          } else {
            if (timer.deadline == null) {
              throw StateError('No active timer to extend.');
            }
            timer.extend(minutes);
          }
          if (timer.deadline == null) {
            throw StateError('Timer did not become active.');
          }
          return 'Viewing timer deadline: ${timer.deadline!.toLocal()}. Sleep sounds are unchanged.';
        case 'preview_cancel_sleep_timer':
          timer.cancelTimer();
          if (timer.deadline != null) {
            throw StateError('Timer was not cancelled.');
          }
          return 'Viewing timer cancelled. Sleep sounds are unchanged.';
        case 'preview_sleep_sounds':
        case 'preview_sound_layer':
          if (sounds.activeProfileId != null &&
              sounds.activeProfileId != profileId &&
              sounds.running) {
            throw StateError(
              'Sleep sounds belong to another profile. Change them from Sleep Sounds first.',
            );
          }
          if (!sounds.running) {
            await sounds.loadPreferences(profileId);
          }
          if (sounds.backend != SleepSoundsBackend.embeddedWebView) {
            throw StateError(
              'Mavae controls embedded sleep sounds only. Select in-app playback in Sleep Sounds.',
            );
          }
          if (proposal.tool == 'preview_sound_layer') {
            if (sounds.running && !sounds.capabilities.supportsPerSoundVolume) {
              throw StateError(
                'This backend cannot control individual layers.',
              );
            }
            await sounds.setPerSoundVolume(
              args['soundId'] as String,
              (args['volume'] as int).toDouble(),
            );
            await sounds.setSoundEnabled(
              args['soundId'] as String,
              args['enabled'] as bool,
            );
            return sounds.running
                ? 'Mix change submitted to the sleep-sounds controller. Check the mixer for playback state.'
                : 'Current mix updated; sounds are not playing. This candidate does not persist mix changes across restarts.';
          }
          switch (args['operation']) {
            case 'start':
              if (sounds.running) {
                throw StateError('Sleep sounds are already active.');
              }
              await sounds.play(
                profileId: profileId,
                url: 'https://sleep.millitop.net',
              );
              break;
            case 'stop':
              await sounds.stop();
              break;
            case 'pause':
              await sounds.pause();
              break;
            case 'resume':
              await sounds.resume();
              break;
          }
          if (sounds.state == SleepSoundsState.error ||
              sounds.error.isNotEmpty) {
            throw StateError(
              'Sleep-sounds controller reported an error. Open the mixer.',
            );
          }
          return 'Sleep-sounds controller state: ${sounds.state.name}.';
        default:
          throw StateError('Unsupported action.');
      }
    } finally {
      _executing = false;
    }
  }
}
