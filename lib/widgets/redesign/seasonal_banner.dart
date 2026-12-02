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
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 560;
        return ClipRRect(
          borderRadius: BorderRadius.circular(narrow ? 18 : 24),
          child: Container(
            constraints: BoxConstraints(minHeight: narrow ? 180 : 220),
            alignment: Alignment.bottomLeft,
            padding: narrow
                ? const EdgeInsets.all(20)
                : const EdgeInsets.fromLTRB(40, 32, 40, 32),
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
                  Text(
                    narrow
                        ? 'SEASONAL COLLECTION'
                        : 'SEASONAL COLLECTION · PINNED FOR THIS TIME OF YEAR',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.6,
                      color: Color(0xFFFFD5D9),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    theme.title,
                    style: TextStyle(
                      fontSize: narrow ? 26 : 36,
                      fontWeight: FontWeight.w800,
                      height: 1.1,
                      letterSpacing: -0.5,
                      color: Colors.white,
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
                        label: Text(narrow ? 'Shuffle' : shuffleLabel),
                      ),
                      OutlinedButton(
                        onPressed: onOpen,
                        child: Text(narrow ? 'Open' : 'Open collection'),
                      ),
                      if (onChangeTheme != null)
                        OutlinedButton(
                          onPressed: onChangeTheme,
                          child: Text(narrow ? 'Theme' : 'Change theme'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
