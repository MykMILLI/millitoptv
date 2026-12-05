import 'dart:async';

import 'package:flutter/material.dart';

import '../features/millitop_ai/mavae_study.dart';
import '../widgets/mavae_mark.dart';

String _problem(Object error) => error.toString().replaceFirst(
  RegExp(r'^(Bad state|Exception|StateError): '),
  '',
);

/// Mavae's stories, books read aloud, and classes, for one profile.
class MavaeStoriesScreen extends StatefulWidget {
  const MavaeStoriesScreen({
    super.key,
    required this.profileId,
    this.learn = false,
    this.prompt,
    this.api,
  });
  final int profileId;

  /// Opens on Learn (classes) rather than Stories.
  final bool learn;

  /// What was asked for ("a story about a brave turtle"), to start with.
  final String? prompt;
  final MavaeStudyApi? api;

  @override
  State<MavaeStoriesScreen> createState() => _MavaeStoriesScreenState();
}

class _MavaeStoriesScreenState extends State<MavaeStoriesScreen> {
  late final MavaeStudyApi _api =
      widget.api ?? DeviceMavaeStudy(profileId: widget.profileId);

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: widget.learn ? 1 : 0,
      child: Scaffold(
        appBar: AppBar(
          title: const Row(
            children: [
              MavaeMark(size: 24),
              SizedBox(width: 10),
              Text('Stories & learning with Mavae'),
            ],
          ),
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.auto_stories), text: 'Stories'),
              Tab(icon: Icon(Icons.school), text: 'Learn'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _StoriesTab(api: _api, prompt: widget.learn ? null : widget.prompt),
            _LearnTab(api: _api, subject: widget.learn ? widget.prompt : null),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ stories
class _StoriesTab extends StatefulWidget {
  const _StoriesTab({required this.api, this.prompt});
  final MavaeStudyApi api;
  final String? prompt;
  @override
  State<_StoriesTab> createState() => _StoriesTabState();
}

class _StoriesTabState extends State<_StoriesTab> {
  late final TextEditingController _about = TextEditingController(
    text: _cleanPrompt(widget.prompt),
  );
  int _minutes = 10;
  bool _forKids = true;
  bool _busy = false;
  String? _status;
  List<Map<String, dynamic>> _stories = const [];
  List<Map<String, dynamic>> _books = const [];
  bool _loading = true;

  static String _cleanPrompt(String? text) {
    final t = (text ?? '').trim();
    final about = RegExp(
      r'\b(?:about|where|with|of)\b\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(t)?.group(1);
    return (about ?? '').replaceAll(RegExp(r'[?.!]+$'), '').trim();
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _about.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        widget.api.call('story.list', {'voice': true}),
        widget.api.call('library'),
      ]);
      if (!mounted) return;
      setState(() {
        _stories = _maps(results[0]['stories']);
        _books = _maps(results[1]['books']);
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _status = _problem(error);
      });
    }
  }

  Future<void> _tell({required bool later}) async {
    final about = _about.text.trim();
    if (about.isEmpty) {
      setState(() => _status = 'Tell Mavae what the story should be about.');
      return;
    }
    setState(() {
      _busy = true;
      _status = later
          ? 'Mavae is writing it and getting her voice ready…'
          : 'Mavae is thinking up your story…';
    });
    try {
      final reply = await widget.api.call('story.start', {
        'prompt': about,
        'minutes': _minutes,
        'audience': _forKids ? 'kids' : 'adults',
        if (later) 'later': true,
      });
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = later
            ? '"${reply['story']?['title'] ?? 'Your story'}" will be ready to play at bedtime.'
            : null;
      });
      if (!later) await _open(reply);
      unawaited(_load());
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = _problem(error);
        });
      }
    }
  }

  Future<void> _open(Map<String, dynamic> reply) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MavaeStoryPlayerScreen(api: widget.api, opening: reply),
      ),
    );
    if (mounted) unawaited(_load());
  }

  Future<void> _openStory(String storyId, {bool fromStart = false}) async {
    setState(() => _busy = true);
    try {
      var part = 0;
      if (!fromStart) {
        final saved = await widget.api.call('story.get', {'storyId': storyId});
        part = (saved['position'] as num?)?.toInt() ?? 0;
      }
      final reply = await widget.api.call('story.next', {
        'storyId': storyId,
        'part': part < 0 ? 0 : part,
      });
      if (!mounted) return;
      setState(() => _busy = false);
      await _open(reply);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = _problem(error);
        });
      }
    }
  }

  Future<void> _readBook(String bookId) async {
    setState(() {
      _busy = true;
      _status = 'Opening the book…';
    });
    try {
      final reply = await widget.api.call('book.read', {'bookId': bookId});
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = null;
      });
      await _open(reply);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = _problem(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final told = _stories.where((s) => s['kind'] != 'book').toList();
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('A new story', style: theme.textTheme.titleLarge),
                const SizedBox(height: 4),
                const Text(
                  'Mavae makes it up just for you — or ask for a classic by name. She can stop for questions and pick up where she left off.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _about,
                  autofocus: widget.prompt != null,
                  minLines: 1,
                  maxLines: 3,
                  maxLength: 600,
                  decoration: const InputDecoration(
                    labelText: 'What should it be about?',
                    hintText:
                        'A brave little turtle who wants to see the ocean',
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('How long:'),
                    for (final m in const [3, 5, 10, 20, 30, 45, 60])
                      ChoiceChip(
                        label: Text('$m min'),
                        selected: _minutes == m,
                        onSelected: _busy
                            ? null
                            : (_) => setState(() => _minutes = m),
                      ),
                    const SizedBox(width: 12),
                    FilterChip(
                      label: const Text('For kids'),
                      selected: _forKids,
                      onSelected: _busy
                          ? null
                          : (v) => setState(() => _forKids = v),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _busy ? null : () => _tell(later: false),
                      icon: const Icon(Icons.record_voice_over),
                      label: const Text('Tell it now'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _busy ? null : () => _tell(later: true),
                      icon: const Icon(Icons.bedtime),
                      label: const Text('Get it ready for bedtime'),
                    ),
                  ],
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: LinearProgressIndicator(),
                  ),
                if (_status != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_status!),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            ),
          ),
        if (told.isNotEmpty) ...[
          Text('Her stories', style: theme.textTheme.titleMedium),
          for (final s in told)
            ListTile(
              leading: const Icon(Icons.auto_stories),
              title: Text('${s['title'] ?? 'A story'}'),
              subtitle: Text(_storySubtitle(s)),
              onTap: _busy ? null : () => _openStory('${s['id']}'),
              trailing: IconButton(
                tooltip: 'From the beginning',
                icon: const Icon(Icons.replay),
                onPressed: _busy
                    ? null
                    : () => _openStory('${s['id']}', fromStart: true),
              ),
            ),
        ],
        if (_books.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Books she can read', style: theme.textTheme.titleMedium),
          for (final b in _books)
            ListTile(
              leading: const Icon(Icons.menu_book),
              title: Text('${b['title'] ?? 'A book'}'),
              subtitle: Text(
                [
                  if (b['author'] != null) '${b['author']}',
                  'Read aloud',
                ].join(' · '),
              ),
              onTap: _busy ? null : () => _readBook('${b['id']}'),
            ),
        ],
        if (!_loading && told.isEmpty && _books.isEmpty)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text(
              'Stories Mavae tells are kept here so you can hear them again. Add books for her to read in Drive → Study or Home Hub’s Kids’ corner.',
            ),
          ),
      ],
    );
  }

  static String _storySubtitle(Map<String, dynamic> s) {
    final voice = s['voice'];
    final ready = voice is Map
        ? (voice['ready'] == true
              ? 'Ready to play'
              : 'Voice ${voice['percent'] ?? 0}% ready')
        : null;
    return [
      if (s['minutes'] != null) 'About ${s['minutes']} min',
      ?ready,
    ].join(' · ');
  }
}

List<Map<String, dynamic>> _maps(Object? raw) => raw is List
    ? [
        for (final x in raw)
          if (x is Map) Map<String, dynamic>.from(x),
      ]
    : const [];

// ------------------------------------------------------------- story player
class MavaeStoryPlayerScreen extends StatefulWidget {
  const MavaeStoryPlayerScreen({
    super.key,
    required this.api,
    required this.opening,
    this.reader,
  });

  /// What story.start / story.next / book.read answered.
  final Map<String, dynamic> opening;
  final MavaeStudyApi api;
  final MavaeStoryReader? reader;

  @override
  State<MavaeStoryPlayerScreen> createState() => _MavaeStoryPlayerScreenState();
}

class _MavaeStoryPlayerScreenState extends State<MavaeStoryPlayerScreen> {
  late final Map<String, dynamic> _story = Map<String, dynamic>.from(
    widget.opening['story'] as Map? ?? const {},
  );
  late final MavaeStoryReader _reader =
      widget.reader ??
      MavaeStoryReader(
        api: widget.api,
        storyId: '${_story['id']}',
        lines: mavaeStoryLines(widget.opening['part']),
        part:
            (widget.opening['part'] is Map
                ? (widget.opening['part'] as Map)['position'] as int?
                : null) ??
            0,
        hasMore: widget.opening['has_more'] == true,
      );
  final MavaeReadAloud _answerVoice = MavaeReadAloud();
  String? _answer;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _reader.onChange = () {
      if (mounted) setState(() {});
    };
    if (widget.opening['done'] == true) {
      _reader.endText = '${widget.opening['say'] ?? 'The end.'}';
      _reader.state = MavaeReaderState.done;
    } else {
      unawaited(_reader.play());
    }
  }

  @override
  void dispose() {
    _reader.onChange = null;
    unawaited(_reader.stop());
    unawaited(_answerVoice.stop());
    super.dispose();
  }

  Future<void> _ask() async {
    final wasPlaying =
        _reader.state == MavaeReaderState.playing ||
        _reader.state == MavaeReaderState.preparing;
    await _reader.pause();
    if (!mounted) return;
    final question = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final field = TextEditingController();
        return AlertDialog(
          title: const Text('Ask Mavae'),
          content: TextField(
            controller: field,
            autofocus: true,
            maxLength: 1000,
            decoration: const InputDecoration(
              hintText: 'Why did the turtle go at night?',
            ),
            onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(field.text),
              child: const Text('Ask'),
            ),
          ],
        );
      },
    );
    if (question == null || question.trim().isEmpty) {
      if (wasPlaying && mounted) unawaited(_reader.play());
      return;
    }
    setState(() {
      _asking = true;
      _answer = null;
    });
    try {
      final reply = await widget.api.call('story.ask', {
        'storyId': '${_story['id']}',
        'question': question.trim(),
      });
      if (!mounted) return;
      final answer = '${reply['answer'] ?? ''}'.trim();
      setState(() {
        _asking = false;
        _answer = answer;
      });
      await _answerVoice.read([answer]);
    } catch (error) {
      if (mounted) {
        setState(() {
          _asking = false;
          _answer = _problem(error);
        });
      }
    }
  }

  Future<void> _continue() async {
    await _answerVoice.stop();
    setState(() => _answer = null);
    unawaited(_reader.play());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final line = _reader.current;
    final state = _reader.state;
    final playing =
        state == MavaeReaderState.playing ||
        state == MavaeReaderState.preparing;
    final cast =
        (_story['cast'] as List?)
            ?.whereType<Map>()
            .map((c) => '${c['name']}')
            .where((n) => n.isNotEmpty)
            .toList() ??
        const [];
    final total = (_story['parts_total'] as num?)?.toInt() ?? 1;
    return Scaffold(
      appBar: AppBar(title: Text('${_story['title'] ?? 'A story'}')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (cast.isNotEmpty)
              Text(
                'With ${cast.join(', ')}',
                style: theme.textTheme.bodyMedium,
              ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: total <= 0
                  ? null
                  : ((_reader.part +
                                (_reader.lines.isEmpty
                                    ? 0
                                    : _reader.line / _reader.lines.length)) /
                            total)
                        .clamp(0.0, 1.0),
            ),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  child: switch (state) {
                    MavaeReaderState.preparing => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 16),
                        Text(
                          _reader.waitSeconds > 90
                              ? 'Mavae is getting her voice ready — about ${(_reader.waitSeconds / 60).ceil()} minutes, so it plays all the way through.'
                              : 'Mavae is getting her voice ready…',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium,
                        ),
                      ],
                    ),
                    MavaeReaderState.done => Text(
                      _reader.endText ?? 'The end.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium,
                    ),
                    MavaeReaderState.failed => Text(
                      _reader.error ?? 'Something went wrong.',
                      textAlign: TextAlign.center,
                    ),
                    _ => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (line?.speaker != null)
                          Text(
                            line!.speaker!,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        Text(
                          line?.text ?? '',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineSmall,
                        ),
                      ],
                    ),
                  },
                ),
              ),
            ),
            if (_asking) const LinearProgressIndicator(),
            if (_answer != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      const MavaeMark(size: 28),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _answer!,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                if (_answer != null)
                  FilledButton.icon(
                    autofocus: true,
                    onPressed: _continue,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Keep going'),
                  )
                else if (state != MavaeReaderState.done)
                  FilledButton.icon(
                    autofocus: true,
                    onPressed: () => playing ? _reader.pause() : _reader.play(),
                    icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                    label: Text(
                      playing
                          ? 'Pause'
                          : (state == MavaeReaderState.failed
                                ? 'Try again'
                                : 'Play'),
                    ),
                  ),
                if (state != MavaeReaderState.done)
                  OutlinedButton.icon(
                    onPressed: _asking ? null : _ask,
                    icon: const Icon(Icons.question_answer),
                    label: const Text('Ask a question'),
                  ),
                OutlinedButton.icon(
                  onPressed: () async {
                    await _reader.stop();
                    try {
                      final reply = await widget.api.call('story.next', {
                        'storyId': '${_story['id']}',
                        'part': 0,
                      });
                      _reader
                        ..lines = mavaeStoryLines(reply['part'])
                        ..part = 0
                        ..line = 0
                        ..hasMore = reply['has_more'] == true;
                      unawaited(_reader.play());
                    } catch (error) {
                      if (mounted) setState(() => _answer = _problem(error));
                    }
                  },
                  icon: const Icon(Icons.replay),
                  label: const Text('From the beginning'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// -------------------------------------------------------------------- learn
class _LearnTab extends StatefulWidget {
  const _LearnTab({required this.api, this.subject});
  final MavaeStudyApi api;
  final String? subject;
  @override
  State<_LearnTab> createState() => _LearnTabState();
}

class _LearnTabState extends State<_LearnTab> {
  late final TextEditingController _subject = TextEditingController(
    text: _cleanSubject(widget.subject),
  );
  final TextEditingController _level = TextEditingController();
  List<Map<String, dynamic>> _courses = const [];
  bool _loading = true;
  bool _busy = false;
  String? _status;

  static String _cleanSubject(String? text) {
    final m = RegExp(
      r'\b(?:teach (?:me|us|him|her|them)|learn(?: about)?|tutor (?:me|us) (?:in|on)|class (?:on|about)|course (?:on|about))\s+(.+)$',
      caseSensitive: false,
    ).firstMatch((text ?? '').trim());
    return (m?.group(1) ?? '').replaceAll(RegExp(r'[?.!]+$'), '').trim();
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _subject.dispose();
    _level.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final library = await widget.api.call('library');
      if (mounted) {
        setState(() {
          _courses = _maps(library['courses']);
          _loading = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _status = _problem(error);
        });
      }
    }
  }

  Future<void> _create({String? framework}) async {
    final subject = _subject.text.trim();
    if (subject.isEmpty) {
      setState(() => _status = 'Tell Mavae what you want to learn.');
      return;
    }
    setState(() {
      _busy = true;
      _status =
          'Mavae is planning your class and syllabus. This takes a minute…';
    });
    try {
      final reply = await widget.api.call('course.create', {
        'subject': subject,
        if (_level.text.trim().isNotEmpty) 'level': _level.text.trim(),
        'framework': ?framework,
      });
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = null;
      });
      if (reply['ask'] == 'framework') {
        final chosen = await _askFramework(reply);
        if (chosen != null && mounted) await _create(framework: chosen);
        return;
      }
      await _openCourse('${reply['course']?['id']}');
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = _problem(error);
        });
      }
    }
  }

  /// Grown-ups choose how the class is set up: college-style or professional.
  Future<String?> _askFramework(Map<String, dynamic> reply) {
    final options = _maps(reply['options']);
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(
          '${reply['question'] ?? 'How should I set up this class?'}',
        ),
        children: [
          for (final (i, o) in options.indexed)
            ListTile(
              autofocus: i == 0,
              onTap: () => Navigator.of(dialogContext).pop('${o['value']}'),
              title: Text('${o['label']}'),
              subtitle: Text('${o['detail'] ?? ''}'),
            ),
        ],
      ),
    );
  }

  Future<void> _openCourse(String id) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => MavaeCourseScreen(api: widget.api, courseId: id),
      ),
    );
    if (mounted) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Learn something new', style: theme.textTheme.titleLarge),
                const SizedBox(height: 4),
                const Text(
                  'Mavae plans a class from what you give her (a bigger subject or book means more, longer lessons), teaches each lesson at your pace, answers questions and checks what you learned. School grades follow Ohio\'s Learning Standards; grown-up classes are set up like a college or professional course. Progress and report cards are also in Drive → Study.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _subject,
                  autofocus: widget.subject != null,
                  maxLength: 600,
                  decoration: const InputDecoration(
                    labelText: 'What do you want to learn?',
                    hintText:
                        'Fractions, the solar system, Spanish for travel…',
                  ),
                ),
                TextField(
                  controller: _level,
                  maxLength: 80,
                  decoration: const InputDecoration(
                    labelText: 'Level (optional)',
                    hintText: '2nd grade, high school, beginner…',
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _busy ? null : () => _create(),
                  icon: const Icon(Icons.school),
                  label: const Text('Plan my class'),
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: LinearProgressIndicator(),
                  ),
                if (_status != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_status!),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        if (_loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(),
            ),
          ),
        if (_courses.isNotEmpty)
          Text('Classes', style: theme.textTheme.titleMedium),
        for (final c in _courses)
          ListTile(
            leading: const Icon(Icons.class_),
            title: Text('${c['title'] ?? 'A class'}'),
            subtitle: Text(
              [
                if (c['level'] != null) '${c['level']}',
                if (c['subject'] != null) '${c['subject']}',
              ].join(' · '),
            ),
            onTap: _busy ? null : () => _openCourse('${c['id']}'),
          ),
      ],
    );
  }
}

/// A class: its syllabus and lessons.
class MavaeCourseScreen extends StatefulWidget {
  const MavaeCourseScreen({
    super.key,
    required this.api,
    required this.courseId,
  });
  final MavaeStudyApi api;
  final String courseId;
  @override
  State<MavaeCourseScreen> createState() => _MavaeCourseScreenState();
}

class _MavaeCourseScreenState extends State<MavaeCourseScreen> {
  Map<String, dynamic>? _data;
  String? _error;
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final data = await widget.api.call('course.get', {
        'courseId': widget.courseId,
      });
      if (!mounted) return;
      setState(() => _data = data);
      // While Mavae is still writing the class, look again every 20 seconds.
      final state = (data['build'] as Map?)?['state'];
      _refresh?.cancel();
      if (state == 'planning' || state == 'lessons' || state == 'plans') {
        _refresh = Timer(const Duration(seconds: 20), () => unawaited(_load()));
      }
    } catch (error) {
      if (mounted) setState(() => _error = _problem(error));
    }
  }

  Future<void> _rebuild() async {
    try {
      final data = await widget.api.call('course.rebuild', {
        'courseId': widget.courseId,
      });
      if (mounted) setState(() => _data = data);
      unawaited(_load());
    } catch (error) {
      if (mounted) setState(() => _error = _problem(error));
    }
  }

  String? _buildText(Map? build) => switch (build?['state']) {
    'planning' =>
      'Mavae is planning the syllabus: the framework, outcomes and how many lessons this class needs. It appears here in a minute or two.',
    'lessons' =>
      'Mavae is writing the lessons: ${build!['lessons_written']} of ${build['lessons_planned']} so far.',
    'plans' =>
      'Mavae is writing lesson plans: ${build!['plans_ready']} of ${build['lessons_written']} ready. Open any lesson and she writes that one next.',
    'failed' =>
      'Mavae stopped while writing this class (${build!['error'] ?? 'an error'}).',
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final course = _data?['course'] as Map?;
    final lessons = _maps(_data?['lessons']);
    final build = _data?['build'] as Map?;
    final buildText = _buildText(build);
    return Scaffold(
      appBar: AppBar(title: Text('${course?['title'] ?? 'Class'}')),
      body: _data == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Text(_error!),
            )
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (course?['description'] != null)
                  Text(
                    '${course!['description']}',
                    style: theme.textTheme.bodyLarge,
                  ),
                const SizedBox(height: 8),
                if (buildText != null)
                  Card(
                    child: ListTile(
                      leading: build?['state'] == 'failed'
                          ? const Icon(Icons.error_outline)
                          : const SizedBox.square(
                              dimension: 24,
                              child: CircularProgressIndicator(strokeWidth: 3),
                            ),
                      title: Text(buildText),
                      trailing: build?['state'] == 'failed'
                          ? TextButton(
                              onPressed: _rebuild,
                              child: const Text('Try again'),
                            )
                          : null,
                    ),
                  ),
                ExpansionTile(
                  title: const Text('Syllabus'),
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: SelectableText('${_data?['syllabus_text'] ?? ''}'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text('Lessons', style: theme.textTheme.titleMedium),
                for (final (i, l) in lessons.indexed)
                  ListTile(
                    autofocus:
                        i == lessons.indexWhere((x) => x['status'] != 'done'),
                    leading: Icon(switch (l['status']) {
                      'done' => Icons.check_circle,
                      'reteach' => Icons.refresh,
                      'started' => Icons.play_circle_outline,
                      _ => Icons.circle_outlined,
                    }),
                    title: Text(
                      '${(l['position'] as num? ?? i) + 1}. ${l['title']}',
                    ),
                    subtitle: Text(
                      [
                        if (l['unit'] != null) '${l['unit']}',
                        switch (l['status']) {
                          'done' => 'Done',
                          'reteach' => 'Let’s go over it again',
                          'started' => 'Started',
                          _ => 'Not started',
                        },
                        if ((l['standards'] as List?)?.isNotEmpty ?? false)
                          (l['standards'] as List).join(', '),
                      ].join(' · '),
                    ),
                    trailing:
                        course?['syllabus'] is Map &&
                            (course!['syllabus'] as Map)['framework'] != null
                        ? TextButton.icon(
                            icon: Icon(
                              l['has_plan'] == true
                                  ? Icons.assignment
                                  : Icons.hourglass_empty,
                            ),
                            label: const Text('Lesson plan'),
                            onPressed: () => Navigator.of(context).push<void>(
                              MaterialPageRoute<void>(
                                builder: (_) => MavaeLessonPlanScreen(
                                  api: widget.api,
                                  lessonId: '${l['id']}',
                                  title: '${l['title']}',
                                ),
                              ),
                            ),
                          )
                        : null,
                    onTap: () async {
                      await Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => MavaeLessonScreen(
                            api: widget.api,
                            lessonId: '${l['id']}',
                            title: '${l['title']}',
                          ),
                        ),
                      );
                      if (mounted) unawaited(_load());
                    },
                  ),
              ],
            ),
    );
  }
}

/// One lesson: Mavae teaches it (and reads it aloud), answers questions, and
/// checks understanding at the end; she re-teaches more gently if needed.
class MavaeLessonScreen extends StatefulWidget {
  const MavaeLessonScreen({
    super.key,
    required this.api,
    required this.lessonId,
    required this.title,
    this.voice,
  });
  final MavaeStudyApi api;
  final String lessonId;
  final String title;
  final MavaeReadAloud? voice;
  @override
  State<MavaeLessonScreen> createState() => _MavaeLessonScreenState();
}

class _MavaeLessonScreenState extends State<MavaeLessonScreen> {
  late final MavaeReadAloud _voice = widget.voice ?? MavaeReadAloud();
  Map<String, dynamic>? _lesson;
  String? _error;
  int _reading = -1;
  final Map<String, String> _answers = {};
  final List<Map<String, String>> _history = [];
  Map<String, dynamic>? _result;
  bool _busy = false;
  String? _waiting;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    unawaited(_voice.stop());
    super.dispose();
  }

  Future<void> _start({String? pace}) async {
    setState(() {
      _lesson = null;
      _error = null;
      _result = null;
      _answers.clear();
    });
    try {
      final data = await mavaeWhenReady(
        widget.api,
        'lesson.start',
        {'lessonId': widget.lessonId, 'pace': ?pace},
        onWaiting: (message) {
          if (mounted) setState(() => _waiting = message);
        },
        cancelled: () => !mounted,
      );
      if (mounted && data != null) setState(() => _lesson = data);
    } catch (error) {
      if (mounted) setState(() => _error = _problem(error));
    }
  }

  List<String> _paragraphs() {
    final c = _lesson?['content'] as Map? ?? const {};
    return [
      '${c['hook'] ?? ''}',
      for (final s
          in (c['sections'] as List? ?? const []).whereType<Map>()) ...[
        '${s['heading'] ?? ''}. ${s['body'] ?? ''}',
        if ('${s['example'] ?? ''}'.trim().isNotEmpty)
          'For example: ${s['example']}',
      ],
      if ('${c['activity'] ?? ''}'.trim().isNotEmpty)
        'Try this: ${c['activity']}',
      '${c['summary'] ?? ''}',
    ].where((p) => p.trim().isNotEmpty).toList();
  }

  Future<void> _readAloud() async {
    if (_voice.speaking) {
      await _voice.stop();
      setState(() => _reading = -1);
      return;
    }
    await _voice.read(
      _paragraphs(),
      onLine: (i) {
        if (mounted) setState(() => _reading = i);
      },
    );
  }

  Future<void> _ask() async {
    final question = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final field = TextEditingController();
        return AlertDialog(
          title: const Text('Ask Mavae about this lesson'),
          content: TextField(
            controller: field,
            autofocus: true,
            maxLength: 4000,
            onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(field.text),
              child: const Text('Ask'),
            ),
          ],
        );
      },
    );
    if (question == null || question.trim().isEmpty || !mounted) return;
    await _voice.stop();
    setState(() {
      _busy = true;
      _history.add({'role': 'user', 'text': question.trim()});
    });
    try {
      final reply = await widget.api.call('lesson.ask', {
        'lessonId': widget.lessonId,
        'question': question.trim(),
        'history': _history.take(10).toList(),
      });
      final answer = '${reply['answer'] ?? ''}'.trim();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _history.add({'role': 'assistant', 'text': answer});
      });
      unawaited(_voice.read([answer]));
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _history.add({'role': 'assistant', 'text': _problem(error)});
        });
      }
    }
  }

  Future<void> _check() async {
    setState(() => _busy = true);
    try {
      final result = await widget.api.call('lesson.check', {
        'lessonId': widget.lessonId,
        'answers': _answers,
      });
      if (!mounted) return;
      setState(() {
        _busy = false;
        _result = result;
      });
      final next = result['next'];
      unawaited(
        _voice.read([
          'You scored ${result['score']} percent.',
          if (next is Map && next['say'] != null) '${next['say']}',
        ]),
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _problem(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = _lesson?['content'] as Map?;
    final paragraphs = _lesson == null ? const <String>[] : _paragraphs();
    final questions = _maps(content?['check']);
    final results = {
      for (final r in _maps(_result?['results'])) '${r['id']}': r,
    };
    final next = _result?['next'];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (_lesson != null)
            TextButton.icon(
              autofocus: true,
              onPressed: _readAloud,
              icon: Icon(
                _voice.speaking ? Icons.stop : Icons.record_voice_over,
              ),
              label: Text(_voice.speaking ? 'Stop reading' : 'Read it to me'),
            ),
          if (_lesson != null)
            TextButton.icon(
              onPressed: _busy ? null : _ask,
              icon: const Icon(Icons.question_answer),
              label: const Text('Ask'),
            ),
        ],
      ),
      body: _lesson == null
          ? Center(
              child: _error != null
                  ? Text(_error!)
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 12),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Text(
                            _waiting ?? 'Mavae is preparing your lesson…',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
            )
          : ListView(
              padding: const EdgeInsets.all(24),
              children: [
                if (((_lesson?['lesson'] as Map?)?['standards'] as List?)
                        ?.isNotEmpty ??
                    false)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      'Standards: ${_maps((_lesson!['lesson'] as Map)['standards']).map((s) => s['code']).join(', ')}',
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                for (final (i, p) in paragraphs.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      p,
                      style: theme.textTheme.titleMedium?.copyWith(
                        backgroundColor: i == _reading
                            ? theme.colorScheme.primaryContainer
                            : null,
                      ),
                    ),
                  ),
                for (final m in _history)
                  ListTile(
                    leading: m['role'] == 'user'
                        ? const Icon(Icons.person)
                        : const MavaeMark(size: 24),
                    title: Text(m['text'] ?? ''),
                  ),
                if (_busy) const LinearProgressIndicator(),
                const Divider(height: 32),
                Text(
                  'Check your understanding',
                  style: theme.textTheme.titleLarge,
                ),
                for (final q in questions) ...[
                  const SizedBox(height: 12),
                  Text('${q['prompt']}', style: theme.textTheme.titleMedium),
                  if (q['type'] == 'short')
                    TextField(
                      enabled: _result == null,
                      onChanged: (v) => _answers['${q['id']}'] = v,
                      decoration: const InputDecoration(
                        hintText: 'Your answer',
                      ),
                    )
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final choice
                            in (q['choices'] as List? ?? const []).map(
                              (c) => '$c',
                            ))
                          ChoiceChip(
                            label: Text(choice),
                            selected: _answers['${q['id']}'] == choice,
                            onSelected: _result != null
                                ? null
                                : (_) => setState(
                                    () => _answers['${q['id']}'] = choice,
                                  ),
                          ),
                      ],
                    ),
                  if (results['${q['id']}'] != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '${results['${q['id']}']!['feedback'] ?? ''}',
                        style: TextStyle(
                          color:
                              (results['${q['id']}']!['credit'] as num? ?? 0) >=
                                  1
                              ? Colors.green
                              : theme.colorScheme.error,
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 16),
                if (_result == null)
                  FilledButton(
                    onPressed: _busy ? null : _check,
                    child: const Text('Check my answers'),
                  )
                else ...[
                  Text(
                    'Score: ${_result!['score']}%',
                    style: theme.textTheme.headlineSmall,
                  ),
                  if (next is Map && next['say'] != null)
                    Text('${next['say']}'),
                  const SizedBox(height: 8),
                  if (next is Map &&
                      next['action'] == 'lesson.start' &&
                      next['lessonId'] == widget.lessonId)
                    FilledButton(
                      onPressed: () => _start(),
                      child: const Text('Go over it again'),
                    )
                  else if (next is Map && next['action'] == 'lesson.start')
                    FilledButton(
                      onPressed: () => Navigator.of(context).pushReplacement(
                        MaterialPageRoute<void>(
                          builder: (_) => MavaeLessonScreen(
                            api: widget.api,
                            lessonId: '${next['lessonId']}',
                            title: '${next['title'] ?? 'Next lesson'}',
                          ),
                        ),
                      ),
                      child: const Text('Next lesson'),
                    )
                  else
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Back to the class'),
                    ),
                ],
              ],
            ),
    );
  }
}

/// A full lesson plan: standards, objectives, materials and timed sequence,
/// differentiation (IEP/ELL), assessment with its rubric, evidence of mastery,
/// teaching notes and sources.
class MavaeLessonPlanScreen extends StatefulWidget {
  const MavaeLessonPlanScreen({
    super.key,
    required this.api,
    required this.lessonId,
    required this.title,
  });
  final MavaeStudyApi api;
  final String lessonId;
  final String title;
  @override
  State<MavaeLessonPlanScreen> createState() => _MavaeLessonPlanScreenState();
}

class _MavaeLessonPlanScreenState extends State<MavaeLessonPlanScreen> {
  Map<String, dynamic>? _plan;
  String? _waiting;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final reply = await mavaeWhenReady(
        widget.api,
        'lesson.plan',
        {'lessonId': widget.lessonId},
        onWaiting: (message) {
          if (mounted) setState(() => _waiting = message);
        },
        cancelled: () => !mounted,
      );
      if (mounted && reply != null) {
        setState(() => _plan = Map<String, dynamic>.from(reply['plan'] as Map));
      }
    } catch (error) {
      if (mounted) setState(() => _error = _problem(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = _plan;
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 6),
      child: Text(text, style: theme.textTheme.titleLarge),
    );
    Widget bullets(Iterable<String> items) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text('•  $item', style: theme.textTheme.bodyLarge),
          ),
      ],
    );
    List<String> strings(Object? raw) =>
        raw is List ? [for (final x in raw) '$x'] : const [];
    final diff = p?['differentiation'] as Map? ?? const {};
    final summative = p?['summative'] as Map? ?? const {};
    return Scaffold(
      appBar: AppBar(title: Text('Lesson plan: ${widget.title}')),
      body: p == null
          ? Center(
              child: _error != null
                  ? Text(_error!)
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 12),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Text(
                            _waiting ?? 'Opening the lesson plan…',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
            )
          : ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Text(
                  '${p['minutes']} minutes',
                  style: theme.textTheme.labelLarge,
                ),
                heading('1. Standards addressed'),
                bullets(
                  _maps(p['standards']).isEmpty
                      ? ['None catalogued for this lesson.']
                      : _maps(
                          p['standards'],
                        ).map((s) => '${s['code']}: ${s['text']}'),
                ),
                heading('2. Objectives'),
                bullets(strings(p['objectives'])),
                heading('3. Materials and instruction sequence'),
                bullets(strings(p['materials'])),
                for (final s in _maps(p['sequence']))
                  ListTile(
                    leading: Text('${s['minutes']} min'),
                    title: Text('${s['phase']}'),
                    subtitle: Text('${s['activity']}'),
                  ),
                heading('4. Differentiation and accommodations'),
                Text('IEP', style: theme.textTheme.titleMedium),
                bullets(strings(diff['iep'])),
                Text('English learners', style: theme.textTheme.titleMedium),
                bullets(strings(diff['ell'])),
                Text('Extension', style: theme.textTheme.titleMedium),
                bullets(strings(diff['extension'])),
                heading('5. Assessment'),
                Text('Formative', style: theme.textTheme.titleMedium),
                bullets(
                  _maps(
                    p['formative'],
                  ).map((f) => '${f['check']} (${f['when']})'),
                ),
                Text(
                  'Summative: ${summative['task'] ?? ''}',
                  style: theme.textTheme.bodyLarge,
                ),
                for (final r in _maps(summative['rubric']))
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${r['criterion']}',
                            style: theme.textTheme.titleMedium,
                          ),
                          Text('Exemplary: ${r['exemplary']}'),
                          Text('Proficient: ${r['proficient']}'),
                          Text('Developing: ${r['developing']}'),
                          Text('Beginning: ${r['beginning']}'),
                        ],
                      ),
                    ),
                  ),
                heading('6. Evidence of mastery'),
                bullets(
                  _maps(
                    p['evidence'],
                  ).map((e) => '${e['objective']}: ${e['evidence']}'),
                ),
                heading('7. Teaching notes'),
                SelectableText(
                  '${p['teaching_notes'] ?? ''}',
                  style: theme.textTheme.bodyLarge,
                ),
                heading('Sources'),
                bullets(
                  _maps(p['sources']).isEmpty
                      ? ['None: general knowledge only. Check before teaching.']
                      : _maps(p['sources']).map(
                          (s) =>
                              '[${s['id']}] ${s['cite'] ?? s['title']}${s['url'] != null ? ' ${s['url']}' : ''}',
                        ),
                ),
              ],
            ),
    );
  }
}
