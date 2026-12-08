// Live TV's "Sports schedule": the same Game Day list as the home screen,
// bigger, plus picking teams. Choosing a live or upcoming game pops it back to
// Live TV, which finds the channel (Cleveland stations for CBS/ABC/NBC/FOX).
import 'package:millitop_tv/widgets/net_image.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../services/sports_service.dart';
import '../widgets/sports_scoreboards.dart';

class SportsScheduleScreen extends StatefulWidget {
  final int profileId;
  const SportsScheduleScreen({super.key, required this.profileId});

  @override
  State<SportsScheduleScreen> createState() => _SportsScheduleScreenState();
}

class _SportsScheduleScreenState extends State<SportsScheduleScreen> {
  SportsBoard? board;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    timer = Timer.periodic(const Duration(seconds: 60), (_) => unawaited(_load()));
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final next = await SportsService.instance.scores(widget.profileId);
    if (mounted) setState(() => board = next);
  }

  Future<void> _pickTeams() async {
    await showDialog<void>(context: context, builder: (_) => _TeamPicker(profileId: widget.profileId));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final b = board;
    Widget body;
    if (b == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (b.unavailable) {
      body = const Center(child: Text('Scores come from MILLITOP Home Hub, which isn\'t reachable right now.'));
    } else if (!b.found) {
      body = const Center(child: Text('This profile isn\'t linked to a Home Hub family member with the same name.'));
    } else {
      final groups = [
        ('Live now', b.games.where((g) => g.live).toList()),
        ('Coming up', b.games.where((g) => g.upcoming).toList()),
        ('Final', b.games.where((g) => g.finished).toList()),
      ].where((g) => g.$2.isNotEmpty);
      body = ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (b.follows.isEmpty) const Text('You aren\'t following any teams or players yet. Choose "My teams" and search for one.'),
          if (b.follows.isNotEmpty && b.games.isEmpty) const Text('No games today for your teams.'),
          for (final (title, games) in groups) ...[
            Padding(padding: const EdgeInsets.only(top: 8, bottom: 12), child: Text(title, style: Theme.of(context).textTheme.titleLarge)),
            Wrap(spacing: 16, runSpacing: 16, children: [
              for (final g in games)
                SizedBox(
                  height: 140,
                  child: SportsScoreboardTile(game: g, width: 300, onPressed: g.finished ? null : () => Navigator.of(context).pop(g)),
                ),
            ]),
          ],
          if (b.follows.isNotEmpty) ...[
            const SizedBox(height: 28),
            Text('Your teams', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [for (final f in b.follows) Chip(label: Text('${f.name} · ${f.leagueLabel}'))]),
          ],
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sports schedule'),
        actions: [
          TextButton.icon(onPressed: _pickTeams, icon: const Icon(Icons.star_outline), label: const Text('My teams')),
          IconButton(tooltip: 'Refresh', onPressed: () => unawaited(_load()), icon: const Icon(Icons.refresh)),
        ],
      ),
      body: body,
    );
  }
}

class _TeamPicker extends StatefulWidget {
  final int profileId;
  const _TeamPicker({required this.profileId});

  @override
  State<_TeamPicker> createState() => _TeamPickerState();
}

/// Type a team, player or league and the matches appear as you type, across
/// every league and tennis. With nothing typed, the leagues can still be browsed.
class _TeamPickerState extends State<_TeamPicker> {
  final controller = TextEditingController();
  Timer? debounce;
  int searchSeq = 0;
  List<SportsLeague>? leagues;
  SportsLeague? league;       // browsing one league
  List<SportsPick>? teams;    // that league's teams
  List<SportsResult>? results; // typed search results (null = not searching)
  bool searching = false;
  String error = '';

  @override
  void initState() {
    super.initState();
    SportsService.instance.leagues(widget.profileId).then((v) {
      if (mounted) setState(() => leagues = v);
    }, onError: (Object e) {
      if (mounted) setState(() => leagues = const []);
    });
  }

  @override
  void dispose() {
    debounce?.cancel();
    controller.dispose();
    super.dispose();
  }

  void _typed(String text) {
    debounce?.cancel();
    final q = text.trim();
    if (q.length < 2) {
      searchSeq++;
      setState(() { results = null; searching = false; error = ''; });
      return;
    }
    setState(() { searching = true; league = null; teams = null; });
    debounce = Timer(const Duration(milliseconds: 280), () => unawaited(_search(q)));
  }

  Future<void> _search(String q) async {
    final seq = ++searchSeq;
    try {
      final found = await SportsService.instance.search(widget.profileId, q);
      if (mounted && seq == searchSeq) setState(() { results = found; searching = false; error = ''; });
    } catch (_) {
      if (mounted && seq == searchSeq) setState(() { results = const []; searching = false; error = 'Search isn\'t available right now.'; });
    }
  }

  Future<void> _toggleResult(SportsResult r) async {
    final want = !r.following;
    setState(() => results = [for (final x in results ?? const <SportsResult>[]) x.id == r.id && x.league == r.league ? x.withFollowing(want) : x]);
    try {
      await SportsService.instance.followResult(widget.profileId, r, want);
    } catch (_) {
      if (mounted) {
        setState(() {
          error = 'Could not save that change.';
          results = [for (final x in results ?? const <SportsResult>[]) x.id == r.id && x.league == r.league ? x.withFollowing(!want) : x];
        });
      }
    }
  }

  Future<void> _open(SportsLeague l) async {
    setState(() { league = l; teams = null; error = ''; });
    try {
      final t = await SportsService.instance.teams(widget.profileId, l.key);
      if (mounted) setState(() => teams = t);
    } catch (_) {
      if (mounted) setState(() => error = 'Could not load teams.');
    }
  }

  Future<void> _toggle(SportsPick t) async {
    final l = league;
    if (l == null) return;
    await SportsService.instance.follow(widget.profileId, l.key, t, !t.following);
    if (mounted) {
      setState(() => teams = [for (final x in teams ?? const <SportsPick>[]) x.id == t.id ? SportsPick(x.id, x.name, x.abbr, x.logo, !x.following, x.rank) : x]);
    }
  }

  Widget _logo(String url) => url.isEmpty ? const SizedBox(width: 32, height: 32) : SizedBox(width: 32, height: 32, child: NetImage(url, errorBuilder: (_, _, _) => const SizedBox()));

  Widget _body() {
    if (results != null || searching) {
      final r = results;
      if (r == null) return const Center(child: CircularProgressIndicator());
      if (r.isEmpty) return Center(child: Text(error.isEmpty ? 'No teams or players match "${controller.text.trim()}".' : error));
      return ListView(children: [
        if (error.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(error)),
        for (final x in r)
          CheckboxListTile(
            value: x.following,
            onChanged: (_) => unawaited(_toggleResult(x)),
            title: Text(x.name),
            subtitle: Text([x.leagueLabel, if (x.rank.isNotEmpty) 'Ranked #${x.rank}'].join(' · ')),
            secondary: _logo(x.logo),
          ),
      ]);
    }
    final l = league;
    if (l != null) {
      if (error.isNotEmpty) return Center(child: Text(error));
      if (teams == null) return const Center(child: CircularProgressIndicator());
      return ListView(children: [
        for (final t in teams!)
          CheckboxListTile(value: t.following, onChanged: (_) => unawaited(_toggle(t)), title: Text(t.name), subtitle: t.rank.isEmpty ? null : Text('Ranked #${t.rank}'), secondary: _logo(t.logo)),
      ]);
    }
    if (leagues == null) return const Center(child: CircularProgressIndicator());
    return ListView(children: [
      for (final x in leagues!)
        ListTile(
          leading: Text(x.emoji, style: const TextStyle(fontSize: 22)),
          title: Text(x.label),
          subtitle: x.women || x.players ? Text([if (x.women) 'Women\'s', if (x.players) 'Follow players'].join(' · ')) : null,
          trailing: const Icon(Icons.chevron_right),
          onTap: () => unawaited(_open(x)),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l = league;
    return AlertDialog(
      title: Text(l == null ? 'My teams' : l.label),
      content: SizedBox(
        width: 520,
        height: 560,
        child: Column(children: [
          TextField(
            controller: controller,
            autofocus: true,
            onChanged: _typed,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'Search teams, players or leagues',
              suffixIcon: controller.text.isEmpty
                  ? null
                  : IconButton(tooltip: 'Clear', icon: const Icon(Icons.close), onPressed: () { controller.clear(); _typed(''); }),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
          Expanded(child: _body()),
        ]),
      ),
      actions: [
        if (l != null) TextButton(onPressed: () => setState(() { league = null; teams = null; error = ''; }), child: const Text('Leagues')),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
      ],
    );
  }
}
