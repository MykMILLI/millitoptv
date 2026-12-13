import 'package:millitop_tv/widgets/net_image.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/millitop_ai/ai_models.dart';
import '../features/millitop_ai/mavae_agent_service.dart';
import '../services/android_tv_platform.dart';
import '../services/service_features.dart';
import '../theme/millitop_visual_theme.dart';
import '../widgets/millitop_focusable.dart';
import '../widgets/on_screen_keyboard.dart';
import 'home/home_search_hero.dart';

/// The searches behind global search. Mavae uses the same ones, so the search
/// screen and Mavae always agree about what is available.
class GlobalSearchSources {
  const GlobalSearchSources({
    required this.media,
    required this.channels,
    required this.music,
    this.ask,
    this.onTv,
    this.confirm,
    this.whatsOn,
  });

  factory GlobalSearchSources.fromAgent(MavaeAgentService agent) =>
      GlobalSearchSources(
        media: (query) =>
            agent.catalog.search(query, keyword: true, limit: 60),
        channels: agent.searchChannels,
        music: agent.searchMusic,
        onTv: agent.searchOnTv,
        confirm: agent.executeConfirmed,
        whatsOn: agent.whatsOnChannel,
        ask: (question) => agent.reply(
          AiRequest(
            profileId: agent.profileId.toString(),
            messages: [AiMessage(role: AiRole.user, text: question)],
          ),
        ),
      );

  /// Words that make a search a question for Mavae rather than a title.
  static const _questionStarts = {
    'is', 'are', 'what', 'whats', "what's", 'when', 'where', 'who', 'which',
    'how', 'can', 'could', 'will', 'does', 'do', 'did', 'play', 'put',
    'find', 'turn', 'open', 'watch', 'continue', 'resume', 'tell', 'show',
  };

  static bool looksLikeQuestion(String text) {
    final clean = text.trim().toLowerCase();
    if (clean.isEmpty) return false;
    if (clean.endsWith('?')) return true;
    final words = clean.split(RegExp(r'\s+'));
    return _questionStarts.contains(words.first) || words.length >= 5;
  }

  final Future<AiReply> Function(String query) media;
  final Future<AiReply> Function(String query) channels;
  final Future<AiReply> Function(String query) music;

  /// Mavae herself, for questions like "Is the Browns game on tonight?".
  final Future<AiReply> Function(String question)? ask;

  /// What's on TV for these keywords (guide titles, event channel names).
  final Future<AiReply> Function(String query)? onTv;

  /// What's on a channel right now (for "food network" style searches).
  final Future<String?> Function(AiMediaMatch channel)? whatsOn;

  /// Carries out an action Mavae offered, such as recording a game.
  final Future<String> Function(AiActionProposal proposal)? confirm;
}

class GlobalSearchScreen extends StatefulWidget {
  const GlobalSearchScreen({
    super.key,
    required this.profileId,
    required this.sources,
    required this.onOpen,
    this.onAskMavae,
    this.initialQuery = '',
    this.showKeyboardOnStart,
  });

  final int profileId;
  final GlobalSearchSources sources;
  final Future<void> Function(AiMediaMatch match) onOpen;
  final Future<void> Function()? onAskMavae;
  final String initialQuery;

  /// Open the on-screen keyboard right away. Defaults to on for Android TV
  /// when there is no starting query.
  final bool? showKeyboardOnStart;

  @override
  State<GlobalSearchScreen> createState() => _GlobalSearchScreenState();
}

class _GlobalSearchScreenState extends State<GlobalSearchScreen> {
  static const _maxRecent = 6;
  late final TextEditingController _query = TextEditingController(
    text: widget.initialQuery,
  );
  final FocusNode _field = FocusNode(debugLabel: 'global-search-field');
  Timer? _debounce;
  int _generation = 0;
  bool _loading = false;

  /// Mavae is still working on an answer; keyword results are already up.
  bool _thinking = false;
  String _searched = '';
  List<AiMediaMatch> _channels = const [];
  List<AiMediaMatch> _media = const [];
  List<AiMediaMatch> _music = const [];
  List<AiMediaMatch> _onTv = const [];
  AiReply? _answer;
  String? _whatsOn;
  String? _actionResult;
  bool _confirming = false;
  List<String> _unavailable = const [];
  List<String> _recent = const [];
  late bool _keyboard =
      widget.showKeyboardOnStart ??
      (AndroidTvPlatform.instance.isTv && widget.initialQuery.trim().isEmpty);

  String get _recentKey => 'search.recent.v1.${widget.profileId}';

  @override
  void initState() {
    super.initState();
    unawaited(_loadRecent());
    if (widget.initialQuery.trim().isNotEmpty) {
      unawaited(_run(widget.initialQuery));
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    _field.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _recent = prefs.getStringList(_recentKey) ?? const []);
  }

  Future<void> _remember(String query) async {
    final next = [
      query,
      ..._recent.where((r) => r.toLowerCase() != query.toLowerCase()),
    ].take(_maxRecent).toList();
    setState(() => _recent = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_recentKey, next);
  }

  Future<void> _clearRecent() async {
    setState(() => _recent = const []);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_recentKey);
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    if (text.trim().length < 2) {
      if (text.trim().isEmpty) {
        _generation++;
        setState(() {
          _searched = '';
          _loading = false;
          _thinking = false;
        });
      }
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 250), () => _run(text));
  }

  Future<void> _run(String raw) async {
    final query = raw.trim();
    if (query.isEmpty) return;
    _debounce?.cancel();
    final generation = ++_generation;
    final ask = widget.sources.ask;
    final isQuestion = ask != null && GlobalSearchSources.looksLikeQuestion(query);
    final onTv = widget.sources.onTv;
    // Keyword search of what's on: guide titles and event channels.
    final searchTv = onTv != null && !isQuestion && query.length >= 3;
    var pending = searchTv ? 4 : 3;
    final unavailable = <String>[];
    setState(() {
      _loading = true;
      _thinking = isQuestion;
      _searched = query;
      _whatsOn = null;
      _answer = null;
      _actionResult = null;
      _unavailable = const [];
      if (!searchTv) _onTv = const [];
    });
    bool current() => mounted && generation == _generation;

    // Keyword results appear the moment each source answers. Nothing waits
    // for a slower source, and nothing waits for Mavae.
    Future<void> source(
      String label,
      Future<AiReply> Function(String) search,
      void Function(List<AiMediaMatch> found) show,
    ) async {
      var found = const <AiMediaMatch>[];
      try {
        found = (await search(query)).media;
      } catch (error) {
        debugPrint('Global search: $label failed: $error');
        unavailable.add(label);
      }
      if (!current()) return;
      setState(() {
        show(found);
        pending--;
        _loading = pending > 0;
        _unavailable = List.of(unavailable);
      });
    }

    final keywords = Future.wait([
      source('Live TV', widget.sources.channels, (found) => _channels = found),
      source('Movies & shows', widget.sources.media, (found) => _media = found),
      source(
        'Music',
        widget.sources.music,
        (found) => _music = ServiceFeatures.instance.musicOn ? found : const [],
      ),
      if (searchTv) source('the TV guide', onTv, (found) => _onTv = found),
    ]);
    AiReply? answer;
    if (isQuestion) {
      try {
        answer = await ask(query);
      } catch (error) {
        debugPrint('Global search: Mavae failed: $error');
        unavailable.add('Mavae');
      }
      if (!current()) return;
      setState(() {
        _answer = answer;
        _thinking = false;
        _unavailable = List.of(unavailable);
      });
    }
    await keywords;
    if (!current()) return;
    if (answer != null ||
        [_channels, _media, _music, _onTv].any((list) => list.isNotEmpty)) {
      unawaited(_remember(query));
    }
    // A channel name on its own ("food network"): say what's on it.
    final best = _best;
    final whatsOn = widget.sources.whatsOn;
    if (answer == null && best != null && best.mediaType == 'channel' && whatsOn != null) {
      final text = await whatsOn(best);
      if (mounted && generation == _generation && text != null) {
        setState(() => _whatsOn = text);
      }
    }
  }

  void _pickRecent(String query) {
    _query.text = query;
    _query.selection = TextSelection.collapsed(offset: query.length);
    unawaited(_run(query));
  }

  /// Picks the single result Mavae should offer to play.
  AiMediaMatch? get _best {
    final answered = _answer?.media ?? const <AiMediaMatch>[];
    if (answered.isNotEmpty) return answered.first;
    final lower = _searched.toLowerCase();
    AiMediaMatch? exact(List<AiMediaMatch> list) {
      for (final item in list) {
        if (item.title.toLowerCase() == lower) return item;
      }
      return null;
    }

    final liveOnTv = _onTv
        .where((m) => (m.overview ?? '').startsWith('On now'))
        .firstOrNull;
    return exact(_media) ??
        exact(_channels) ??
        exact(_music) ??
        liveOnTv ??
        (_onTv.isNotEmpty ? _onTv.first : null) ??
        (_channels.isNotEmpty
            ? _channels.first
            : _media.isNotEmpty
            ? _media.first
            : _music.isNotEmpty
            ? _music.first
            : null);
  }

  String _mavaeSentence(AiMediaMatch? best) {
    final answer = _answer?.text.trim() ?? '';
    if (answer.isNotEmpty) return answer;
    if (best == null) {
      return 'I couldn’t find anything for “$_searched”. Try another word, or ask me in your own words.';
    }
    final overview = best.overview ?? '';
    final split = overview.indexOf(': ');
    final showing = split > 0 ? overview.substring(split + 2).trim() : '';
    final whenText = split > 0 ? overview.substring(0, split) : '';
    final lead = switch (best.mediaType) {
      'channel' when showing.isNotEmpty && whenText == 'On now' =>
        '$showing is on ${best.title} right now.',
      'channel' when showing.isNotEmpty =>
        '$showing is on ${best.title} at $whenText.',
      'channel' =>
        '${best.title} is on Live TV.${_whatsOn == null ? '' : ' $_whatsOn'} Want me to tune in?',
      'music' => 'I found ${best.title} in your music.',
      'series' => 'I found the show ${best.title}.',
      _ => 'I found ${best.title}${best.year == null ? '' : ' (${best.year})'}.',
    };
    final others = <String>[];
    int remaining(List<AiMediaMatch> list) =>
        list.length - (list.contains(best) ? 1 : 0);
    final channels = remaining(_channels) + remaining(_onTv);
    final media = remaining(_media);
    final music = remaining(_music);
    if (channels > 0) others.add('$channels ${channels == 1 ? 'channel' : 'channels'}');
    if (media > 0) others.add('$media ${media == 1 ? 'movie or show' : 'movies and shows'}');
    if (music > 0) others.add('$music ${music == 1 ? 'song' : 'songs'}');
    if (others.isEmpty) return lead;
    final list = others.length == 1
        ? others.first
        : '${others.sublist(0, others.length - 1).join(', ')} and ${others.last}';
    return '$lead I also found $list.';
  }

  void _setText(String text) {
    _query.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _onChanged(text);
  }

  void _typeKey(String key) => _setText(_query.text + key);

  void _backspace() {
    final text = _query.text;
    if (text.isEmpty) return;
    _setText(text.characters.skipLast(1).toString());
  }

  void _toggleKeyboard() => setState(() => _keyboard = !_keyboard);

  KeyEventResult _fieldKeys(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final ok = event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter ||
        event.logicalKey == LogicalKeyboardKey.select;
    if (ok && _query.text.trim().isEmpty) {
      // Remotes without a keyboard press OK on the empty box: give them keys.
      setState(() => _keyboard = true);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _field.focusInDirection(TraversalDirection.down);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _field.focusInDirection(TraversalDirection.up);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 760;
    final pad = compact ? 14.0 : 44.0;
    final best = _best;
    final hasQuery = _searched.isNotEmpty;

    final header = Row(
      children: [
        MillitopFocusable(
          borderRadius: 30,
          semanticLabel: 'Back',
          onPressed: () => Navigator.of(context).maybePop(),
          child: SizedBox(
            width: compact ? 48 : 60,
            height: compact ? 48 : 60,
            child: const Icon(Icons.arrow_back, color: Colors.white),
          ),
        ),
        SizedBox(width: compact ? 8 : 16),
        Expanded(
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _fieldKeys,
            child: TextField(
              key: const ValueKey('global-search-field'),
              controller: _query,
              focusNode: _field,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: _onChanged,
              onSubmitted: _run,
              style: TextStyle(fontSize: compact ? 17 : 22),
              decoration: InputDecoration(
                hintText: 'Search shows, movies, channels, music…',
                prefixIcon: const Icon(Icons.search),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: compact ? 14 : 22,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(40),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(40),
                  borderSide: BorderSide(
                    color: tokens.accentColor.withAlpha(140),
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(40),
                  borderSide: const BorderSide(color: Colors.white, width: 3),
                ),
              ),
            ),
          ),
        ),
        SizedBox(width: compact ? 8 : 16),
        MillitopFocusable(
          key: const ValueKey('global-search-keyboard-toggle'),
          borderRadius: 30,
          semanticLabel: _keyboard
              ? 'Hide on-screen keyboard'
              : 'Show on-screen keyboard',
          onPressed: _toggleKeyboard,
          child: Container(
            width: compact ? 48 : 60,
            height: compact ? 48 : 60,
            color: _keyboard
                ? tokens.accentColor.withAlpha(150)
                : Colors.white.withAlpha(18),
            child: Icon(
              _keyboard
                  ? Icons.keyboard_hide_outlined
                  : Icons.keyboard_alt_outlined,
              color: Colors.white,
            ),
          ),
        ),
        if (widget.onAskMavae != null) ...[
          SizedBox(width: compact ? 8 : 16),
          MillitopFocusable(
            borderRadius: 30,
            semanticLabel: 'Ask Mavae',
            onPressed: () => unawaited(widget.onAskMavae!()),
            child: Container(
              height: compact ? 48 : 60,
              padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 22),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: HomeSearchHero.gradientFor(
                    tokens.accentColor,
                  ).take(2).toList(),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.mic_none_rounded, color: Colors.white),
                  if (!compact) ...[
                    const SizedBox(width: 8),
                    const Text(
                      'Ask Mavae',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );

    final body = <Widget>[
      header,
      if (_keyboard)
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: OnScreenKeyboard(
              key: const ValueKey('global-search-keyboard'),
              onKey: _typeKey,
              onBackspace: _backspace,
              onClear: () => _setText(''),
              onSubmit: () => unawaited(_run(_query.text)),
              onClose: () {
                setState(() => _keyboard = false);
                _field.requestFocus();
              },
            ),
          ),
        )
      else if (_query.text.isEmpty && !compact)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
            'Using a remote with no keyboard? Press OK for on-screen keys.',
            textAlign: TextAlign.center,
            style: TextStyle(color: tokens.mutedColor, fontSize: 16),
          ),
        ),
      const SizedBox(height: 8),
      SizedBox(
        height: 4,
        child: _loading
            ? LinearProgressIndicator(color: tokens.accentColor)
            : null,
      ),
      SizedBox(height: compact ? 12 : 20),
    ];

    if (!hasQuery) {
      body.addAll(_recentSection(compact, tokens));
    } else if (!_loading ||
        _thinking ||
        [_channels, _media, _music, _onTv].any((list) => list.isNotEmpty)) {
      body.add(_mavaeCard(best, compact, tokens));
      if (_unavailable.isNotEmpty) {
        body.add(
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              'Couldn’t check ${_unavailable.join(' and ')} right now.',
              style: TextStyle(color: tokens.mutedColor, fontSize: 15),
            ),
          ),
        );
      }
      body.addAll([
        _row('Mavae found', _answer?.media ?? const [], compact),
        _row('On TV now & later', _onTv, compact),
        _row('On Live TV', _channels, compact),
        _row('Movies & shows', _media, compact),
        _row('Music', _music, compact),
      ]);
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Scaffold(
        body: Container(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.7, -1.1),
              radius: 1.3,
              colors: [
                tokens.accentColor.withAlpha(60),
                Theme.of(context).scaffoldBackgroundColor,
              ],
            ),
          ),
          child: SafeArea(
            child: FocusTraversalGroup(
              policy: ReadingOrderTraversalPolicy(),
              child: ListView(
                padding: EdgeInsets.fromLTRB(pad, compact ? 12 : 28, pad, 40),
                children: body,
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _recentSection(bool compact, MillitopThemeTokens tokens) {
    if (_recent.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.only(top: 24),
          child: Text(
            'Type what you’re looking for, or press Ask Mavae and say it.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: compact ? 16 : 20, color: tokens.mutedColor),
          ),
        ),
      ];
    }
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              'Recent searches',
              style: TextStyle(
                fontSize: compact ? 18 : 24,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          TextButton(onPressed: _clearRecent, child: const Text('Clear')),
        ],
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          for (final term in _recent)
            MillitopFocusable(
              borderRadius: 28,
              semanticLabel: 'Search $term',
              onPressed: () => _pickRecent(term),
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 16 : 22,
                  vertical: compact ? 10 : 14,
                ),
                color: Colors.white.withAlpha(16),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.history, color: tokens.mutedColor, size: 20),
                    const SizedBox(width: 8),
                    Text(term, style: TextStyle(fontSize: compact ? 15 : 18)),
                  ],
                ),
              ),
            ),
        ],
      ),
    ];
  }

  Widget _mavaeCard(
    AiMediaMatch? best,
    bool compact,
    MillitopThemeTokens tokens,
  ) {
    final colors = HomeSearchHero.gradientFor(tokens.accentColor);
    final sentenceStyle = TextStyle(fontSize: compact ? 17 : 23, height: 1.35);
    final waiting = (_thinking || _loading) && best == null;
    final words = Text(
      _actionResult ??
          (waiting
              ? (_thinking ? 'Thinking…' : 'Searching…')
              : _mavaeSentence(best)),
      style: sentenceStyle,
    );
    // Results are already on screen; Mavae's own answer follows.
    final sentence = _thinking && !waiting && _actionResult == null
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              words,
              const SizedBox(height: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Thinking…',
                    key: const ValueKey('global-search-thinking'),
                    style: TextStyle(
                      fontSize: compact ? 14 : 17,
                      color: tokens.mutedColor,
                    ),
                  ),
                ],
              ),
            ],
          )
        : words;
    final play = best == null
        ? null
        : MillitopFocusable(
            key: const ValueKey('global-search-play-best'),
            autofocus: false,
            borderRadius: 36,
            semanticLabel: '${_playVerb(best)} ${best.title}',
            onPressed: () => unawaited(widget.onOpen(best)),
            child: Container(
              height: compact ? 54 : 70,
              padding: EdgeInsets.symmetric(horizontal: compact ? 20 : 30),
              color: Colors.white,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.play_arrow_rounded, color: Color(0xFF1E1B4B), size: 30),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: compact ? 200 : 300),
                    child: Text(
                      '${_playVerb(best)} ${best.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: const Color(0xFF1E1B4B),
                        fontSize: compact ? 16 : 20,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
    final proposal = _answer?.proposal;
    final confirm = widget.sources.confirm;
    final record = proposal == null || confirm == null || _actionResult != null
        ? null
        : MillitopFocusable(
            key: const ValueKey('global-search-confirm'),
            borderRadius: 36,
            semanticLabel: 'Yes, record it',
            onPressed: () async {
              if (_confirming) return;
              setState(() => _confirming = true);
              String result;
              try {
                result = await confirm(proposal);
              } catch (error) {
                result = 'I couldn’t schedule that: '
                    '${error.toString().replaceFirst('Bad state: ', '')}';
              }
              if (!mounted) return;
              setState(() {
                _confirming = false;
                _actionResult = result;
              });
            },
            child: Container(
              height: compact ? 54 : 70,
              padding: EdgeInsets.symmetric(horizontal: compact ? 20 : 28),
              color: Colors.white.withAlpha(30),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _confirming
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        )
                      : const Icon(Icons.fiber_manual_record, color: Color(0xFFEF4444)),
                  const SizedBox(width: 10),
                  Text(
                    'Yes, record it',
                    style: TextStyle(
                      fontSize: compact ? 16 : 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          );
    final actions = <Widget>[
      if (play != null) play,
      if (record != null) record,
    ];
    final avatar = Container(
      width: compact ? 44 : 68,
      height: compact ? 44 : 68,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(colors: [colors.first, colors.last]),
      ),
      alignment: Alignment.center,
      child: Text(
        'M',
        style: TextStyle(fontSize: compact ? 20 : 28, fontWeight: FontWeight.w800),
      ),
    );
    final label = Text(
      'MAVAE',
      style: TextStyle(
        fontSize: 14,
        letterSpacing: 1.2,
        fontWeight: FontWeight.w700,
        color: Color.lerp(tokens.accentColor, Colors.white, 0.6),
      ),
    );
    return Container(
      padding: EdgeInsets.all(compact ? 16 : 26),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          colors: [
            tokens.accentColor.withAlpha(70),
            colors.last.withAlpha(36),
          ],
        ),
        border: Border.all(color: tokens.accentColor.withAlpha(110)),
      ),
      // Two buttons need room: stack them under the answer unless very wide.
      child: compact ||
              (actions.length > 1 && MediaQuery.sizeOf(context).width < 1400)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [avatar, const SizedBox(width: 12), label]),
                const SizedBox(height: 10),
                sentence,
                if (actions.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Wrap(spacing: 14, runSpacing: 12, children: actions),
                ],
              ],
            )
          : Row(
              children: [
                avatar,
                const SizedBox(width: 24),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [label, const SizedBox(height: 6), sentence],
                  ),
                ),
                for (final action in actions) ...[
                  const SizedBox(width: 18),
                  action,
                ],
              ],
            ),
    );
  }

  static String _playVerb(AiMediaMatch match) =>
      match.mediaType == 'channel' ? 'Watch' : 'Play';

  Widget _row(String title, List<AiMediaMatch> items, bool compact) {
    if (items.isEmpty) return const SizedBox.shrink();
    final cardWidth = compact ? 168.0 : 260.0;
    final imageHeight = compact ? 96.0 : 140.0;
    return Padding(
      padding: EdgeInsets.only(top: compact ? 20 : 30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: compact ? 18 : 26,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: imageHeight + (compact ? 62 : 74),
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              itemCount: items.length,
              separatorBuilder: (_, _) => SizedBox(width: compact ? 12 : 20),
              itemBuilder: (context, index) => SizedBox(
                width: cardWidth,
                child: _ResultCard(
                  match: items[index],
                  imageHeight: imageHeight,
                  compact: compact,
                  onOpen: () => unawaited(widget.onOpen(items[index])),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.match,
    required this.imageHeight,
    required this.compact,
    required this.onOpen,
  });

  final AiMediaMatch match;
  final double imageHeight;
  final bool compact;
  final VoidCallback onOpen;

  (String, Color, IconData) get _badge => switch (match.mediaType) {
    'channel' => ('LIVE', const Color(0xFFDC2626), Icons.live_tv_rounded),
    'series' => ('Show', const Color(0xFF7C3AED), Icons.tv_rounded),
    'music' => ('Song', const Color(0xFFDB2777), Icons.music_note_rounded),
    _ => ('Movie', const Color(0xFF2563EB), Icons.movie_outlined),
  };

  String get _subtitle {
    final overview = (match.overview ?? '').split('|').first.split('•').first.trim();
    if (match.mediaType == 'channel') return overview;
    if (match.mediaType == 'music') return overview;
    return match.year?.toString() ?? '';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final (label, color, icon) = _badge;
    final poster = match.posterUrl?.trim() ?? '';
    final placeholder = Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color.withAlpha(200), tokens.panelColor],
        ),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: compact ? 34 : 46, color: Colors.white.withAlpha(220)),
    );
    return MillitopFocusable(
      borderRadius: 16,
      semanticLabel: '$label: ${match.title}',
      onPressed: onOpen,
      child: Container(
        color: Colors.white.withAlpha(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: imageHeight,
              width: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (poster.isEmpty)
                    placeholder
                  else
                    NetImage(
                      poster,
                      fit: match.mediaType == 'channel'
                          ? BoxFit.contain
                          : BoxFit.cover,
                      alignment: Alignment.topCenter,
                      errorBuilder: (_, _, _) => placeholder,
                    ),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        label,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
              child: Text(
                match.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 15 : 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 0),
              child: Text(
                _subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 13 : 15,
                  color: tokens.mutedColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
