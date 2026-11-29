import 'dart:async';

import 'package:flutter/material.dart';

import '../../features/millitop_ai/ai_models.dart';
import '../../services/preview_playback.dart';
import 'home_continue_card.dart';

/// Home's "Picked for you" row: Movies & Series titles chosen from what this
/// profile watches and searches for, favouring new arrivals.
class HomePicksRow extends StatefulWidget {
  const HomePicksRow({
    super.key,
    required this.load,
    required this.onOpen,
    this.compact = false,
    this.preview,
  });

  /// Finds a preview stream for a pick (see PreviewPlayback.forMedia).
  final Future<PreviewStream?> Function(AiMediaMatch pick)? preview;

  final Future<List<AiMediaMatch>> Function() load;
  final Future<void> Function(AiMediaMatch match) onOpen;
  final bool compact;

  @override
  State<HomePicksRow> createState() => _HomePicksRowState();
}

class _HomePicksRowState extends State<HomePicksRow> {
  List<AiMediaMatch> _picks = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    try {
      final picks = await widget.load();
      if (mounted) setState(() => _picks = picks);
    } catch (_) {
      // Recommendations are a bonus; Home works without them.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_picks.isEmpty) return const SizedBox.shrink();
    final compact = widget.compact;
    final imageHeight = compact ? 120.0 : 168.0;
    return Padding(
      padding: EdgeInsets.only(bottom: compact ? 18 : 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Picked for you',
            style: TextStyle(
              fontSize: compact ? 20 : 28,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: HomeContinueCard.heightFor(imageHeight) + 20,
            child: ListView.separated(
              key: const ValueKey('home-picks-row'),
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              itemCount: _picks.length,
              separatorBuilder: (_, _) => SizedBox(width: compact ? 12 : 22),
              itemBuilder: (_, index) {
                final pick = _picks[index];
                final series = pick.mediaType == 'series';
                return HomeContinueCard(
                  width: compact ? 220 : 300,
                  imageHeight: imageHeight,
                  badge: series ? 'Show' : 'Movie',
                  badgeColor: series
                      ? const Color(0xFF7C3AED)
                      : const Color(0xFF2563EB),
                  icon: series ? Icons.tv_rounded : Icons.movie_outlined,
                  imageUrl: pick.posterUrl,
                  title: pick.title,
                  subtitle: [
                    if (pick.year != null) '${pick.year}',
                    ...pick.genres.take(2),
                  ].join(' · '),
                  onPressed: () => unawaited(widget.onOpen(pick)),
                  previewKey: 'pick:${pick.sourceId}|${pick.mediaId}',
                  preview: widget.preview == null
                      ? null
                      : () => widget.preview!(pick),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
