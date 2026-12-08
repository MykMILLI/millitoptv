// Scoreboard tiles for the teams a profile follows (Home Hub Fitness list):
// live scores, today's start time and channel, recent finals. D-pad friendly:
// each tile takes focus; OK on a live or upcoming game opens it in Live TV.
import 'package:millitop_tv/widgets/net_image.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../services/sports_service.dart';

class SportsScoreboardStrip extends StatefulWidget {
  final int profileId;
  final bool compact;
  final void Function(SportsGame game) onWatch;
  final VoidCallback onOpenSchedule;
  const SportsScoreboardStrip({super.key, required this.profileId, required this.onWatch, required this.onOpenSchedule, this.compact = false});

  @override
  State<SportsScoreboardStrip> createState() => _SportsScoreboardStripState();
}

class _SportsScoreboardStripState extends State<SportsScoreboardStrip> {
  SportsBoard board = const SportsBoard();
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

  @override
  Widget build(BuildContext context) {
    // Nothing for households without Home Hub, or people who follow no teams.
    if (!board.found || board.follows.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final height = widget.compact ? 118.0 : 132.0;
    return Padding(
      padding: EdgeInsets.only(bottom: widget.compact ? 18 : 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Text('Game Day', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(width: 10),
            if (board.games.any((g) => g.live))
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: Colors.red.shade600, borderRadius: BorderRadius.circular(20)),
                child: const Text('LIVE', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
              ),
          ]),
          const SizedBox(height: 10),
          SizedBox(
            height: height,
            child: ListView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              children: [
                for (final g in board.games)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: SportsScoreboardTile(game: g, width: widget.compact ? 230 : 260, onPressed: g.finished ? null : () => widget.onWatch(g)),
                  ),
                if (board.games.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: _FocusCard(
                      width: 240,
                      onPressed: widget.onOpenSchedule,
                      child: Center(child: Text('No games today for your teams', textAlign: TextAlign.center, style: TextStyle(color: scheme.onSurfaceVariant))),
                    ),
                  ),
                _FocusCard(
                  width: 150,
                  onPressed: widget.onOpenSchedule,
                  child: const Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(Icons.sports_score, size: 30),
                    SizedBox(height: 6),
                    Text('Sports schedule', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w600)),
                  ]),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class SportsScoreboardTile extends StatelessWidget {
  final SportsGame game;
  final double width;
  final VoidCallback? onPressed;
  const SportsScoreboardTile({super.key, required this.game, required this.onPressed, this.width = 260});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 12);
    final showScore = !game.upcoming;
    return _FocusCard(
      width: width,
      onPressed: onPressed,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            // Long labels (a tennis tournament and round) shorten instead of overflowing.
            Expanded(child: Text('${game.emoji} ${game.label}', style: muted, maxLines: 1, overflow: TextOverflow.ellipsis)),
            const SizedBox(width: 6),
            Text(game.status,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: game.live ? Colors.red.shade400 : scheme.onSurfaceVariant)),
          ]),
          const SizedBox(height: 6),
          for (final t in game.teams)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                SizedBox(
                  width: 24, height: 24,
                  child: t.logo.isEmpty ? const Icon(Icons.shield_outlined, size: 20)
                      : NetImage(t.logo, errorBuilder: (_, _, _) => const Icon(Icons.shield_outlined, size: 20)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(t.abbr.isNotEmpty ? t.abbr : t.name, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: t.mine || t.winner ? FontWeight.w800 : FontWeight.w500, color: t.mine ? scheme.primary : null)),
                ),
                if (showScore) Text(t.score, style: TextStyle(fontSize: 18, fontWeight: t.winner || game.live ? FontWeight.w800 : FontWeight.w500)),
              ]),
            ),
          const Spacer(),
          if (!game.finished)
            Text(game.tv.isEmpty ? 'Channel not listed' : '📺 ${game.tv.join(' · ')}', overflow: TextOverflow.ellipsis, style: muted),
        ],
      ),
    );
  }
}

class _FocusCard extends StatefulWidget {
  final double width;
  final Widget child;
  final VoidCallback? onPressed;
  const _FocusCard({required this.width, required this.child, required this.onPressed});

  @override
  State<_FocusCard> createState() => _FocusCardState();
}

class _FocusCardState extends State<_FocusCard> {
  bool focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedScale(
      scale: focused ? 1.05 : 1,
      duration: const Duration(milliseconds: 120),
      child: Material(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          // Finals stay focusable so the D-pad can still move across them.
          onTap: widget.onPressed ?? () {},
          onFocusChange: (v) => setState(() => focused = v),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: widget.width,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: focused ? scheme.primary : Colors.transparent, width: 3),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
