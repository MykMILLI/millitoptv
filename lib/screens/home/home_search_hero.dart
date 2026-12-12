import 'package:flutter/material.dart';

import '../../theme/millitop_visual_theme.dart';
import '../../widgets/millitop_focusable.dart';

/// The search-first top of Home: a gradient question, a big Search button and
/// an Ask Mavae button. Both are single, large remote targets.
class HomeSearchHero extends StatelessWidget {
  const HomeSearchHero({
    super.key,
    required this.compact,
    required this.onSearch,
    required this.onAskMavae,
    this.autofocus = false,
  });

  final bool compact;
  final VoidCallback onSearch;
  final VoidCallback onAskMavae;
  final bool autofocus;

  static List<Color> gradientFor(Color accent) => [
    Color.lerp(accent, const Color(0xFFD946EF), 0.25)!,
    accent,
    Color.lerp(accent, const Color(0xFF4F8BFF), 0.7)!,
  ];

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final colors = gradientFor(tokens.accentColor);
    final height = compact ? 60.0 : 84.0;

    final search = MillitopFocusable(
      autofocus: autofocus,
      borderRadius: height / 2,
      focusScale: compact ? 1.02 : 1.03,
      semanticLabel: 'Search shows, movies, channels and music',
      onPressed: onSearch,
      child: Container(
        height: height,
        padding: EdgeInsets.symmetric(horizontal: compact ? 18 : 28),
        decoration: BoxDecoration(
          color: Colors.black.withAlpha(90),
          borderRadius: BorderRadius.circular(height / 2),
          border: Border.all(color: tokens.accentColor.withAlpha(150)),
        ),
        child: Row(
          children: [
            Icon(Icons.search, size: compact ? 24 : 32, color: Colors.white),
            SizedBox(width: compact ? 10 : 16),
            Expanded(
              child: Text(
                'Search shows, movies, channels, music…',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 16 : 22,
                  color: Colors.white.withAlpha(215),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    final ask = MillitopFocusable(
      borderRadius: height / 2,
      focusScale: compact ? 1.02 : 1.04,
      semanticLabel: 'Ask Mavae',
      onPressed: onAskMavae,
      child: Container(
        height: height,
        padding: EdgeInsets.only(left: compact ? 8 : 12, right: compact ? 22 : 32),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [colors.first, colors[1]]),
          borderRadius: BorderRadius.circular(height / 2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: height - (compact ? 16 : 24),
              height: height - (compact ? 16 : 24),
              decoration: BoxDecoration(
                color: Colors.white.withAlpha(46),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.mic_none_rounded,
                color: Colors.white,
                size: compact ? 22 : 30,
              ),
            ),
            SizedBox(width: compact ? 10 : 14),
            Text(
              'Ask Mavae',
              style: TextStyle(
                fontSize: compact ? 16 : 22,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // The hero follows the room it is given, not just the device class:
        // a TV or window that is narrower than a desktop stacks the two
        // buttons and scales the question instead of cutting them off.
        final available = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : 1040.0;
        final stacked = compact || available < 760;
        final titleSize = compact
            ? 30.0
            : (available * 0.055).clamp(32.0, 56.0).toDouble();
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1040),
            // Room for the focus highlight (the focused button grows a few
            // percent) so it is never clipped at the edge of the screen.
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ShaderMask(
                    blendMode: BlendMode.srcIn,
                    shaderCallback: (bounds) =>
                        LinearGradient(colors: colors).createShader(bounds),
                    // The gradient only paints inside the text's own box, and
                    // the tails of p, y and g hang below it. Padding makes
                    // the box tall enough to hold them.
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        4,
                        titleSize * 0.12,
                        4,
                        titleSize * 0.28,
                      ),
                      child: Text(
                        'What do you want to play?',
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        style: TextStyle(
                          fontSize: titleSize,
                          height: 1.15,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: compact ? 10 : 18),
                  if (stacked) ...[
                    search,
                    const SizedBox(height: 12),
                    ask,
                  ] else
                    Row(
                      children: [
                        Expanded(child: search),
                        const SizedBox(width: 18),
                        ask,
                      ],
                    ),
                  if (!compact) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Try asking Mavae: “Is the Browns game on tonight?” · “Play something funny” · “Continue The Bear”',
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 16, color: tokens.mutedColor),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
