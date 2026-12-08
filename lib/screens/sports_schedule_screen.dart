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
          if (b.follows.isEmpty) const Text('You aren\'t following any teams or players yet. Choose "My teams" to pick some.'),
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

class _TeamPickerState extends State<_TeamPicker> {
  List<SportsLeague>? leagues;
  SportsLeague? league;
  List<SportsPick>? teams;
  String error = '';

  @override
  void initState() {
    super.initState();
    SportsService.instance.leagues(widget.profileId).then((v) {
      if (mounted) setState(() => leagues = v);
    }, onError: (Object e) {
      if (mounted) setState(() => error = 'Could not load leagues.');
    });
  }

  Future<void> _open(SportsLeague l) async {
    setState(() { league = l; teams = null; });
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

  @override
  Widget build(BuildContext context) {
    final l = league;
    Widget list;
    if (error.isNotEmpty) {
      list = Center(child: Text(error));
    } else if (l == null) {
      list = leagues == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(children: [
              for (final x in leagues!)
                ListTile(
                  leading: Text(x.emoji, style: const TextStyle(fontSize: 22)),
                  title: Text(x.label),
                  subtitle: x.women || x.players ? Text([if (x.women) 'Women\'s', if (x.players) 'Follow players'].join(' · ')) : null,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => unawaited(_open(x)),
                ),
            ]);
    } else {
      list = teams == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(children: [
              for (final t in teams!)
                CheckboxListTile(
                  value: t.following,
                  onChanged: (_) => unawaited(_toggle(t)),
                  title: Text(t.name),
                  subtitle: t.rank.isEmpty ? null : Text('Ranked #${t.rank}'),
                  secondary: t.logo.isEmpty ? null : SizedBox(width: 32, height: 32, child: NetImage(t.logo, errorBuilder: (_, _, _) => const SizedBox())),
                ),
            ]);
    }
    return AlertDialog(
      title: Text(l == null ? 'My teams' : l.label),
      content: SizedBox(width: 520, height: 520, child: list),
      actions: [
        if (l != null) TextButton(onPressed: () => setState(() { league = null; teams = null; }), child: const Text('Leagues')),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
      ],
    );
  }
}
