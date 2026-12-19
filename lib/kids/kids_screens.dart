import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../screens/live_tv_media_screen.dart';
import '../screens/live_tv_screen.dart' show editProfileSources;
import '../services/home_preferences.dart';
import '../services/live_tv_playlist.dart';
import '../services/profile_sync.dart';
import 'kids_library.dart';
import 'kids_logic.dart';
import 'kids_metadata.dart';
import 'kids_store.dart';

/// Builds a destination behind a parent toggle, for the grown-up library
/// profile the Kids profile borrows its sources from.
typedef KidsExtraBuilder = Widget Function(
  BuildContext context,
  int sourceProfileId,
);

const _cream = Color(0xFFFFF4E3);
const _navy = Color(0xFF1B2A49);
const _slate = Color(0xFF4A5875);
const _yellow = Color(0xFFFFC83D);
const _green = Color(0xFF2FA574);
const _kidColors = [Color(0xFFFF8E7B), Color(0xFF5BBFF5)];
const _tileColors = [
  Color(0xFFFFC83D),
  Color(0xFFA9D8F7),
  Color(0xFFFFB98A),
  Color(0xFF80E0B8),
  Color(0xFFC3B3FF),
  Color(0xFFFF8E7B),
];

Color _tileColor(String title) {
  var hash = 0;
  for (final unit in title.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return _tileColors[hash % _tileColors.length];
}

TextStyle _heading(double size) => TextStyle(
  fontSize: size,
  fontWeight: FontWeight.w800,
  color: _navy,
  height: 1.1,
);

/// The Kids experience for the shared Kids profile: its own home, turn taking,
/// parent settings, and nothing else of the app.
class KidsHome extends StatefulWidget {
  const KidsHome({
    super.key,
    required this.profileId,
    required this.sourceProfileId,
    this.donorProfileIds = const [],
    required this.onLeave,
    this.sourceChoices = const {},
    this.extras = const {},
    this.store,
    this.now,
  });

  /// The Kids profile itself.
  final int profileId;

  /// The grown-up profile whose movie and show sources feed the shelves.
  final int sourceProfileId;

  /// Other household profiles whose sources are copied the first time, when
  /// the Kids profile has none of its own.
  final List<int> donorProfileIds;

  /// Return to "Who is watching?".
  final VoidCallback onLeave;

  /// Profiles a parent can pick as the library source (id -> name).
  final Map<int, String> sourceChoices;

  /// Optional destinations behind the parent toggles: `liveTv`, `youtube`,
  /// `podcasts`. A toggle with no destination is not shown.
  final Map<String, KidsExtraBuilder> extras;

  final KidsStore? store;
  final DateTime Function()? now;

  @override
  State<KidsHome> createState() => _KidsHomeState();
}

class _KidsHomeState extends State<KidsHome> {
  late final KidsStore _store = widget.store ?? KidsStore();
  final Random _random = Random();
  KidsConfig _config = const KidsConfig();
  KidsTurn _turn = KidsTurn.start(const KidsConfig());
  KidsWatchBreak _break = const KidsWatchBreak();
  List<KidsTitle> _all = const [];
  List<KidsTitle> _allowedList = const [];
  final KidsMetadata _meta = KidsMetadata();
  String _tmdbKey = '';

  /// TMDB did not answer a single lookup (bad key or no internet): the
  /// age check falls back to the category labels instead of hiding everything.
  bool _tmdbDown = false;
  int _enrichRun = 0;
  int _pending = 0;
  Set<String> _favoriteKeys = {};
  late int _sourceProfileId = widget.profileId;
  List<(String, LiveTvMediaItem)> _raw = const [];
  bool _settingUp = false;
  bool _loading = true;
  bool _bedtime = false;
  String _tab = 'home';
  bool _parentSearch = false;
  Timer? _parentSearchTimer;
  List<KidsTitle> _everything = const [];
  Timer? _clock;
  KidsQueue _queue = const KidsQueue();
  final TextEditingController _searchText = TextEditingController();
  String _query = '';
  String? _letter;

  DateTime get _now => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _clock = Timer.periodic(
      const Duration(minutes: 1),
      (_) => _checkBedtime(),
    );
  }

  @override
  void dispose() {
    _enrichRun++;
    _meta.close();
    _clock?.cancel();
    _parentSearchTimer?.cancel();
    _searchText.dispose();
    super.dispose();
  }

  void _checkBedtime() {
    final value = _config.hideAfterBedtime && KidsConfig.isBedtime(_now);
    if (value != _bedtime && mounted) setState(() => _bedtime = value);
  }

  Future<void> _load() async {
    final config = await _store.config();
    final turn = await _store.turn(config);
    if (!mounted) return;
    setState(() {
      _config = config;
      _turn = turn;
    });
    _checkBedtime();
    unawaited(_loadTitles());
  }

  /// Loads the library: the Kids profile's own, set up on first use. Nothing
  /// has to be opened on a grown-up profile first.
  Future<void> _loadTitles() async {
    final prefs = HomePreferences();
    final favorites = <String>{};
    var libraryId = widget.profileId;
    var raw = <(String, LiveTvMediaItem)>[];
    try {
      // With sources of its own the Kids profile never reads a grown-up's.
      final own = _config.ownSources;
      final ids = own
          ? [widget.profileId]
          : [widget.profileId, ...widget.donorProfileIds];
      final sourcesBefore = (await prefs.liveTvSources(widget.profileId)).length;
      final keyBefore = (await prefs.tmdbApiKey(widget.profileId)).trim();
      await KidsLibrary.ensureSources(
        widget.profileId,
        widget.donorProfileIds,
        ownSources: own,
      );
      await KidsLibrary.ensureTmdbKey(
        widget.profileId,
        widget.donorProfileIds,
      ).timeout(const Duration(seconds: 15), onTimeout: () {});
      // What the Kids profile borrowed travels with it from now on.
      if ((await prefs.liveTvSources(widget.profileId)).length !=
              sourcesBefore ||
          (await prefs.tmdbApiKey(widget.profileId)).trim() != keyBefore) {
        ProfileSync.schedulePush(widget.profileId);
      }
      var catalog = await KidsLibrary.read(ids);
      if (catalog.entries.isEmpty) {
        // Nothing saved anywhere yet: let the Kids profile load its own.
        if (mounted) setState(() => _settingUp = true);
        await KidsLibrary.warm(widget.profileId);
        catalog = await KidsLibrary.read(ids);
      }
      libraryId = catalog.profileId;
      raw = catalog.entries;
      for (final fav in await prefs.liveTvFavorites(libraryId)) {
        favorites.add(fav.key);
      }
    } catch (_) {
      // An unreadable library shows the empty state rather than crashing.
    }
    await _meta.load();
    var tmdbKey = (await prefs.tmdbApiKey(widget.profileId)).trim();
    if (tmdbKey.isEmpty) tmdbKey = (await prefs.tmdbApiKey(libraryId)).trim();
    if (!mounted) return;
    setState(() {
      _sourceProfileId = libraryId;
      _raw = raw;
      _tmdbKey = tmdbKey;
      _favoriteKeys = favorites;
    });
    await _refilter();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _settingUp = false;
    });
    unawaited(_enrich());
  }

  /// Applies the label rules to the whole catalog away from the screen's
  /// thread (a catalog can hold tens of thousands of titles).
  Future<void> _refilter() async {
    final raw = _raw;
    final keep = await kidsPrefilterAsync([for (final e in raw) e.$2], _config);
    var indices = keep;
    if (_config.exceptions.isNotEmpty) {
      // Titles a parent allowed on purpose stay, whatever the rules say.
      final extra = <int>{...keep};
      for (var i = 0; i < raw.length; i++) {
        final t = KidsTitle(sourceId: raw[i].$1, item: raw[i].$2);
        if (KidsPicker.excepted(_config, t)) extra.add(i);
      }
      indices = extra.toList()..sort();
    }
    if (!mounted) return;
    setState(() {
      _all = [
        for (final i in indices)
          _decorate(KidsTitle(sourceId: raw[i].$1, item: raw[i].$2)),
      ];
      _recompute();
    });
  }

  KidsTitle _decorate(KidsTitle t) {
    final meta = _meta.peek(t);
    if (meta == null) return _meta.known(t) ? t.withMeta(checked: true) : t;
    return t.withMeta(
      level: meta.level,
      posterUrl: meta.posterUrl,
      checked: true,
    );
  }

  /// With a TMDB key, a title is shown only once its age rating is known, so
  /// nothing unrated slips onto a shelf while the lookups are still running.
  bool get _requireVerified =>
      _tmdbKey.isNotEmpty &&
      !_tmdbDown &&
      (_config.hideUntagged || _config.familyOnly);

  void _recompute() {
    _allowedList = KidsPicker.allowed(
      _all,
      _config,
      requireVerified: _requireVerified,
    );
  }

  void _applyMeta() {
    if (!mounted) return;
    setState(() {
      _all = [for (final t in _all) _decorate(t)];
      _recompute();
    });
  }

  /// Looks up posters and US age ratings on TMDB (four at a time), saving
  /// each answer on the device so the next visit is instant.
  Future<void> _enrich() async {
    final key = _tmdbKey;
    if (key.isEmpty) return;
    final run = ++_enrichRun;
    final movies = <KidsTitle>[];
    final shows = <KidsTitle>[];
    for (final t in _all) {
      if (_meta.known(t)) continue;
      if (!(t.isSeries ? _config.showShows : _config.showMovies)) continue;
      if (!KidsRules.allows(t.item, _config, knownLevel: t.level) &&
          !KidsPicker.excepted(_config, t)) {
        continue;
      }
      (t.isSeries ? shows : movies).add(t);
    }
    final queue = <KidsTitle>[];
    for (var i = 0; i < max(movies.length, shows.length) && queue.length < 600;
        i++) {
      if (i < movies.length) queue.add(movies[i]);
      if (i < shows.length) queue.add(shows[i]);
    }
    if (queue.isEmpty) return;
    if (mounted) setState(() => _pending = queue.length);
    var next = 0;
    var answered = 0;
    var failed = 0;
    var sinceUpdate = 0;
    var lastApply = DateTime.now();
    Future<void> worker() async {
      while (mounted && run == _enrichRun) {
        final i = next++;
        if (i >= queue.length) break;
        final result = await _meta.resolve(queue[i], key);
        if (result == null) {
          failed++;
        } else {
          answered++;
        }
        if (answered == 0 && failed >= 8) break;
        if (mounted && run == _enrichRun) _pending = max(0, _pending - 1);
        sinceUpdate++;
        final now = DateTime.now();
        if (sinceUpdate >= 40 ||
            now.difference(lastApply) > const Duration(seconds: 3)) {
          sinceUpdate = 0;
          lastApply = now;
          _applyMeta();
        }
      }
    }

    await Future.wait([for (var w = 0; w < 4; w++) worker()]);
    await _meta.flush();
    if (mounted && run == _enrichRun) {
      _pending = 0;
      final down = answered == 0 && failed > 0;
      if (down != _tmdbDown) {
        setState(() {
          _tmdbDown = down;
          _recompute();
        });
      }
      _applyMeta();
    }
  }

  List<KidsTitle> get _allowed => _allowedList;
  List<KidsTitle> get _movies => [
    for (final t in _allowed)
      if (!t.isSeries) t,
  ];
  List<KidsTitle> get _shows => [
    for (final t in _allowed)
      if (t.isSeries) t,
  ];

  Future<void> _saveConfig(KidsConfig next) async {
    final namesChanged = next.names.join() != _turn.names.join();
    final rulesChanged =
        next.maxRating != _config.maxRating ||
        next.familyOnly != _config.familyOnly ||
        next.hideUntagged != _config.hideUntagged;
    setState(() {
      _config = next;
      if (namesChanged) _turn = _turn.withNames(next.names);
      _recompute();
    });
    if (rulesChanged) await _refilter();
    unawaited(_enrich());
    await _store.saveConfig(next);
    if (namesChanged) await _store.saveTurn(_turn);
    _checkBedtime();
  }

  Future<bool> _askParent([String title = 'Parent PIN']) async {
    if (!_config.hasPin) {
      final pin = await showKidsPinSetup(context);
      if (pin == null || !mounted) return false;
      await _saveConfig(KidsPin.set(_config, pin));
      return true;
    }
    return showKidsPinCheck(context, _config, title: title);
  }

  Future<void> _openParentSettings() async {
    if (!await _askParent()) return;
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => KidsParentSettings(
          config: _config,
          sourceProfileId: _sourceProfileId,
          sourceChoices: const {},
          availableExtras: widget.extras.keys.toSet(),
          onChanged: _saveConfig,
          onSourceChanged: (_) async {},
          tmdbKey: _tmdbKey,
          tmdbDown: _tmdbDown,
          onTmdbKey: (key) async {
            await HomePreferences().setTmdbApiKey(widget.profileId, key);
            if (!mounted) return;
            setState(() => _tmdbKey = key.trim());
            unawaited(_enrich());
          },
          onLeave: widget.onLeave,
          onManageSources: _manageSources,
        ),
      ),
    );
  }

  /// A parent turns on a search over the whole catalog, to find a title the
  /// age rules block and allow it on purpose.
  Future<void> _startParentSearch() async {
    if (!await _askParent('Parent PIN to search everything')) return;
    if (!mounted) return;
    _parentSearchTimer?.cancel();
    setState(() {
      _everything = [
        for (final e in _raw)
          if (!KidsPicker.isAdult(KidsTitle(sourceId: e.$1, item: e.$2)))
            _decorate(KidsTitle(sourceId: e.$1, item: e.$2)),
      ];
      _parentSearch = true;
    });
    _parentSearchTimer = Timer(const Duration(minutes: 5), () {
      if (mounted) setState(() => _parentSearch = false);
    });
  }

  /// In parent search, tapping a title allows it (or takes it off the allowed
  /// list), instead of playing it.
  Future<void> _offerException(KidsTitle title) async {
    final allowedNow = _config.exceptions.containsKey(title.key);
    final blocked = !KidsRules.allows(
      title.item,
      _config,
      knownLevel: title.level,
    );
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          allowedNow
              ? 'Take "${title.title}" off the allowed list?'
              : 'Allow "${title.title}"?',
        ),
        content: Text(
          allowedNow
              ? '${_config.title} can watch it now. Removing it puts the age '
                    'rules back on it.'
              : blocked
              ? 'The age rules block this for ${_config.title}. Allowing it '
                    'adds it to their exceptions. You can take it off again '
                    'in parent settings.'
              : 'It is already available to ${_config.title}. Allowing it '
                    'keeps it available if you change the age rules later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(allowedNow ? 'Take off' : 'Allow'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    final next = Map<String, String>.of(_config.exceptions);
    if (allowedNow) {
      next.remove(title.key);
    } else {
      if (next.length >= kidsMaxExceptions) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('The allowed list is full.')),
        );
        return;
      }
      next[title.key] = title.title;
    }
    await _saveConfig(_config.copyWith(exceptions: next));
    await _refilter();
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(allowedNow ? 'Taken off the list.' : 'Allowed.')),
    );
  }

  /// Gives the Kids profile sources of its own (the first time this drops the
  /// copy of a grown-up's login) and opens the editor for them. Returns true
  /// when the profile now uses its own sources.
  Future<bool> _manageSources() async {
    if (!_config.ownSources) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Give ${_config.title} their own sources?'),
          content: const Text(
            'The copy of a grown-up profile\'s sources is taken out of this '
            'Kids profile, and you add the ones they should use. Your own '
            'profile is not changed.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      if (go != true || !mounted) return false;
      await HomePreferences().saveLiveTvSources(widget.profileId, const []);
      await _saveConfig(_config.copyWith(ownSources: true));
    }
    if (!mounted) return true;
    await editProfileSources(context, widget.profileId);
    ProfileSync.schedulePush(widget.profileId, delay: Duration.zero);
    if (mounted) unawaited(_loadTitles());
    return true;
  }

  Future<void> _tryLeave() async {
    if (_config.pinToLeave) {
      if (!await _askParent('Parent PIN to leave Kids')) return;
    }
    widget.onLeave();
  }

  /// Counts [title] as the current child's pick and passes the turn on.
  void _recordPick(KidsTitle title) {
    final next = _turn.recordPick(
      title,
      alternate: _config.alternate,
      now: _now,
    );
    setState(() => _turn = next);
    unawaited(_store.saveTurn(next));
  }

  /// A child picked [title] to watch now. Anything already in the queue
  /// plays after it.
  Future<void> _play(KidsTitle title) async {
    _recordPick(title);
    await _playThrough(title);
  }

  /// Plays [first], then each queued title in turn, with a short
  /// "Up next" pause between them.
  Future<void> _playThrough(KidsTitle first) async {
    var current = first;
    while (true) {
      await _launch(current);
      if (!mounted) return;
      final (state, ask) = _break.finished(isSeries: current.isSeries);
      _break = state;
      if (ask && _config.askParentAfter) await _breakTime();
      if (!mounted) return;
      final (entry, rest) = _queue.takeNext();
      if (entry == null) return;
      final go = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _UpNextDialog(entry: entry),
      );
      if (go != true || !mounted) return;
      setState(() => _queue = rest);
      current = entry.title;
    }
  }

  /// Opens the player for [title]. The player closes straight back to Kids.
  Future<void> _launch(KidsTitle title) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => LiveTvMediaScreen(
          profileId: _sourceProfileId,
          initialSourceId: title.sourceId,
          initialMediaType: title.mediaType,
          initialMediaId: title.id,
          autoResume: true,
          kidsMode: true,
        ),
      ),
    );
  }

  /// Tapping a poster: play it now, or line it up for after this one.
  Future<void> _openTitle(KidsTitle title) async {
    final answer = await showDialog<String>(
      context: context,
      builder: (_) => _TitleDialog(
        title: title,
        who: _turn.currentName,
        queued: _queue.contains(title),
      ),
    );
    if (!mounted || answer == null) return;
    switch (answer) {
      case 'play':
        await _play(title);
      case 'next':
        _enqueue(title, next: true);
      case 'later':
        _enqueue(title);
    }
  }

  /// Adds [title] to the queue as the current child's pick, which also hands
  /// the turn to the other child, so both can line something up.
  void _enqueue(KidsTitle title, {bool next = false}) {
    final who = _turn.currentName;
    _recordPick(title);
    setState(() => _queue = _queue.add(title, who, next: next));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            next
                ? '${title.title} plays next'
                : '${title.title} added to Up next',
            style: const TextStyle(fontSize: 18),
          ),
        ),
      );
  }

  /// Plays the queue from the top.
  Future<void> _playQueue() async {
    final (entry, rest) = _queue.takeNext();
    if (entry == null) return;
    setState(() => _queue = rest);
    await _playThrough(entry.title);
  }

  /// Lines up a random mix of allowed titles and starts playing.
  Future<void> _shuffleAll() async {
    final pool = _allowed;
    if (pool.isEmpty) return;
    final mix = KidsPicker.shuffled(pool, _turn.picks, _random);
    if (mix.isEmpty) return;
    final who = _turn.currentName;
    setState(() {
      _queue = KidsQueue([for (final t in mix.skip(1)) KidsQueueEntry(t, who)]);
    });
    await _playThrough(mix.first);
  }

  /// The grown-up check after a movie or two episodes. Kids cannot dismiss it.
  Future<void> _breakTime() async {
    while (true) {
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => PopScope(
          canPop: false,
          child: AlertDialog(
            backgroundColor: _cream,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(28),
            ),
            title: Text('Time for a break', style: _heading(30)),
            content: Text(
              'Ask a grown-up if you can watch more.',
              style: const TextStyle(fontSize: 20, color: _slate),
            ),
            actions: [
              FilledButton(
                autofocus: true,
                style: FilledButton.styleFrom(
                  backgroundColor: _yellow,
                  foregroundColor: _navy,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 16,
                  ),
                ),
                onPressed: () => Navigator.pop(context, true),
                child: const Text(
                  'A grown-up says yes',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
      );
      if (ok != true) continue;
      if (!mounted) return;
      if (!_config.hasPin) return;
      if (await showKidsPinCheck(context, _config, title: 'Parent PIN')) {
        return;
      }
    }
  }

  Future<void> _pickForUs() async {
    final pool = KidsPicker.pool(
      _allowed,
      _config.autoSource,
      favoriteKeys: _favoriteKeys,
    );
    var chosen = KidsPicker.choose(pool, _turn.picks, _random);
    while (chosen != null && mounted) {
      final answer = await showDialog<String>(
        context: context,
        builder: (_) => _PickReveal(title: chosen!, who: _turn.currentName),
      );
      if (answer == 'play') {
        await _play(chosen);
        return;
      }
      if (answer != 'again') return;
      chosen = KidsPicker.choose(pool, _turn.picks, _random);
    }
  }

  Future<void> _openTurnScreen() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => KidsTurnScreen(
          turn: _turn,
          titles: _allowed,
          onSwap: () async {
            final next = _turn.swap();
            setState(() => _turn = next);
            await _store.saveTurn(next);
            return next;
          },
          onPlay: _play,
          onPickForUs: _pickForUs,
          currentTurn: () => _turn,
        ),
      ),
    );
  }

  void _openExtra(String key) {
    final builder = widget.extras[key];
    if (builder == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (context) => builder(context, _sourceProfileId)),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_bedtime) {
      return _BedtimeCover(
        onUnlock: () async {
          if (await _askParent()) {
            // A parent unlocked it: the cover stays off until the next check.
            setState(() => _bedtime = false);
          }
        },
        onLeave: widget.onLeave,
      );
    }
    final tabs = <(String, String)>[
      ('home', 'Home'),
      if (_config.showMovies) ('movies', 'Movies'),
      if (_config.showShows) ('shows', 'Shows'),
      ('search', 'Search'),
      ('queue', _queue.isEmpty ? 'Up next' : 'Up next (${_queue.length})'),
      if (_config.showLiveTv && widget.extras.containsKey('liveTv'))
        ('liveTv', 'Live TV'),
      if (_config.showYoutube && widget.extras.containsKey('youtube'))
        ('youtube', 'YouTube'),
      if (_config.showPodcasts && widget.extras.containsKey('podcasts'))
        ('podcasts', 'Podcasts'),
    ];
    if (!tabs.any((t) => t.$1 == _tab)) _tab = 'home';

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_tryLeave());
      },
      child: Theme(
        data: ThemeData(
          useMaterial3: true,
          brightness: Brightness.light,
          colorScheme: ColorScheme.fromSeed(
            seedColor: _yellow,
            brightness: Brightness.light,
          ),
          scaffoldBackgroundColor: _cream,
        ),
        child: Scaffold(
          backgroundColor: _cream,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 18, 28, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _header(tabs),
                  const SizedBox(height: 14),
                  Expanded(child: _body()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(List<(String, String)> tabs) {
    return Row(
      children: [
        KidsAvatars(names: _config.names, size: 46),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            _config.title,
            overflow: TextOverflow.ellipsis,
            style: _heading(26),
          ),
        ),
        const Spacer(),
        Flexible(
          flex: 3,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final tab in tabs)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: _Pill(
                      label: tab.$2,
                      selected: _tab == tab.$1,
                      onTap: () {
                        if (tab.$1 == 'liveTv' ||
                            tab.$1 == 'youtube' ||
                            tab.$1 == 'podcasts') {
                          _openExtra(tab.$1);
                        } else {
                          setState(() {
                            _tab = tab.$1;
                            _parentSearch = false;
                          });
                        }
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
        const Spacer(),
        _RoundIconButton(
          icon: Icons.lock_outline,
          tooltip: 'Parent settings',
          onTap: _openParentSettings,
        ),
      ],
    );
  }

  Widget _body() {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: _navy),
            if (_settingUp) ...[
              const SizedBox(height: 16),
              const Text(
                'Setting up the Kids library… this can take a minute',
                style: TextStyle(fontSize: 22, color: _slate),
              ),
            ],
          ],
        ),
      );
    }
    if (_allowedList.isEmpty && _pending > 0) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: _navy),
            SizedBox(height: 16),
            Text(
              'Getting your shelves ready…',
              style: TextStyle(fontSize: 22, color: _slate),
            ),
          ],
        ),
      );
    }
    if (_all.isEmpty) {
      return _EmptyLibrary(
        onRefresh: () {
          setState(() => _loading = true);
          unawaited(_loadTitles());
        },
      );
    }
    switch (_tab) {
      case 'movies':
        return _grid(_movies);
      case 'shows':
        return _grid(_shows);
      case 'search':
        return _searchTab();
      case 'queue':
        return _queueTab();
      default:
        return _homeTab();
    }
  }

  Widget _grid(
    List<KidsTitle> titles, {
    bool autofocus = true,
    void Function(KidsTitle)? onTap,
  }) {
    if (titles.isEmpty) return const _NothingHere();
    return LayoutBuilder(
      builder: (context, box) {
        final columns = max(2, (box.maxWidth / 190).floor());
        return GridView.builder(
          padding: const EdgeInsets.only(bottom: 24),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
            childAspectRatio: 0.68,
          ),
          itemCount: titles.length,
          itemBuilder: (context, index) => KidsTile(
            title: titles[index],
            autofocus: autofocus && index == 0,
            onTap: () => (onTap ?? _openTitle)(titles[index]),
          ),
        );
      },
    );
  }

  static final List<String> _letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ#'.split('');

  Widget _searchTab() {
    final searching = _query.trim().isNotEmpty || _letter != null;
    final results = !searching
        ? const <KidsTitle>[]
        : _parentSearch
        ? kidsSearch(_everything, _query, letter: _letter).take(120).toList()
        : kidsSearch(_allowed, _query, letter: _letter);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_parentSearch)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFFE9A8),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              children: [
                const Icon(Icons.lock_open, color: _navy),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Parent search is on: every title is shown, even ones '
                    'blocked for age. Tap one to allow it for '
                    '${_config.title}. It switches itself off in 5 minutes.',
                    style: const TextStyle(fontSize: 17, color: _navy),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _parentSearch = false),
                  child: const Text(
                    'Done',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: _navy,
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _startParentSearch,
              icon: const Icon(Icons.lock_outline, size: 18, color: _slate),
              label: const Text(
                'Parents',
                style: TextStyle(fontSize: 16, color: _slate),
              ),
            ),
          ),
        TextField(
          controller: _searchText,
          textInputAction: TextInputAction.search,
          style: const TextStyle(fontSize: 22, color: _navy),
          decoration: InputDecoration(
            hintText: 'Type a name, or tap a letter',
            hintStyle: const TextStyle(fontSize: 22, color: _slate),
            prefixIcon: const Icon(Icons.search, size: 28, color: _navy),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close, color: _navy),
                    onPressed: () {
                      _searchText.clear();
                      setState(() => _query = '');
                    },
                  ),
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(40),
              borderSide: BorderSide.none,
            ),
          ),
          onChanged: (v) => setState(() => _query = v),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final l in _letters)
              ChoiceChip(
                label: Text(
                  l,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: _letter == l ? Colors.white : _navy,
                  ),
                ),
                selected: _letter == l,
                showCheckmark: false,
                selectedColor: _navy,
                backgroundColor: Colors.white,
                side: const BorderSide(color: _navy, width: 1.5),
                shape: const StadiumBorder(),
                onSelected: (on) => setState(() => _letter = on ? l : null),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: !searching
              ? const Center(
                  child: Text(
                    'What do you want to watch?',
                    style: TextStyle(fontSize: 24, color: _slate),
                  ),
                )
              : results.isEmpty
              ? const _NothingHere()
              : _grid(
                  results,
                  autofocus: false,
                  onTap: _parentSearch ? _offerException : null,
                ),
        ),
      ],
    );
  }

  Widget _queueTab() {
    if (_queue.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Nothing lined up yet',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w800,
                color: _navy,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Tap a poster and choose "Play next" or "Add to Up next".',
              style: TextStyle(fontSize: 20, color: _slate),
            ),
            const SizedBox(height: 18),
            _BigButton(
              label: 'Shuffle all',
              icon: Icons.shuffle,
              filled: true,
              onTap: _shuffleAll,
            ),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            _BigButton(
              label: 'Play Up next',
              icon: Icons.play_arrow_rounded,
              filled: true,
              onTap: _playQueue,
            ),
            _BigButton(
              label: 'Shuffle all',
              icon: Icons.shuffle,
              onTap: _shuffleAll,
            ),
            _BigButton(
              label: 'Clear',
              onTap: () => setState(() => _queue = _queue.clear()),
            ),
          ],
        ),
        const SizedBox(height: 14),
        for (var i = 0; i < _queue.entries.length; i++)
          _QueueRow(
            position: i + 1,
            entry: _queue.entries[i],
            onRemove: () => setState(() => _queue = _queue.removeAt(i)),
          ),
      ],
    );
  }

  Widget _homeTab() {
    final movies = _movies.take(14).toList();
    final shows = _shows.take(14).toList();
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _TurnHero(
          turn: _turn,
          onPickForUs: _pickForUs,
          onChoose: () => setState(() {
            _tab = _config.showMovies ? 'movies' : 'shows';
          }),
          onOpenTurn: _openTurnScreen,
          onShuffleAll: _shuffleAll,
        ),
        if (!_queue.isEmpty) ...[
          const SizedBox(height: 10),
          _UpNextBar(
            queue: _queue,
            onOpen: () => setState(() => _tab = 'queue'),
            onPlay: _playQueue,
          ),
        ],
        const SizedBox(height: 14),
        if (_config.showMovies && movies.isNotEmpty)
          _Shelf(label: 'Movies', titles: movies, onPlay: _openTitle),
        if (_config.showShows && shows.isNotEmpty)
          _Shelf(label: 'Shows', titles: shows, onPlay: _openTitle),
        if (movies.isEmpty && shows.isEmpty) ...[
          const _NothingHere(),
          Center(
            child: Text(
              '${_all.length} titles loaded'
              '${_pending > 0 ? ', $_pending being checked' : ''}'
              '${_tmdbDown ? ' · age checks are offline' : ''}',
              style: const TextStyle(fontSize: 16, color: _slate),
            ),
          ),
        ],
      ],
    );
  }
}

// ----------------------------------------------------------------- widgets

class KidsAvatars extends StatelessWidget {
  const KidsAvatars({super.key, required this.names, required this.size});

  final List<String> names;
  final double size;

  @override
  Widget build(BuildContext context) {
    Widget dot(int i) => Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _kidColors[i],
        shape: BoxShape.circle,
        border: Border.all(color: _cream, width: size * 0.06),
      ),
      child: Text(
        names[i].isEmpty ? '?' : names[i][0].toUpperCase(),
        style: _heading(size * 0.5),
      ),
    );
    return SizedBox(
      width: size * 1.7,
      height: size,
      child: Stack(
        children: [
          Positioned(left: 0, child: dot(0)),
          Positioned(left: size * 0.7, child: dot(1)),
        ],
      ),
    );
  }
}

class KidsTile extends StatefulWidget {
  const KidsTile({
    super.key,
    required this.title,
    required this.onTap,
    this.autofocus = false,
    this.width,
  });

  final KidsTitle title;
  final VoidCallback onTap;
  final bool autofocus;
  final double? width;

  @override
  State<KidsTile> createState() => _KidsTileState();
}

class _KidsTileState extends State<KidsTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final color = _tileColor(widget.title.title);
    final poster = widget.title.poster;
    final hasPoster = poster != null;
    return SizedBox(
      width: widget.width,
      child: AnimatedScale(
        scale: _focused ? 1.04 : 1,
        duration: const Duration(milliseconds: 120),
        child: Material(
          color: color,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(
              color: _focused ? _navy : Colors.transparent,
              width: 4,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            autofocus: widget.autofocus,
            onFocusChange: (value) => setState(() => _focused = value),
            onTap: widget.onTap,
            child: Stack(
              children: [
                if (hasPoster)
                  Positioned.fill(
                    child: Image.network(
                      poster,
                      fit: BoxFit.cover,
                      alignment: const Alignment(0, -0.4),
                      cacheWidth: 420,
                      errorBuilder: (_, _, _) => const SizedBox(),
                    ),
                  )
                else
                  Positioned(
                    top: -26,
                    right: -26,
                    child: Container(
                      width: 92,
                      height: 92,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: 0.35),
                      ),
                    ),
                  ),
                if (hasPoster)
                  const Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: [0.45, 1],
                          colors: [Color(0x00000000), Color(0xCC101828)],
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 12,
                  child: Text(
                    widget.title.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: hasPoster
                        ? _heading(19).copyWith(color: Colors.white)
                        : _heading(19),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Shelf extends StatelessWidget {
  const _Shelf({
    required this.label,
    required this.titles,
    required this.onPlay,
  });

  final String label;
  final List<KidsTitle> titles;
  final Future<void> Function(KidsTitle) onPlay;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: _heading(26)),
          const SizedBox(height: 8),
          SizedBox(
            height: 262,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: titles.length,
              separatorBuilder: (_, _) => const SizedBox(width: 14),
              itemBuilder: (context, i) => KidsTile(
                width: 172,
                title: titles[i],
                onTap: () => onPlay(titles[i]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TurnHero extends StatelessWidget {
  const _TurnHero({
    required this.turn,
    required this.onPickForUs,
    required this.onChoose,
    required this.onOpenTurn,
    required this.onShuffleAll,
  });

  final KidsTurn turn;
  final VoidCallback onPickForUs;
  final VoidCallback onChoose;
  final VoidCallback onOpenTurn;
  final VoidCallback onShuffleAll;

  @override
  Widget build(BuildContext context) {
    final other = turn.lastPickByOther;
    final name = turn.currentName;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(30),
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(24),
                onTap: onOpenTurn,
                child: Row(
                  children: [
                    _TurnBadge(turn: turn, size: 84),
                    const SizedBox(width: 18),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text("$name's turn to pick", style: _heading(32)),
                          if (other != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              '${other.who} picked last time: ${other.title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: _slate,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 14),
            _BigButton(
              label: 'Pick for us',
              icon: Icons.casino_outlined,
              filled: true,
              onTap: onPickForUs,
            ),
            const SizedBox(width: 12),
            _BigButton(
              label: 'Shuffle all',
              icon: Icons.shuffle,
              onTap: onShuffleAll,
            ),
            const SizedBox(width: 12),
            _BigButton(label: '$name chooses', onTap: onChoose),
          ],
        ),
      ),
    );
  }
}

class _TurnBadge extends StatelessWidget {
  const _TurnBadge({required this.turn, required this.size});

  final KidsTurn turn;
  final double size;

  @override
  Widget build(BuildContext context) {
    final name = turn.currentName;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _kidColors[turn.current],
        shape: BoxShape.circle,
      ),
      child: Text(
        name.isEmpty ? '?' : name[0].toUpperCase(),
        style: _heading(size * 0.5),
      ),
    );
  }
}

class _PosterImage extends StatelessWidget {
  const _PosterImage({required this.url, required this.radius});

  final String? url;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      color: const Color(0xFFD9E6FF),
      alignment: Alignment.center,
      child: const Icon(Icons.movie_outlined, color: _navy, size: 32),
    );
    final poster = url;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: poster == null
          ? fallback
          : Image.network(
              poster,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => fallback,
            ),
    );
  }
}

/// What a tap on a poster offers: watch now or line it up.
class _TitleDialog extends StatelessWidget {
  const _TitleDialog({
    required this.title,
    required this.who,
    required this.queued,
  });

  final KidsTitle title;
  final String who;
  final bool queued;

  @override
  Widget build(BuildContext context) {
    Widget button(String label, String answer, {bool filled = false}) =>
        SizedBox(
          width: double.infinity,
          child: filled
              ? FilledButton(
                  autofocus: true,
                  onPressed: () => Navigator.pop(context, answer),
                  style: FilledButton.styleFrom(
                    backgroundColor: _yellow,
                    foregroundColor: _navy,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: const StadiumBorder(),
                  ),
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                )
              : OutlinedButton(
                  onPressed: () => Navigator.pop(context, answer),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _navy,
                    side: const BorderSide(color: _navy, width: 2),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: const StadiumBorder(),
                  ),
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
        );
    return Dialog(
      backgroundColor: _cream,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 150,
                height: 225,
                child: _PosterImage(url: title.poster, radius: 18),
              ),
              const SizedBox(width: 20),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: _heading(26),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      [
                        title.isSeries ? 'Show' : 'Movie',
                        if (title.year != null) '${title.year}',
                      ].join(' · '),
                      style: const TextStyle(fontSize: 17, color: _slate),
                    ),
                    const SizedBox(height: 16),
                    button('Play now', 'play', filled: true),
                    const SizedBox(height: 10),
                    button('Play next', 'next'),
                    const SizedBox(height: 10),
                    button(
                      queued ? 'Move to the end' : 'Add to Up next',
                      'later',
                    ),
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text(
                        'Close',
                        style: TextStyle(fontSize: 18, color: _slate),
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
}

/// Shown between queued titles: starts the next one after a few seconds.
class _UpNextDialog extends StatefulWidget {
  const _UpNextDialog({required this.entry});

  final KidsQueueEntry entry;

  @override
  State<_UpNextDialog> createState() => _UpNextDialogState();
}

class _UpNextDialogState extends State<_UpNextDialog> {
  int _left = 10;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (_left <= 1) {
        _timer?.cancel();
        Navigator.pop(context, true);
      } else {
        setState(() => _left--);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.entry.title;
    return Dialog(
      backgroundColor: _cream,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 100,
                height: 150,
                child: _PosterImage(url: title.poster, radius: 14),
              ),
              const SizedBox(width: 18),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Up next', style: _heading(24)),
                    const SizedBox(height: 4),
                    Text(
                      title.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: _navy,
                      ),
                    ),
                    Text(
                      '${widget.entry.who} picked it · starts in $_left',
                      style: const TextStyle(fontSize: 17, color: _slate),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        FilledButton(
                          autofocus: true,
                          onPressed: () => Navigator.pop(context, true),
                          style: FilledButton.styleFrom(
                            backgroundColor: _yellow,
                            foregroundColor: _navy,
                            shape: const StadiumBorder(),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 14,
                            ),
                          ),
                          child: const Text(
                            'Play now',
                            style: TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text(
                            'Not now',
                            style: TextStyle(fontSize: 18, color: _slate),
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
    );
  }
}

/// A slim strip on Home showing what is lined up.
class _UpNextBar extends StatelessWidget {
  const _UpNextBar({
    required this.queue,
    required this.onOpen,
    required this.onPlay,
  });

  final KidsQueue queue;
  final VoidCallback onOpen;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final first = queue.entries.first;
    final more = queue.length - 1;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(24),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        child: Row(
          children: [
            const Icon(Icons.queue_music, color: _navy, size: 28),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                more > 0
                    ? 'Up next: ${first.title.title} and $more more'
                    : 'Up next: ${first.title.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  color: _navy,
                ),
              ),
            ),
            TextButton(
              onPressed: onOpen,
              child: const Text(
                'See list',
                style: TextStyle(fontSize: 18, color: _navy),
              ),
            ),
            FilledButton(
              onPressed: onPlay,
              style: FilledButton.styleFrom(
                backgroundColor: _yellow,
                foregroundColor: _navy,
                shape: const StadiumBorder(),
              ),
              child: const Text(
                'Play',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    required this.position,
    required this.entry,
    required this.onRemove,
  });

  final int position;
  final KidsQueueEntry entry;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              SizedBox(
                width: 36,
                child: Text(
                  '$position',
                  textAlign: TextAlign.center,
                  style: _heading(24),
                ),
              ),
              SizedBox(
                width: 56,
                height: 84,
                child: _PosterImage(url: entry.title.poster, radius: 10),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        color: _navy,
                      ),
                    ),
                    Text(
                      'Picked by ${entry.who}',
                      style: const TextStyle(fontSize: 16, color: _slate),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Take out of Up next',
                onPressed: onRemove,
                icon: const Icon(Icons.close, color: _navy, size: 28),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BigButton extends StatelessWidget {
  const _BigButton({
    required this.label,
    required this.onTap,
    this.icon,
    this.filled = false,
  });

  final String label;
  final IconData? icon;
  final bool filled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final child = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 26), const SizedBox(width: 8)],
        Text(
          label,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ],
    );
    final padding = const EdgeInsets.symmetric(horizontal: 22, vertical: 18);
    final shape = const StadiumBorder();
    return filled
        ? FilledButton(
            onPressed: onTap,
            style: FilledButton.styleFrom(
              backgroundColor: _yellow,
              foregroundColor: _navy,
              padding: padding,
              shape: shape,
            ),
            child: child,
          )
        : OutlinedButton(
            onPressed: onTap,
            style: OutlinedButton.styleFrom(
              foregroundColor: _navy,
              side: const BorderSide(color: _navy, width: 2.5),
              padding: padding,
              shape: shape,
            ),
            child: child,
          );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? _navy : Colors.white,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 13),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: selected ? Colors.white : _navy,
            ),
          ),
        ),
      ),
    );
  }
}

class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Icon(icon, color: _navy, size: 24),
          ),
        ),
      ),
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.onRefresh});

  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('No movies or shows yet', style: _heading(30)),
          const SizedBox(height: 10),
          const Text(
            'A grown-up needs to open Movies & Series once on a grown-up '
            'profile so the library loads. Then try again.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 18, color: _slate),
          ),
          const SizedBox(height: 18),
          _BigButton(label: 'Try again', onTap: onRefresh),
        ],
      ),
    );
  }
}

class _NothingHere extends StatelessWidget {
  const _NothingHere();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 40),
      child: Center(
        child: Text(
          'Nothing here yet. A grown-up can change what shows in settings.',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, color: _slate),
        ),
      ),
    );
  }
}

class _PickReveal extends StatelessWidget {
  const _PickReveal({required this.title, required this.who});

  final KidsTitle title;
  final String who;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: _cream,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text("$who's pick", style: _heading(22)),
              const SizedBox(height: 14),
              SizedBox(
                height: 150,
                width: 260,
                child: KidsTile(title: title, onTap: () {}),
              ),
              const SizedBox(height: 22),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton(
                    autofocus: true,
                    onPressed: () => Navigator.pop(context, 'play'),
                    style: FilledButton.styleFrom(
                      backgroundColor: _yellow,
                      foregroundColor: _navy,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 30,
                        vertical: 18,
                      ),
                    ),
                    child: const Text(
                      'Play it',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  _BigButton(
                    label: 'Pick again',
                    onTap: () => Navigator.pop(context, 'again'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BedtimeCover extends StatelessWidget {
  const _BedtimeCover({required this.onUnlock, required this.onLeave});

  final VoidCallback onUnlock;
  final VoidCallback onLeave;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF14203A),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.bedtime_outlined, size: 84, color: _yellow),
            const SizedBox(height: 16),
            const Text(
              'Sleep tight',
              style: TextStyle(
                fontSize: 44,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Kids is resting until morning.',
              style: TextStyle(fontSize: 20, color: Color(0xFFB8C4DD)),
            ),
            const SizedBox(height: 26),
            FilledButton(
              autofocus: true,
              style: FilledButton.styleFrom(
                backgroundColor: _yellow,
                foregroundColor: _navy,
                padding: const EdgeInsets.symmetric(
                  horizontal: 28,
                  vertical: 16,
                ),
              ),
              onPressed: onUnlock,
              child: const Text(
                'Parent unlock',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
            ),
            TextButton(
              onPressed: onLeave,
              child: const Text(
                'Back to profiles',
                style: TextStyle(color: Color(0xFFB8C4DD), fontSize: 16),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------- turn screen

/// "Whose turn": the current picker, recent picks, and the auto picker.
class KidsTurnScreen extends StatefulWidget {
  const KidsTurnScreen({
    super.key,
    required this.turn,
    required this.titles,
    required this.onSwap,
    required this.onPlay,
    required this.onPickForUs,
    required this.currentTurn,
  });

  final KidsTurn turn;
  final List<KidsTitle> titles;
  final Future<KidsTurn> Function() onSwap;
  final Future<void> Function(KidsTitle) onPlay;
  final Future<void> Function() onPickForUs;
  final KidsTurn Function() currentTurn;

  @override
  State<KidsTurnScreen> createState() => _KidsTurnScreenState();
}

class _KidsTurnScreenState extends State<KidsTurnScreen> {
  late KidsTurn _turn = widget.turn;
  String _filter = 'all';

  List<KidsTitle> get _shown => [
    for (final t in widget.titles)
      if (_filter == 'all' ||
          (_filter == 'movies' && !t.isSeries) ||
          (_filter == 'shows' && t.isSeries))
        t,
  ];

  @override
  Widget build(BuildContext context) {
    final name = _turn.currentName;
    final shown = _shown.take(8).toList();
    return Scaffold(
      backgroundColor: _cream,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _Pill(
                    label: '‹  Kids home',
                    selected: false,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const Spacer(),
                  Text(
                    'Last four picks: ${_turn.lastFourSummary}',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: _slate,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 330, child: _leftColumn(name)),
                    const SizedBox(width: 24),
                    Expanded(child: _rightColumn(name, shown)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _leftColumn(String name) {
    return ListView(
      children: [
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(28),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                _TurnBadge(turn: _turn, size: 90),
                const SizedBox(height: 12),
                Text(
                  "$name's turn to pick",
                  textAlign: TextAlign.center,
                  style: _heading(28),
                ),
                const SizedBox(height: 6),
                Text(
                  'Then it is ${_turn.nextName}\'s turn',
                  style: const TextStyle(fontSize: 18, color: _slate),
                ),
                const SizedBox(height: 12),
                _BigButton(
                  label: 'Swap turn',
                  onTap: () async {
                    final next = await widget.onSwap();
                    if (mounted) setState(() => _turn = next);
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(28),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Recent picks', style: _heading(22)),
                const SizedBox(height: 10),
                if (_turn.picks.isEmpty)
                  const Text(
                    'Nothing picked yet.',
                    style: TextStyle(fontSize: 18, color: _slate),
                  ),
                for (final pick in _turn.picks.take(4))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      children: [
                        Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color:
                                _kidColors[_turn.names
                                    .indexOf(pick.who) <
                                        1
                                    ? 0
                                    : _turn.names.indexOf(pick.who)],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            '${pick.who} picked ${pick.title}',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                              color: _navy,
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
      ],
    );
  }

  Widget _rightColumn(String name, List<KidsTitle> shown) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (final (id, label) in const [
              ('all', 'Everything'),
              ('movies', 'Movies'),
              ('shows', 'Shows'),
            ])
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: _Pill(
                  label: label,
                  selected: _filter == id,
                  onTap: () => setState(() => _filter = id),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Expanded(
          child: shown.isEmpty
              ? const _NothingHere()
              : GridView.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 14,
                    childAspectRatio: 1.7,
                  ),
                  itemCount: shown.length,
                  itemBuilder: (context, i) => KidsTile(
                    title: shown[i],
                    onTap: () async {
                      await widget.onPlay(shown[i]);
                      if (mounted) setState(() => _turn = widget.currentTurn());
                    },
                  ),
                ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () async {
              await widget.onPickForUs();
              if (mounted) setState(() => _turn = widget.currentTurn());
            },
            icon: const Icon(Icons.casino_outlined, size: 32),
            label: Text(
              'Pick for $name',
              style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: _yellow,
              foregroundColor: _navy,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(vertical: 22),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: Text(
            'Or let $name choose from the shelves.',
            style: const TextStyle(fontSize: 18, color: _slate),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------- parent settings

class KidsParentSettings extends StatefulWidget {
  const KidsParentSettings({
    super.key,
    required this.config,
    required this.onChanged,
    required this.onLeave,
    required this.sourceProfileId,
    required this.sourceChoices,
    required this.availableExtras,
    required this.onSourceChanged,
    required this.tmdbKey,
    required this.onTmdbKey,
    this.onManageSources,
    this.tmdbDown = false,
  });

  /// Opens the editor for the Kids profile's own sources; true if it now has
  /// its own.
  final Future<bool> Function()? onManageSources;
  final bool tmdbDown;
  final String tmdbKey;
  final Future<void> Function(String) onTmdbKey;
  final KidsConfig config;
  final Future<void> Function(KidsConfig) onChanged;
  final VoidCallback onLeave;
  final int sourceProfileId;
  final Map<int, String> sourceChoices;
  final Set<String> availableExtras;
  final Future<void> Function(int) onSourceChanged;

  @override
  State<KidsParentSettings> createState() => _KidsParentSettingsState();
}

class _KidsParentSettingsState extends State<KidsParentSettings> {
  late KidsConfig _config = widget.config;
  late String _tmdb = widget.tmdbKey;

  Future<void> _editTmdbKey() async {
    final controller = TextEditingController(text: _tmdb);
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: _cream,
        title: Text('TMDB key', style: _heading(26)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: const TextStyle(fontSize: 20, color: _navy),
          decoration: const InputDecoration(
            hintText: 'Letters and numbers from themoviedb.org',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel', style: TextStyle(fontSize: 18)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('Save', style: TextStyle(fontSize: 18)),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null) return;
    final cleaned = value.trim();
    if (cleaned.isNotEmpty && !RegExp(r'^[A-Za-z0-9]+$').hasMatch(cleaned)) {
      return;
    }
    await widget.onTmdbKey(cleaned);
    if (mounted) setState(() => _tmdb = cleaned);
  }

  void _update(KidsConfig next) {
    setState(() => _config = next);
    unawaited(widget.onChanged(next));
  }

  Future<void> _manageSources() async {
    final owned = await widget.onManageSources!();
    if (mounted && owned) {
      setState(() => _config = _config.copyWith(ownSources: true));
    }
  }

  Future<void> _changePin() async {
    final pin = await showKidsPinSetup(context, change: true);
    if (pin != null) _update(KidsPin.set(_config, pin));
  }

  @override
  Widget build(BuildContext context) {
    final c = _config;
    return Scaffold(
      backgroundColor: _cream,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(28),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${c.title}: parent settings', style: _heading(34)),
                      const SizedBox(height: 4),
                      const Text(
                        'Only visible after the parent PIN',
                        style: TextStyle(fontSize: 18, color: _slate),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onLeave();
                  },
                  child: const Text(
                    'Leave Kids',
                    style: TextStyle(fontSize: 18, color: _slate),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  autofocus: true,
                  onPressed: () => Navigator.of(context).pop(),
                  style: FilledButton.styleFrom(
                    backgroundColor: _navy,
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 32,
                      vertical: 16,
                    ),
                  ),
                  child: const Text(
                    'Done',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            LayoutBuilder(
              builder: (context, box) {
                final wide = box.maxWidth > 900;
                final cards = [
                  _card('What they can watch', [
                    _choiceRow<KidsRating>(
                      'Highest rating',
                      KidsRating.values,
                      c.maxRating,
                      (v) => v.label,
                      (v) => _update(c.copyWith(maxRating: v)),
                    ),
                    _switchRow(
                      'Family and animated titles only',
                      c.familyOnly,
                      (v) => _update(c.copyWith(familyOnly: v)),
                    ),
                    _switchRow(
                      'Hide titles not tagged for kids',
                      c.hideUntagged,
                      (v) => _update(c.copyWith(hideUntagged: v)),
                    ),
                  ]),
                  _card('What shows on screen', [
                    _switchRow(
                      'Movies',
                      c.showMovies,
                      (v) => _update(c.copyWith(showMovies: v)),
                    ),
                    _switchRow(
                      'Shows',
                      c.showShows,
                      (v) => _update(c.copyWith(showShows: v)),
                    ),
                    if (widget.availableExtras.contains('liveTv'))
                      _switchRow(
                        'Live TV',
                        c.showLiveTv,
                        (v) => _update(c.copyWith(showLiveTv: v)),
                      ),
                    if (widget.availableExtras.contains('youtube'))
                      _switchRow(
                        'YouTube',
                        c.showYoutube,
                        (v) => _update(c.copyWith(showYoutube: v)),
                      ),
                    if (widget.availableExtras.contains('podcasts'))
                      _switchRow(
                        'Podcasts',
                        c.showPodcasts,
                        (v) => _update(c.copyWith(showPodcasts: v)),
                      ),
                  ]),
                  _card('Taking turns', [
                    _switchRow(
                      'Alternate picks automatically',
                      c.alternate,
                      (v) => _update(c.copyWith(alternate: v)),
                    ),
                    _choiceRow<int>(
                      'Who picks first',
                      const [0, 1],
                      c.firstPicker,
                      (v) => c.names[v],
                      (v) => _update(c.copyWith(firstPicker: v)),
                    ),
                    _choiceRow<KidsAutoSource>(
                      'Auto picker uses',
                      KidsAutoSource.values,
                      c.autoSource,
                      (v) => v.label,
                      (v) => _update(c.copyWith(autoSource: v)),
                    ),
                  ]),
                  _card('Time and leaving', [
                    _switchRow(
                      'Ask a parent after a movie or 2 episodes',
                      c.askParentAfter,
                      (v) => _update(c.copyWith(askParentAfter: v)),
                    ),
                    _switchRow(
                      'Parent PIN needed to leave Kids',
                      c.pinToLeave,
                      (v) => _update(c.copyWith(pinToLeave: v)),
                    ),
                    _switchRow(
                      'Hide the Kids profile after bedtime (8 PM to 6 AM)',
                      c.hideAfterBedtime,
                      (v) => _update(c.copyWith(hideAfterBedtime: v)),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: _changePin,
                        child: Text(
                          c.hasPin ? 'Change parent PIN' : 'Set parent PIN',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: _navy,
                          ),
                        ),
                      ),
                    ),
                  ]),
                  _card('Posters and age ratings', [
                    Text(
                      _tmdb.isEmpty
                          ? 'No TMDB key yet, so posters are missing and ages '
                                'are only read from category names.'
                          : widget.tmdbDown
                          ? 'TMDB did not answer. Check the key and the '
                                'internet connection. Until then ages are '
                                'only read from category names.'
                          : 'A TMDB key is set. Posters and US age ratings '
                                'come from TMDB.',
                      style: const TextStyle(fontSize: 19, color: _slate),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: _editTmdbKey,
                        child: Text(
                          _tmdb.isEmpty ? 'Add TMDB key' : 'Change TMDB key',
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: _navy,
                          ),
                        ),
                      ),
                    ),
                  ]),
                  if (widget.onManageSources != null)
                    _card('Movie and show sources', [
                      Text(
                        c.ownSources
                            ? '${c.title} have their own sources. Add or '
                                  'change them here; they travel with the '
                                  'profile to every device and login, and '
                                  'never use your provider login.'
                            : 'Right now ${c.title} use a copy of a '
                                  'grown-up profile\'s sources, which shares '
                                  'that provider login. Give them their own '
                                  'so your viewing and theirs never use the '
                                  'same account at once.',
                        style: const TextStyle(fontSize: 19, color: _slate),
                      ),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: _manageSources,
                          child: Text(
                            c.ownSources
                                ? 'Manage their sources'
                                : 'Set up their own sources',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: _navy,
                            ),
                          ),
                        ),
                      ),
                    ]),
                  _card('Allowed exceptions', [
                    Text(
                      c.exceptions.isEmpty
                          ? 'None yet. On the Search tab choose Parents, enter '
                                'the PIN, search for the title and tap it to '
                                'allow it.'
                          : 'These titles are shown even though the age '
                                'rules would block them.',
                      style: const TextStyle(fontSize: 19, color: _slate),
                    ),
                    for (final e in c.exceptions.entries)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          e.value,
                          style: const TextStyle(fontSize: 18, color: _navy),
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.close, color: _navy),
                          tooltip: 'Take off the list',
                          onPressed: () => _update(
                            c.copyWith(
                              exceptions: Map<String, String>.of(c.exceptions)
                                ..remove(e.key),
                            ),
                          ),
                        ),
                      ),
                  ]),
                ];
                if (!wide) {
                  return Column(
                    children: [
                      for (final card in cards)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: card,
                        ),
                    ],
                  );
                }
                return Column(
                  children: [
                    for (var i = 0; i < cards.length; i += 2) ...[
                      if (i > 0) const SizedBox(height: 16),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: cards[i]),
                          const SizedBox(width: 16),
                          Expanded(
                            child: i + 1 < cards.length
                                ? cards[i + 1]
                                : const SizedBox(),
                          ),
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _card(String title, List<Widget> rows) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(28),
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: _heading(26)),
            const SizedBox(height: 10),
            ...rows,
          ],
        ),
      ),
    );
  }

  Widget _switchRow(String label, bool value, ValueChanged<bool> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w600,
                color: _navy,
              ),
            ),
          ),
          Switch(
            value: value,
            onChanged: onChanged,
            activeTrackColor: _green,
            activeThumbColor: Colors.white,
          ),
        ],
      ),
    );
  }

  Widget _choiceRow<T>(
    String label,
    List<T> values,
    T selected,
    String Function(T) text,
    ValueChanged<T> onPick,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w600,
              color: _navy,
            ),
          ),
          const SizedBox(width: 8),
          for (final v in values)
            ChoiceChip(
              label: Text(
                text(v),
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: v == selected ? Colors.white : _navy,
                ),
              ),
              selected: v == selected,
              showCheckmark: false,
              selectedColor: _navy,
              backgroundColor: Colors.white,
              side: const BorderSide(color: _navy, width: 1.5),
              shape: const StadiumBorder(),
              onSelected: (_) => onPick(v),
            ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------ PIN dialogs

/// Asks for the parent PIN on a number pad that works with a TV remote.
/// Returns true when it matches.
Future<bool> showKidsPinCheck(
  BuildContext context,
  KidsConfig config, {
  String title = 'Parent PIN',
}) async {
  String? error;
  while (true) {
    if (!context.mounted) return false;
    final pin = await showDialog<String>(
      context: context,
      builder: (_) => _PinPad(title: title, error: error),
    );
    if (pin == null) return false;
    if (KidsPin.matches(config, pin)) return true;
    error = 'That PIN is not right';
  }
}

/// Asks a parent to choose a PIN (twice). Returns it, or null when cancelled.
Future<String?> showKidsPinSetup(
  BuildContext context, {
  bool change = false,
}) async {
  String? error;
  while (true) {
    if (!context.mounted) return null;
    final first = await showDialog<String>(
      context: context,
      builder: (_) => _PinPad(
        title: change ? 'Change parent PIN' : 'Choose a parent PIN',
        subtitle: 'Use 4 to 8 numbers',
        error: error,
      ),
    );
    if (first == null) return null;
    if (!context.mounted) return null;
    final second = await showDialog<String>(
      context: context,
      builder: (_) => const _PinPad(title: 'Type it again'),
    );
    if (second == null) return null;
    if (first == second) return first;
    error = 'The two PINs did not match';
  }
}

/// A number pad dialog: big buttons that a TV remote's arrow keys can reach,
/// with typing from a keyboard or remote number keys as well.
class _PinPad extends StatefulWidget {
  const _PinPad({required this.title, this.subtitle, this.error});

  final String title;
  final String? subtitle;
  final String? error;

  @override
  State<_PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<_PinPad> {
  String _pin = '';

  void _add(String digit) {
    if (_pin.length < 8) setState(() => _pin += digit);
  }

  void _back() {
    if (_pin.isNotEmpty) setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  void _done() {
    if (KidsPin.isValid(_pin)) Navigator.of(context).pop(_pin);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final digits = <LogicalKeyboardKey, String>{
      LogicalKeyboardKey.digit0: '0',
      LogicalKeyboardKey.digit1: '1',
      LogicalKeyboardKey.digit2: '2',
      LogicalKeyboardKey.digit3: '3',
      LogicalKeyboardKey.digit4: '4',
      LogicalKeyboardKey.digit5: '5',
      LogicalKeyboardKey.digit6: '6',
      LogicalKeyboardKey.digit7: '7',
      LogicalKeyboardKey.digit8: '8',
      LogicalKeyboardKey.digit9: '9',
      LogicalKeyboardKey.numpad0: '0',
      LogicalKeyboardKey.numpad1: '1',
      LogicalKeyboardKey.numpad2: '2',
      LogicalKeyboardKey.numpad3: '3',
      LogicalKeyboardKey.numpad4: '4',
      LogicalKeyboardKey.numpad5: '5',
      LogicalKeyboardKey.numpad6: '6',
      LogicalKeyboardKey.numpad7: '7',
      LogicalKeyboardKey.numpad8: '8',
      LogicalKeyboardKey.numpad9: '9',
    };
    final digit = digits[key];
    if (digit != null) {
      _add(digit);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backspace) {
      _back();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _key(String label, VoidCallback onTap, {bool autofocus = false}) {
    return FilledButton(
      autofocus: autofocus,
      onPressed: onTap,
      style: FilledButton.styleFrom(
        backgroundColor: label == '✓' ? _green : Colors.white,
        foregroundColor: label == '✓' ? Colors.white : _navy,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      child: Text(
        label,
        style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: _cream,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: Focus(
        onKeyEvent: _onKey,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(widget.title, style: _heading(26), textAlign: TextAlign.center),
                if (widget.subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    widget.subtitle!,
                    style: const TextStyle(fontSize: 16, color: _slate),
                  ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  height: 28,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < max(4, _pin.length); i++)
                        Container(
                          width: 18,
                          height: 18,
                          margin: const EdgeInsets.symmetric(horizontal: 5),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: i < _pin.length ? _navy : Colors.transparent,
                            border: Border.all(color: _navy, width: 2),
                          ),
                        ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 28,
                  child: Center(
                    child: widget.error == null
                        ? null
                        : Text(
                            widget.error!,
                            style: const TextStyle(
                              fontSize: 16,
                              color: Color(0xFFC0392B),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                  ),
                ),
                GridView.count(
                  crossAxisCount: 3,
                  shrinkWrap: true,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 1.5,
                  physics: const NeverScrollableScrollPhysics(),
                  children: [
                    for (final d in ['1', '2', '3', '4', '5', '6', '7', '8', '9'])
                      _key(d, () => _add(d), autofocus: d == '5'),
                    _key('⌫', _back),
                    _key('0', () => _add('0')),
                    _key('✓', _done),
                  ],
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text(
                    'Cancel',
                    style: TextStyle(fontSize: 18, color: _slate),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
