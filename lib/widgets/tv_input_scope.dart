import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/android_tv_platform.dart';
import '../services/app_log.dart';

/// TV-only IME activation. Buttons/dialogs use Flutter's normal Actions and
/// Shortcuts; this layer never redispatches activation to the primary context.
class TvInputScope extends StatefulWidget {
  const TvInputScope({
    super.key,
    required this.child,
    this.enabled,
    this.onInteraction,
  });
  final Widget child;
  final bool? enabled;
  final VoidCallback? onInteraction;
  @override
  State<TvInputScope> createState() => _TvInputScopeState();
}

class _TvInputScopeState extends State<TvInputScope>
    with WidgetsBindingObserver {
  bool get enabled => widget.enabled ?? AndroidTvPlatform.instance.isTv;
  FocusHighlightStrategy? _previousHighlight;
  FocusNode? _editingNode;
  bool _imeWasVisible = false;
  bool _foreground = true;
  bool _handlingEditableKey = false;
  DateTime? _pointerAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_focusChanged);
    _updateHighlight();
  }

  void _updateHighlight() {
    if (enabled && _previousHighlight == null) {
      _previousHighlight = FocusManager.instance.highlightStrategy;
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
    } else if (!enabled && _previousHighlight != null) {
      FocusManager.instance.highlightStrategy = _previousHighlight!;
      _previousHighlight = null;
    }
  }

  @override
  void didUpdateWidget(covariant TvInputScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateHighlight();
  }

  EditableTextState? _editable() {
    final target = FocusManager.instance.primaryFocus?.context;
    if (target is StatefulElement && target.state is EditableTextState) {
      return target.state as EditableTextState;
    }
    return target?.findAncestorStateOfType<EditableTextState>();
  }

  bool get _imeVisible => View.of(context).viewInsets.bottom > 0;

  void _focusChanged() {
    if (!enabled) {
      return;
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary != _editingNode) {
      _editingNode = null;
    }
    if (_editable() != null &&
        _pointerAt != null &&
        DateTime.now().difference(_pointerAt!) <
            const Duration(milliseconds: 500)) {
      _editingNode = primary;
    } else if (primary != null && primary != _editingNode && _editable() != null) {
      // Landing on a field with the D-pad must not pop the keyboard up. Flutter
      // opens it whenever a field gains focus; close it again until the person
      // presses Select (or types, or taps) on the field.
      _suppressKeyboard(primary);
    }
    // No global post-frame scroll/focus callback. Flutter's traversal policy
    // handles visibility, and custom TvButton already reveals itself.
  }

  void _hideIme() {
    unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
  }

  void _suppressKeyboard(FocusNode target) {
    _hideIme();
    // The keyboard can be requested a moment after focus lands, so check once
    // more after the frame, but never override a field the person is editing.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          enabled &&
          FocusManager.instance.primaryFocus == target &&
          _editingNode != target) {
        _hideIme();
      }
    });
  }

  @override
  void didChangeMetrics() {
    if (!enabled || !mounted) {
      return;
    }
    final visible = _imeVisible;
    if (_imeWasVisible && !visible) {
      _editingNode = null;
    }
    _imeWasVisible = visible;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!enabled || !mounted) {
      return;
    }
    final foreground = state == AppLifecycleState.resumed;
    if (foreground != _foreground) {
      setState(() => _foreground = foreground);
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (!enabled || event is KeyUpEvent || _handlingEditableKey) {
      return KeyEventResult.ignored;
    }
    widget.onInteraction?.call();
    final primary = FocusManager.instance.primaryFocus;
    final editable = _editable();
    // Ordinary controls must reach their own Actions/Shortcuts handlers.
    if (primary == null || editable == null) {
      return KeyEventResult.ignored;
    }
    if (_imeVisible) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final activate =
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA;
    if (activate) {
      if (event is KeyDownEvent) {
        _editingNode = primary;
        AppLog.breadcrumb('tv.ime.request');
        editable.requestKeyboard();
      }
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent && (event.character?.isNotEmpty ?? false)) {
      _editingNode = primary;
    }
    if (_editingNode == primary) {
      if (key == LogicalKeyboardKey.escape ||
          key == LogicalKeyboardKey.goBack) {
        _editingNode = null;
        unawaited(
          SystemChannels.textInput.invokeMethod<void>('TextInput.hide'),
        );
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    final direction = <LogicalKeyboardKey, TraversalDirection>{
      LogicalKeyboardKey.arrowUp: TraversalDirection.up,
      LogicalKeyboardKey.arrowDown: TraversalDirection.down,
      LogicalKeyboardKey.arrowLeft: TraversalDirection.left,
      LogicalKeyboardKey.arrowRight: TraversalDirection.right,
    }[key];
    if (direction == null) {
      return KeyEventResult.ignored;
    }
    // Only move out of a focused field that is not in editing mode.
    _handlingEditableKey = true;
    try {
      return primary.focusInDirection(direction)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    } finally {
      _handlingEditableKey = false;
    }
  }

  ButtonStyle _focusStyle(ButtonStyle? style) {
    final original = style ?? const ButtonStyle();
    bool focused(Set<WidgetState> states) =>
        states.contains(WidgetState.focused) &&
        !states.contains(WidgetState.disabled);
    return original.copyWith(
      side: WidgetStateProperty.resolveWith(
        (states) => focused(states)
            ? const BorderSide(color: Colors.white, width: 4)
            : original.side?.resolve(states),
      ),
      elevation: WidgetStateProperty.resolveWith(
        (states) => focused(states) ? 8 : original.elevation?.resolve(states),
      ),
      shadowColor: WidgetStateProperty.resolveWith(
        (states) => focused(states)
            ? Colors.black
            : original.shadowColor?.resolve(states),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_focusChanged);
    if (_previousHighlight != null) {
      FocusManager.instance.highlightStrategy = _previousHighlight!;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!enabled) {
      return widget.child;
    }
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        filledButtonTheme: FilledButtonThemeData(
          style: _focusStyle(theme.filledButtonTheme.style),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: _focusStyle(theme.outlinedButtonTheme.style),
        ),
        textButtonTheme: TextButtonThemeData(
          style: _focusStyle(theme.textButtonTheme.style),
        ),
        iconButtonTheme: IconButtonThemeData(
          style: _focusStyle(theme.iconButtonTheme.style),
        ),
      ),
      child: MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(navigationMode: NavigationMode.directional),
        child: TickerMode(
          enabled: _foreground,
          child: Shortcuts(
            shortcuts: const <ShortcutActivator, Intent>{
              SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
                  ActivateIntent(),
              SingleActivator(
                LogicalKeyboardKey.numpadEnter,
                includeRepeats: false,
              ): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.select, includeRepeats: false):
                  ActivateIntent(),
              SingleActivator(
                LogicalKeyboardKey.gameButtonA,
                includeRepeats: false,
              ): ActivateIntent(),
            },
            child: Listener(
              onPointerDown: (_) {
                _pointerAt = DateTime.now();
                if (_editable() != null) {
                  _editingNode = FocusManager.instance.primaryFocus;
                }
              },
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: _key,
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
