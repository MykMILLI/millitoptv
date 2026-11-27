import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

@immutable
class TvHomeDestination {
  const TvHomeDestination({
    required this.id,
    required this.title,
    required this.icon,
    required this.onPressed,
  });
  final String id;
  final String title;
  final IconData icon;
  final VoidCallback onPressed;
}

/// TV-only destination grid. Each tile has exactly one focus/activation target.
class TvHomeDestinationGrid extends StatefulWidget {
  const TvHomeDestinationGrid({
    super.key,
    required this.destinations,
    required this.storageId,
  });
  final List<TvHomeDestination> destinations;
  final String storageId;

  @override
  State<TvHomeDestinationGrid> createState() => _TvHomeDestinationGridState();
}

class _TvHomeDestinationGridState extends State<TvHomeDestinationGrid> {
  final Map<String, FocusNode> _nodes = {};
  String? _lastFocusedId;
  bool _restored = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_restored) {
      _restored = true;
      final saved = PageStorage.maybeOf(
        context,
      )?.readState(context, identifier: ValueKey(widget.storageId));
      if (saved is String) {
        _lastFocusedId = saved;
      }
    }
  }

  @override
  void dispose() {
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  KeyEventResult _key(KeyEvent event, int index, int columns) {
    final key = event.logicalKey;
    final activate =
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA ||
        key == LogicalKeyboardKey.space;
    if (activate) {
      if (event is KeyDownEvent) {
        widget.destinations[index].onPressed();
      }
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final last = widget.destinations.length - 1;
    int target;
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (index % columns == 0) {
        return KeyEventResult.handled;
      }
      target = index - 1;
    } else if (key == LogicalKeyboardKey.arrowRight) {
      if (index % columns == columns - 1 || index == last) {
        return KeyEventResult.handled;
      }
      target = index + 1;
    } else if (key == LogicalKeyboardKey.arrowUp) {
      if (index < columns) {
        return KeyEventResult.ignored;
      }
      target = index - columns;
    } else if (key == LogicalKeyboardKey.arrowDown) {
      if (index ~/ columns == last ~/ columns) {
        return KeyEventResult.ignored;
      }
      target = (index + columns).clamp(0, last).toInt();
    } else {
      return KeyEventResult.ignored;
    }
    _nodes[widget.destinations[target].id]?.requestFocus();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.destinations.isEmpty) {
      return const Text('No visible apps. Open app management to add apps.');
    }
    assert(
      widget.destinations.map((item) => item.id).toSet().length ==
          widget.destinations.length,
    );
    for (final destination in widget.destinations) {
      _nodes.putIfAbsent(
        destination.id,
        () => FocusNode(debugLabel: 'tv-home:${destination.id}'),
      );
    }
    final initialId =
        widget.destinations.any((item) => item.id == _lastFocusedId)
        ? _lastFocusedId
        : widget.destinations.first.id;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 700
            ? 3
            : constraints.maxWidth >= 460
            ? 2
            : 1;
        Widget tile(int index) {
          final destination = widget.destinations[index];
          return Focus(
            key: ValueKey('tv-home-tile:${destination.id}'),
            focusNode: _nodes[destination.id],
            autofocus: destination.id == initialId,
            onKeyEvent: (_, event) => _key(event, index, columns),
            onFocusChange: (focused) {
              if (!focused) {
                return;
              }
              _lastFocusedId = destination.id;
              PageStorage.maybeOf(context)?.writeState(
                context,
                destination.id,
                identifier: ValueKey(widget.storageId),
              );
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final tileContext = _nodes[destination.id]?.context;
                if (mounted &&
                    tileContext != null &&
                    (_nodes[destination.id]?.hasFocus ?? false)) {
                  Scrollable.ensureVisible(
                    tileContext,
                    alignment: 0.5,
                    duration: const Duration(milliseconds: 100),
                  );
                }
              });
            },
            child: Builder(
              builder: (context) {
                final focused = Focus.of(context).hasFocus;
                return Semantics(
                  button: true,
                  label: destination.title,
                  focused: focused,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      _nodes[destination.id]?.requestFocus();
                      destination.onPressed();
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 90),
                      height: 124,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: focused
                            ? Theme.of(context).colorScheme.primaryContainer
                            : Theme.of(
                                context,
                              ).colorScheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: focused ? Colors.white : Colors.white24,
                          width: 3,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(destination.icon, size: 32),
                          const SizedBox(height: 8),
                          Flexible(
                            child: Text(
                              destination.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        }

        return Column(
          children: [
            for (var row = 0; row * columns < widget.destinations.length; row++)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var column = 0; column < columns; column++) ...[
                      if (column > 0) const SizedBox(width: 12),
                      Expanded(
                        child:
                            row * columns + column < widget.destinations.length
                            ? tile(row * columns + column)
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
