import 'package:flutter/material.dart';

import '../../theme/millitop_visual_theme.dart';
import '../millitop_focusable.dart';

/// One chip per genre; tapping a chip shuffles within that genre.
/// Presentation-only: the parent owns the pick and the playback.
class GenreShuffleChips extends StatelessWidget {
  const GenreShuffleChips({
    super.key,
    required this.genres,
    required this.onShuffle,
    this.highlighted,
  });

  final List<String> genres;
  final ValueChanged<String> onShuffle;
  final String? highlighted;

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final genre in genres)
          MillitopFocusable(
            borderRadius: 19,
            focusScale: 1.04,
            semanticLabel: 'Shuffle $genre',
            onPressed: () => onShuffle(genre),
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: tokens.panelColor,
                borderRadius: BorderRadius.circular(19),
                border: Border.all(
                  color: genre == highlighted
                      ? tokens.accentColor
                      : tokens.softBorder,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.shuffle_rounded, size: 16, color: tokens.accentColor),
                  const SizedBox(width: 8),
                  Text(
                    genre,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
