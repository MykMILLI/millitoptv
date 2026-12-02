import 'package:flutter/material.dart';

import '../../library/seasonal_themes.dart';

/// Pinned banner for the current season, with a one-tap Shuffle.
/// Presentation-only: the parent decides what Shuffle and Open do.
class SeasonalBanner extends StatelessWidget {
  const SeasonalBanner({
    super.key,
    required this.theme,
    required this.onShuffle,
    required this.onOpen,
    this.onChangeTheme,
    this.shuffleLabel = 'Shuffle',
  });

  final SeasonalTheme theme;
  final VoidCallback onShuffle;
  final VoidCallback onOpen;
  final VoidCallback? onChangeTheme;
  final String shuffleLabel;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Container(
        constraints: const BoxConstraints(minHeight: 220),
        alignment: Alignment.bottomLeft,
        padding: const EdgeInsets.fromLTRB(40, 32, 40, 32),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: theme.gradient,
          ),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'SEASONAL COLLECTION · PINNED FOR THIS TIME OF YEAR',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.6,
                  color: Color(0xFFFFD5D9),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                theme.title,
                style: const TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.w800,
                  height: 1.1,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                theme.blurb,
                style: TextStyle(color: Colors.white.withAlpha(217)),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: onShuffle,
                    icon: const Icon(Icons.shuffle_rounded),
                    label: Text(shuffleLabel),
                  ),
                  OutlinedButton(
                    onPressed: onOpen,
                    child: const Text('Open collection'),
                  ),
                  if (onChangeTheme != null)
                    OutlinedButton(
                      onPressed: onChangeTheme,
                      child: const Text('Change theme'),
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
