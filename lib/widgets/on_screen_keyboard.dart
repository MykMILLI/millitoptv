import 'package:flutter/material.dart';

import '../theme/millitop_visual_theme.dart';
import 'millitop_focusable.dart';

/// A big-key keyboard for people using a D-pad remote with no keyboard:
/// arrows move between keys, OK types the highlighted key.
class OnScreenKeyboard extends StatefulWidget {
  const OnScreenKeyboard({
    super.key,
    required this.onKey,
    required this.onBackspace,
    required this.onClear,
    required this.onSubmit,
    required this.onClose,
    this.focusFirstKey = true,
  });

  final ValueChanged<String> onKey;
  final VoidCallback onBackspace;
  final VoidCallback onClear;
  final VoidCallback onSubmit;
  final VoidCallback onClose;
  final bool focusFirstKey;

  static const rows = [
    ['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j'],
    ['k', 'l', 'm', 'n', 'o', 'p', 'q', 'r', 's', 't'],
    ['u', 'v', 'w', 'x', 'y', 'z', "'", '&', '-', '.'],
    ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
  ];

  @override
  State<OnScreenKeyboard> createState() => _OnScreenKeyboardState();
}

class _OnScreenKeyboardState extends State<OnScreenKeyboard> {
  final FocusNode _first = FocusNode(debugLabel: 'osk-first-key');

  @override
  void initState() {
    super.initState();
    if (widget.focusFirstKey) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _first.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _first.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        final keyWidth = ((constraints.maxWidth - gap * 9) / 10).clamp(
          26.0,
          68.0,
        );
        final keyHeight = keyWidth < 44 ? 44.0 : 56.0;
        final fontSize = keyWidth < 40 ? 16.0 : 22.0;

        Widget key(
          String label, {
          required VoidCallback onPressed,
          double widthUnits = 1,
          IconData? icon,
          bool primary = false,
          FocusNode? focusNode,
          Key? widgetKey,
        }) {
          final width = keyWidth * widthUnits + gap * (widthUnits - 1);
          return MillitopFocusable(
            key: widgetKey,
            focusNode: focusNode,
            borderRadius: 12,
            focusScale: 1.08,
            semanticLabel: label == ' ' ? 'Space' : label,
            onPressed: onPressed,
            child: Container(
              width: width,
              height: keyHeight,
              alignment: Alignment.center,
              color: primary
                  ? tokens.accentColor
                  : Colors.white.withAlpha(22),
              child: icon != null && width < 110
                  ? Icon(icon, color: Colors.white)
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (icon != null) ...[
                          Icon(icon, color: Colors.white, size: 22),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: icon != null ? 16 : fontSize,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
            ),
          );
        }

        final keyRows = <Widget>[];
        for (var r = 0; r < OnScreenKeyboard.rows.length; r++) {
          final row = OnScreenKeyboard.rows[r];
          keyRows.add(
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var c = 0; c < row.length; c++) ...[
                  if (c > 0) const SizedBox(width: gap),
                  key(
                    row[c].toUpperCase(),
                    widgetKey: ValueKey('osk-${row[c]}'),
                    focusNode: r == 0 && c == 0 ? _first : null,
                    onPressed: () => widget.onKey(row[c]),
                  ),
                ],
              ],
            ),
          );
          keyRows.add(const SizedBox(height: gap));
        }
        keyRows.add(
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              key(
                'Space',
                widgetKey: const ValueKey('osk-space'),
                widthUnits: 3,
                icon: Icons.space_bar_rounded,
                onPressed: () => widget.onKey(' '),
              ),
              const SizedBox(width: gap),
              key(
                'Delete',
                widgetKey: const ValueKey('osk-delete'),
                widthUnits: 2,
                icon: Icons.backspace_outlined,
                onPressed: widget.onBackspace,
              ),
              const SizedBox(width: gap),
              key(
                'Clear',
                widgetKey: const ValueKey('osk-clear'),
                widthUnits: 1,
                icon: Icons.clear_rounded,
                onPressed: widget.onClear,
              ),
              const SizedBox(width: gap),
              key(
                'Hide',
                widgetKey: const ValueKey('osk-hide'),
                widthUnits: 1,
                icon: Icons.keyboard_hide_outlined,
                onPressed: widget.onClose,
              ),
              const SizedBox(width: gap),
              key(
                'Search',
                widgetKey: const ValueKey('osk-search'),
                widthUnits: 3,
                icon: Icons.search_rounded,
                primary: true,
                onPressed: widget.onSubmit,
              ),
            ],
          ),
        );
        return FocusTraversalGroup(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(children: keyRows),
          ),
        );
      },
    );
  }
}
