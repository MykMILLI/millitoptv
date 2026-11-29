import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/device_connection.dart';
import '../theme/millitop_visual_theme.dart';

/// A remote-friendly pressable surface.
///
/// D-pad arrows move focus, OK/Enter/Select/Space activates, and the focused
/// item gets a thick white outline with an accent glow so people watching from
/// the couch always know where they are.
class MillitopFocusable extends StatefulWidget {
  const MillitopFocusable({
    super.key,
    required this.onPressed,
    required this.child,
    this.semanticLabel,
    this.autofocus = false,
    this.borderRadius = 20,
    this.focusNode,
    this.focusScale = 1.04,
    this.onSecondaryAction,
    this.onHighlightChanged,
  });

  final VoidCallback onPressed;
  final Widget child;
  final String? semanticLabel;
  final bool autofocus;
  final double borderRadius;
  final FocusNode? focusNode;
  final double focusScale;

  /// Optional extra action (for example "remove from Continue watching"):
  /// long-press, right-click, or the Menu/Delete key on a remote or keyboard.
  final VoidCallback? onSecondaryAction;

  /// Called when the item becomes (or stops being) highlighted by the remote
  /// or the mouse; Home cards use it to start and stop previews.
  final ValueChanged<bool>? onHighlightChanged;

  @override
  State<MillitopFocusable> createState() => _MillitopFocusableState();
}

class _MillitopFocusableState extends State<MillitopFocusable> {
  bool _focused = false;
  bool _hovered = false;
  bool _wasHighlighted = false;

  void _notifyHighlight() {
    final highlighted = _focused || _hovered;
    if (highlighted == _wasHighlighted) return;
    _wasHighlighted = highlighted;
    widget.onHighlightChanged?.call(highlighted);
  }

  @override
  void dispose() {
    if (_wasHighlighted) widget.onHighlightChanged?.call(false);
    super.dispose();
  }

  static final _directions = <LogicalKeyboardKey, TraversalDirection>{
    LogicalKeyboardKey.arrowUp: TraversalDirection.up,
    LogicalKeyboardKey.arrowDown: TraversalDirection.down,
    LogicalKeyboardKey.arrowLeft: TraversalDirection.left,
    LogicalKeyboardKey.arrowRight: TraversalDirection.right,
  };

  static final _activateKeys = <LogicalKeyboardKey>{
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.gameButtonA,
  };

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    DeviceConnection.instance.noteInteraction();
    final direction = _directions[event.logicalKey];
    if (direction != null) {
      node.focusInDirection(direction);
      return KeyEventResult.handled;
    }
    final secondary = widget.onSecondaryAction;
    if (secondary != null &&
        (event.logicalKey == LogicalKeyboardKey.contextMenu ||
            event.logicalKey == LogicalKeyboardKey.delete)) {
      if (event is KeyDownEvent) secondary();
      return KeyEventResult.handled;
    }
    if (_activateKeys.contains(event.logicalKey)) {
      if (event is KeyDownEvent) widget.onPressed();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onFocusChange(bool value) {
    setState(() => _focused = value);
    _notifyHighlight();
    if (!value) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: const Duration(milliseconds: 180),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final radius = BorderRadius.circular(widget.borderRadius);
    final lifted = _focused || _hovered;
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: Focus(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        onFocusChange: _onFocusChange,
        onKeyEvent: _onKey,
        child: Builder(
          builder: (focusContext) => MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) {
              setState(() => _hovered = true);
              _notifyHighlight();
            },
            onExit: (_) {
              setState(() => _hovered = false);
              _notifyHighlight();
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                Focus.of(focusContext).requestFocus();
                widget.onPressed();
              },
              onLongPress: widget.onSecondaryAction,
              onSecondaryTap: widget.onSecondaryAction,
              child: AnimatedScale(
                scale: _focused ? widget.focusScale : (_hovered ? 1.015 : 1),
                duration: const Duration(milliseconds: 150),
                curve: Curves.easeOutCubic,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  foregroundDecoration: BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(
                      color: _focused
                          ? Colors.white
                          : _hovered
                          ? tokens.accentColor.withAlpha(180)
                          : Colors.transparent,
                      width: 3,
                    ),
                  ),
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    boxShadow: lifted
                        ? [
                            BoxShadow(
                              color: tokens.accentColor.withAlpha(
                                _focused ? 150 : 70,
                              ),
                              blurRadius: _focused ? 26 : 14,
                              spreadRadius: _focused ? 2 : 0,
                            ),
                          ]
                        : const [],
                  ),
                  child: ClipRRect(borderRadius: radius, child: widget.child),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
