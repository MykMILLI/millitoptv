import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../services/pip_playback.dart';

enum PipCorner { topLeft, topRight, bottomLeft, bottomRight }

/// App-wide window host. Navigation stays beneath this single persistent slot.
class CornerPipOverlay extends StatefulWidget {
  const CornerPipOverlay({
    super.key,
    required this.child,
    this.preview,
    this.title = '',
    this.playing = false,
    required this.onPlayPause,
    required this.onExpand,
    required this.onClose,
  });
  final Widget child;
  final Widget? preview;
  final String title;
  final bool playing;
  final Future<void> Function() onPlayPause, onExpand, onClose;
  @override
  State<CornerPipOverlay> createState() => _CornerPipOverlayState();
}

class _CornerPipOverlayState extends State<CornerPipOverlay> {
  PipCorner _corner = PipCorner.bottomRight;
  bool _controls = false, _moving = false, _busy = false;
  Timer? _hide;
  final _windowFocus = FocusNode(debugLabel: 'Global PiP window');
  final _playFocus = FocusNode(debugLabel: 'Global PiP play');
  final _moveFocus = FocusNode(debugLabel: 'Global PiP move');

  @override
  void dispose() {
    _hide?.cancel();
    _windowFocus.dispose();
    _playFocus.dispose();
    _moveFocus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CornerPipOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.preview == null) {
      _hide?.cancel();
      _controls = false;
      _moving = false;
    }
  }

  void _reveal({bool focus = false}) {
    if (widget.preview == null) {
      return;
    }
    _hide?.cancel();
    setState(() => _controls = true);
    if (focus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.preview != null) {
          _playFocus.requestFocus();
        }
      });
    }
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && !_moving && !_windowFocus.hasFocus) {
        setState(() => _controls = false);
      }
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(() => _controls = true);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  void _move(PipCorner corner) {
    setState(() {
      _corner = corner;
      _moving = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.preview != null) {
        _moveFocus.requestFocus();
      }
    });
  }

  Widget _button(
    String id,
    String tip,
    IconData icon,
    VoidCallback? action, {
    FocusNode? focusNode,
  }) => IconButton(
    key: ValueKey(id),
    tooltip: tip,
    focusNode: focusNode,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints.tightFor(width: 40, height: 40),
    color: Colors.white,
    onPressed: _busy ? null : action,
    icon: Icon(icon, size: 22),
  );

  @override
  Widget build(BuildContext context) => Overlay.wrap(
    child: CallbackShortcuts(
      bindings: widget.preview == null
          ? const {}
          : {
              const SingleActivator(LogicalKeyboardKey.keyP, alt: true): () =>
                  _reveal(focus: true),
              const SingleActivator(LogicalKeyboardKey.contextMenu): () =>
                  _reveal(focus: true),
            },
      child: LayoutBuilder(
        builder: (context, constraints) {
          final insets = MediaQuery.of(context);
          final availableHeight = math.max(
            80.0,
            constraints.maxHeight -
                insets.padding.vertical -
                insets.viewInsets.bottom -
                24,
          );
          final width = math.min(
            math.min(
              288.0,
              constraints.maxWidth * (constraints.maxWidth < 600 ? .65 : .34),
            ),
            availableHeight * 16 / 9,
          );
          final left =
              _corner == PipCorner.topLeft || _corner == PipCorner.bottomLeft;
          final top =
              _corner == PipCorner.topLeft || _corner == PipCorner.topRight;
          return Stack(
            fit: StackFit.expand,
            children: [
              widget.child,
              if (widget.preview != null)
                Positioned(
                  key: const ValueKey('global-pip-position'),
                  left: left ? 12 + insets.padding.left : null,
                  right: left ? null : 12 + insets.padding.right,
                  top: top ? 12 + insets.padding.top : null,
                  bottom: top
                      ? null
                      : 12 +
                            math.max(
                              insets.padding.bottom,
                              insets.viewInsets.bottom,
                            ),
                  width: width,
                  child: Focus(
                    focusNode: _windowFocus,
                    onFocusChange: (value) {
                      if (value) {
                        _reveal();
                      }
                    },
                    onKeyEvent: (_, event) {
                      if (event is! KeyDownEvent) {
                        return KeyEventResult.ignored;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.escape ||
                          event.logicalKey == LogicalKeyboardKey.goBack) {
                        setState(() {
                          _moving = false;
                          _controls = false;
                        });
                        _windowFocus.unfocus();
                        return KeyEventResult.handled;
                      }
                      if (!_controls &&
                          (event.logicalKey == LogicalKeyboardKey.select ||
                              event.logicalKey == LogicalKeyboardKey.enter)) {
                        _reveal(focus: true);
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: MouseRegion(
                      onEnter: (_) => _reveal(),
                      onExit: (_) {
                        if (!_windowFocus.hasFocus && !_moving) {
                          setState(() => _controls = false);
                        }
                      },
                      child: GestureDetector(
                        onTap: () => _reveal(focus: true),
                        child: Material(
                          elevation: 12,
                          color: Colors.black,
                          borderRadius: BorderRadius.circular(10),
                          clipBehavior: Clip.antiAlias,
                          child: AspectRatio(
                            aspectRatio: 16 / 9,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ExcludeFocus(child: widget.preview!),
                                if (_controls && !_moving) ...[
                                  Positioned(
                                    top: 0,
                                    left: 0,
                                    right: 0,
                                    child: ColoredBox(
                                      color: Colors.black87,
                                      child: Padding(
                                        padding: const EdgeInsets.all(6),
                                        child: Text(
                                          widget.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    bottom: 0,
                                    left: 0,
                                    right: 0,
                                    child: ColoredBox(
                                      color: Colors.black87,
                                      child: Wrap(
                                        alignment: WrapAlignment.center,
                                        children: [
                                          _button(
                                            'pip-play-pause',
                                            widget.playing ? 'Pause' : 'Play',
                                            widget.playing
                                                ? Icons.pause
                                                : Icons.play_arrow,
                                            () => unawaited(
                                              _run(widget.onPlayPause),
                                            ),
                                            focusNode: _playFocus,
                                          ),
                                          _button(
                                            'pip-expand',
                                            'Expand',
                                            Icons.open_in_full,
                                            () => unawaited(
                                              _run(widget.onExpand),
                                            ),
                                          ),
                                          _button(
                                            'pip-move',
                                            'Move to another corner',
                                            Icons.open_with,
                                            () =>
                                                setState(() => _moving = true),
                                            focusNode: _moveFocus,
                                          ),
                                          _button(
                                            'pip-close',
                                            'Close and stop playback',
                                            Icons.close,
                                            () =>
                                                unawaited(_run(widget.onClose)),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                                if (_moving)
                                  ColoredBox(
                                    color: Colors.black87,
                                    child: Center(
                                      child: Wrap(
                                        alignment: WrapAlignment.center,
                                        spacing: 4,
                                        children: [
                                          for (final corner in PipCorner.values)
                                            SizedBox(
                                              width: 96,
                                              child: TextButton(
                                                key: ValueKey(
                                                  'pip-corner-${corner.name}',
                                                ),
                                                autofocus: corner == _corner,
                                                onPressed: () => _move(corner),
                                                child: Text(
                                                  switch (corner) {
                                                    PipCorner.topLeft =>
                                                      'Top left',
                                                    PipCorner.topRight =>
                                                      'Top right',
                                                    PipCorner.bottomLeft =>
                                                      'Bottom left',
                                                    PipCorner.bottomRight =>
                                                      'Bottom right',
                                                  },
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}

class AppPipOverlay extends StatelessWidget {
  const AppPipOverlay({super.key, required this.child, required this.onExpand});
  final Widget child;
  final Future<void> Function(PipPlaybackSession) onExpand;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: PipPlaybackController.instance,
    child: child,
    builder: (_, child) {
      final controller = PipPlaybackController.instance;
      final session = controller.session;
      final visible = session != null && controller.hasVisibleMiniPlayer;
      Widget surface(bool playing) => CornerPipOverlay(
        preview: session != null && visible
            ? Video(
                key: ValueKey(session.player),
                controller: session.video,
                controls: NoVideoControls,
              )
            : null,
        title: session?.title ?? '',
        playing: playing,
        onPlayPause: () async {
          if (session != null) {
            await session.player.playOrPause();
          }
        },
        onClose: controller.close,
        onExpand: () async {
          final active = await controller.beginExpand();
          if (active == null) {
            return;
          }
          try {
            await onExpand(active);
          } finally {
            if (identical(controller.session, active)) {
              controller.endExpand();
            }
          }
        },
        child: child!,
      );
      // Keep the same wrapper and overlay state even while no PiP is visible.
      return StreamBuilder<bool>(
        stream: session?.player.stream.playing,
        initialData: session?.player.state.playing ?? false,
        builder: (_, snapshot) => surface(snapshot.data ?? false),
      );
    },
  );
}
