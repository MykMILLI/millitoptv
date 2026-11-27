import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class TvRemoteChannel {
  final String title;
  final String subtitle;
  final bool playing;
  final bool favorite;
  const TvRemoteChannel(
    this.title,
    this.subtitle, {
    this.playing = false,
    this.favorite = false,
  });
}

class TvRemoteAction {
  final String label;
  final FutureOr<void> Function() run;
  const TvRemoteAction(this.label, this.run);
}

class TvRemoteFilter {
  final String title;
  final String value;
  final List<({String id, String label})> options;
  final FutureOr<void> Function(String) apply;
  const TvRemoteFilter({
    required this.title,
    required this.value,
    required this.options,
    required this.apply,
  });
  String get label {
    for (final option in options) {
      if (option.id == value) return option.label;
    }
    return value;
  }
}

/// TV-only presentation. Player instances, stream configuration and persistence
/// stay owned by LiveTvScreen. The same video element survives fullscreen.
class LiveTvRemoteView extends StatefulWidget {
  final int channelCount;
  final int initialIndex;
  final Object channelRevision;
  final TvRemoteChannel Function(int) channelAt;
  final ValueChanged<int> onChannelFocused;
  final ValueChanged<int> onChannelSelected;
  final String query;
  final ValueChanged<String> onSearch;
  final List<TvRemoteFilter> filters;
  final List<TvRemoteAction> moreActions;
  final VoidCallback onGuide;
  final VoidCallback onBack;
  final VoidCallback onPlayPause;
  final ValueChanged<bool> onFullscreen;
  final ValueChanged<bool>? onChromeVisibility;
  final Widget video;
  final Widget trailing;
  final String nowPlaying;
  final String message;
  final bool loading;
  const LiveTvRemoteView({
    super.key,
    required this.channelCount,
    required this.initialIndex,
    required this.channelRevision,
    required this.channelAt,
    required this.onChannelFocused,
    required this.onChannelSelected,
    required this.query,
    required this.onSearch,
    required this.filters,
    required this.moreActions,
    required this.onGuide,
    required this.onBack,
    required this.onPlayPause,
    required this.onFullscreen,
    this.onChromeVisibility,
    required this.video,
    this.trailing = const SizedBox.shrink(),
    required this.nowPlaying,
    required this.message,
    required this.loading,
  });
  @override
  State<LiveTvRemoteView> createState() => _LiveTvRemoteViewState();
}

class _LiveTvRemoteViewState extends State<LiveTvRemoteView> {
  final _list = GlobalKey<_RemoteListState>();
  final _search = FocusNode(debugLabel: 'TV search');
  final _filters = FocusNode(debugLabel: 'TV filters');
  final _more = FocusNode(debugLabel: 'TV more');
  final _watch = FocusNode(debugLabel: 'TV fullscreen');
  final _player = FocusNode(debugLabel: 'TV player');
  final _pause = FocusNode(debugLabel: 'TV pause');
  bool _fullscreen = false;
  bool _controls = false;
  Timer? _chromeTimer;
  void _armChromeTimer() {
    _chromeTimer?.cancel();
    if (!_fullscreen || !_controls) {
      return;
    }
    _chromeTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || !_fullscreen) {
        return;
      }
      setState(() => _controls = false);
      widget.onChromeVisibility?.call(false);
      _afterFrame(_player.requestFocus);
    });
  }

  @override
  void dispose() {
    _chromeTimer?.cancel();
    for (final node in [_search, _filters, _more, _watch, _player, _pause]) {
      node.dispose();
    }
    super.dispose();
  }

  void _afterFrame(VoidCallback callback) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) callback();
      });
  void _focusChannels({bool first = false}) => _afterFrame(() {
    if (first) _list.currentState?.moveTo(0);
    _list.currentState?.requestFocus();
  });
  void _setFullscreen(bool value) {
    _chromeTimer?.cancel();
    setState(() {
      _fullscreen = value;
      _controls = false;
    });
    widget.onFullscreen(value);
    widget.onChromeVisibility?.call(false);
    if (value) {
      _afterFrame(_player.requestFocus);
    } else {
      _focusChannels();
    }
  }

  void _back() {
    if (_fullscreen && _controls) {
      _chromeTimer?.cancel();
      setState(() => _controls = false);
      widget.onChromeVisibility?.call(false);
      _afterFrame(_player.requestFocus);
    } else if (_fullscreen) {
      _setFullscreen(false);
    } else {
      widget.onBack();
    }
  }

  void _showControls() {
    setState(() => _controls = true);
    widget.onChromeVisibility?.call(true);
    _afterFrame(_pause.requestFocus);
    _armChromeTimer();
  }

  KeyEventResult _playerKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.mediaPlayPause) {
      if (event is KeyDownEvent) widget.onPlayPause();
      return KeyEventResult.handled;
    }
    if ([
      LogicalKeyboardKey.select,
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight,
    ].contains(key)) {
      if (event is KeyDownEvent) {
        if (_fullscreen) {
          _showControls();
        } else {
          _watch.requestFocus();
        }
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<int?> _choose(String title, List<String> labels, {int initial = 0}) =>
      showDialog<int>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 480,
            height: (MediaQuery.sizeOf(context).height * .58)
                .clamp(120.0, 340.0)
                .toDouble(),
            child: _RemoteList(
              count: labels.length,
              initial: initial,
              revision: labels,
              rowHeight: 52,
              onSelected: (index) => Navigator.pop(context, index),
              row: (index) => TvRemoteChannel(labels[index], ''),
              onFocused: (_) {},
              keyPrefix: 'tv-choice',
            ),
          ),
          actions: const [
            Padding(padding: EdgeInsets.all(8), child: Text('Back to cancel')),
          ],
        ),
      );
  Future<void> _openSearch() async {
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _RemoteSearchDialog(query: widget.query),
    );
    if (!mounted) return;
    if (result != null) {
      widget.onSearch(result.trim());
      _focusChannels(first: true);
    } else {
      _search.requestFocus();
    }
  }

  Future<void> _openFilters() async {
    final filterIndex = await _choose('Filters', [
      for (final filter in widget.filters) '${filter.title}: ${filter.label}',
    ]);
    if (!mounted) return;
    if (filterIndex != null) {
      final filter = widget.filters[filterIndex];
      final option = await _choose(filter.title, [
        for (final value in filter.options) value.label,
      ], initial: filter.options.indexWhere((item) => item.id == filter.value));
      if (!mounted) return;
      if (option != null) {
        await filter.apply(filter.options[option].id);
        if (mounted) _focusChannels(first: true);
        return;
      }
    }
    if (mounted) _filters.requestFocus();
  }

  Future<void> _openMore() async {
    final index = await _choose('More', [
      for (final action in widget.moreActions) action.label,
    ]);
    if (!mounted) return;
    if (index != null) await widget.moreActions[index].run();
    if (mounted) _more.requestFocus();
  }

  Widget _button(
    String keyName,
    String label,
    VoidCallback action, {
    FocusNode? node,
  }) => TextButton(
    key: ValueKey(keyName),
    focusNode: node,
    onPressed: action,
    style: ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(68, 40)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 10),
      ),
      foregroundColor: const WidgetStatePropertyAll(Colors.white),
      textStyle: const WidgetStatePropertyAll(
        TextStyle(fontSize: 14, height: 1.1),
      ),
      backgroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? const Color(0xff305c78)
            : const Color(0xff202d3b),
      ),
      side: WidgetStateProperty.resolveWith(
        (states) => BorderSide(
          color: states.contains(WidgetState.focused)
              ? Colors.white
              : Colors.transparent,
          width: 2,
        ),
      ),
    ),
    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
  );
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (_, __) => _back(),
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _back,
        const SingleActivator(LogicalKeyboardKey.goBack): _back,
        const SingleActivator(LogicalKeyboardKey.mediaPlayPause):
            widget.onPlayPause,
      },
      child: Scaffold(
        backgroundColor: const Color(0xff101923),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final rail = (constraints.maxWidth * .38)
                  .clamp(260.0, 400.0)
                  .toDouble();
              const header = 58.0;
              const footer = 106.0;
              return Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: (_, event) {
                  if (event is KeyDownEvent || event is KeyRepeatEvent) {
                    _armChromeTimer();
                  }
                  return KeyEventResult.ignored;
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ExcludeFocus(
                      excluding: _fullscreen,
                      child: Offstage(
                        offstage: _fullscreen,
                        child: Column(
                          children: [
                            Focus(
                              onKeyEvent: (_, event) {
                                if (event.logicalKey ==
                                    LogicalKeyboardKey.arrowDown) {
                                  if (event is KeyDownEvent ||
                                      event is KeyRepeatEvent) {
                                    _focusChannels();
                                  }
                                  return KeyEventResult.handled;
                                }
                                return KeyEventResult.ignored;
                              },
                              child: SizedBox(
                                height: header,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  child: Row(
                                    children: [
                                      _button('tv-back', 'Back', _back),
                                      const SizedBox(width: 10),
                                      const Text(
                                        'Live TV',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 20,
                                        ),
                                      ),
                                      const Spacer(),
                                      _button(
                                        'tv-search',
                                        'Search',
                                        () => unawaited(_openSearch()),
                                        node: _search,
                                      ),
                                      const SizedBox(width: 6),
                                      _button(
                                        'tv-filters',
                                        'Filters',
                                        () => unawaited(_openFilters()),
                                        node: _filters,
                                      ),
                                      const SizedBox(width: 6),
                                      _button(
                                        'tv-guide',
                                        'Guide',
                                        widget.onGuide,
                                      ),
                                      const SizedBox(width: 6),
                                      _button(
                                        'tv-more',
                                        'More',
                                        () => unawaited(_openMore()),
                                        node: _more,
                                      ),
                                      widget.trailing,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: SizedBox(
                                  width: rail,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.all(10),
                                        child: Text(
                                          widget.query.isEmpty
                                              ? '${widget.channelCount} channels'
                                              : '${widget.channelCount} results: ${widget.query}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white70,
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: _RemoteList(
                                          key: _list,
                                          count: widget.channelCount,
                                          initial: widget.initialIndex,
                                          revision: widget.channelRevision,
                                          rowHeight: 66,
                                          row: widget.channelAt,
                                          onFocused: widget.onChannelFocused,
                                          onSelected: widget.onChannelSelected,
                                          onUp: _search.requestFocus,
                                          onRight: _watch.requestFocus,
                                          emptyLabel: widget.loading
                                              ? 'Loading channels...'
                                              : 'No matching channels. Use Search or Filters.',
                                          keyPrefix: 'tv-channel',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // This Positioned and its video subtree keep the same element slot
                    // in both modes, rather than destroying/recreating the video view.
                    Positioned(
                      left: _fullscreen ? 0 : rail + 10,
                      right: _fullscreen ? 0 : 10,
                      top: _fullscreen ? 0 : header + 8,
                      bottom: _fullscreen ? 0 : footer,
                      child: Focus(
                        focusNode: _player,
                        onKeyEvent: _playerKey,
                        child: ExcludeFocus(
                          child: ColoredBox(
                            color: Colors.black,
                            child: widget.video,
                          ),
                        ),
                      ),
                    ),
                    if (!_fullscreen)
                      Positioned(
                        left: rail + 10,
                        right: 10,
                        bottom: 8,
                        height: footer - 12,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.nowPlaying.isEmpty
                                  ? 'Choose a channel, then press OK to play'
                                  : widget.nowPlaying,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                              ),
                            ),
                            Text(
                              widget.message,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Focus(
                              onKeyEvent: (_, event) {
                                if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowLeft ||
                                    event.logicalKey ==
                                        LogicalKeyboardKey.arrowUp) {
                                  if (event is KeyDownEvent) _focusChannels();
                                  return KeyEventResult.handled;
                                }
                                return KeyEventResult.ignored;
                              },
                              child: _button(
                                'tv-watch',
                                'Watch fullscreen',
                                () => _setFullscreen(true),
                                node: _watch,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (_fullscreen && _controls)
                      Positioned(
                        left: 16,
                        right: 16,
                        bottom: 16,
                        child: Material(
                          color: const Color(0xee182330),
                          borderRadius: BorderRadius.circular(10),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    widget.nowPlaying,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Colors.white),
                                  ),
                                ),
                                _button(
                                  'tv-pause',
                                  'Play / Pause',
                                  widget.onPlayPause,
                                  node: _pause,
                                ),
                                const SizedBox(width: 8),
                                _button(
                                  'tv-exit-fullscreen',
                                  'Exit fullscreen',
                                  () => _setFullscreen(false),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
}

class _RemoteSearchDialog extends StatefulWidget {
  final String query;
  const _RemoteSearchDialog({required this.query});
  @override
  State<_RemoteSearchDialog> createState() => _RemoteSearchDialogState();
}

class _RemoteSearchDialogState extends State<_RemoteSearchDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.query,
  );
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Search channels'),
    content: SizedBox(
      width: 480,
      child: TextField(
        key: const ValueKey('tv-search-field'),
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.search,
        onSubmitted: (value) => Navigator.pop(context, value),
        decoration: const InputDecoration(
          hintText: 'Channel name, for example HGTV',
          helperText: 'Search all loaded channels in the current source scope',
        ),
      ),
    ),
    actions: const [
      Padding(
        padding: EdgeInsets.all(8),
        child: Text('Use the keyboard Search key. Back cancels.'),
      ),
    ],
  );
}

class _RemoteList extends StatefulWidget {
  final int count;
  final int initial;
  final Object revision;
  final double rowHeight;
  final TvRemoteChannel Function(int) row;
  final ValueChanged<int> onFocused;
  final ValueChanged<int> onSelected;
  final VoidCallback? onUp;
  final VoidCallback? onRight;
  final String emptyLabel;
  final String keyPrefix;
  const _RemoteList({
    super.key,
    required this.count,
    required this.initial,
    required this.revision,
    required this.rowHeight,
    required this.row,
    required this.onFocused,
    required this.onSelected,
    this.onUp,
    this.onRight,
    this.emptyLabel = 'No options',
    required this.keyPrefix,
  });
  @override
  State<_RemoteList> createState() => _RemoteListState();
}

class _RemoteListState extends State<_RemoteList> {
  final _focus = FocusNode(debugLabel: 'TV virtual list');
  final _scroll = ScrollController();
  late int _index = widget.initial
      .clamp(0, widget.count > 0 ? widget.count - 1 : 0)
      .toInt();
  bool _focused = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _reveal();
        if (widget.count > 0) widget.onFocused(_index);
      }
    });
  }

  @override
  void didUpdateWidget(covariant _RemoteList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.revision, widget.revision)) {
      _index = (oldWidget.count == 0 ? widget.initial : _index)
          .clamp(0, widget.count > 0 ? widget.count - 1 : 0)
          .toInt();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _reveal();
          if (widget.count > 0) widget.onFocused(_index);
        }
      });
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void requestFocus() => _focus.requestFocus();
  void moveTo(int index) {
    setState(
      () => _index = index
          .clamp(0, widget.count > 0 ? widget.count - 1 : 0)
          .toInt(),
    );
    if (widget.count > 0) widget.onFocused(_index);
    _reveal();
  }

  void _reveal() {
    if (!_scroll.hasClients) return;
    final top = _index * widget.rowHeight;
    final bottom = top + widget.rowHeight;
    final position = _scroll.position;
    final target = top < position.pixels
        ? top
        : bottom > position.pixels + position.viewportDimension
        ? bottom - position.viewportDimension
        : position.pixels;
    _scroll.jumpTo(target.clamp(0.0, position.maxScrollExtent).toDouble());
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final directional = [
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.pageUp,
      LogicalKeyboardKey.pageDown,
      LogicalKeyboardKey.home,
      LogicalKeyboardKey.end,
    ];
    final activation =
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.numpadEnter;
    if (!activation && !directional.contains(key)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyUpEvent) return KeyEventResult.handled;
    if (activation) {
      if (event is KeyDownEvent && widget.count > 0) widget.onSelected(_index);
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp &&
        _index == 0 &&
        widget.onUp != null) {
      widget.onUp!();
    } else if (key == LogicalKeyboardKey.arrowUp) {
      moveTo(_index - 1);
    } else if (key == LogicalKeyboardKey.arrowDown) {
      moveTo(_index + 1);
    } else if (key == LogicalKeyboardKey.pageDown) {
      moveTo(_index + 6);
    } else if (key == LogicalKeyboardKey.pageUp) {
      moveTo(_index - 6);
    } else if (key == LogicalKeyboardKey.home) {
      moveTo(0);
    } else if (key == LogicalKeyboardKey.end) {
      moveTo(widget.count - 1);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      widget.onRight?.call();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _focus,
    autofocus: true,
    onKeyEvent: _key,
    onFocusChange: (value) {
      if (mounted) setState(() => _focused = value);
    },
    child: widget.count == 0
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                widget.emptyLabel,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          )
        : ListView.builder(
            controller: _scroll,
            itemCount: widget.count,
            itemExtent: widget.rowHeight,
            itemBuilder: (context, index) {
              final item = widget.row(index);
              final active = _focused && index == _index;
              return Semantics(
                selected: index == _index,
                button: true,
                label: '${item.title}${item.playing ? ', now playing' : ''}',
                child: Material(
                  key: ValueKey('${widget.keyPrefix}-$index'),
                  color: active
                      ? const Color(0xff305c78)
                      : const Color(0xff182330),
                  child: InkWell(
                    canRequestFocus: false,
                    onTap: () {
                      moveTo(index);
                      requestFocus();
                      widget.onSelected(index);
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: active ? Colors.white : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      child: Row(
                        children: [
                          if (item.playing)
                            const Padding(
                              padding: EdgeInsets.only(right: 6),
                              child: Icon(
                                Icons.play_arrow,
                                color: Colors.lightGreenAccent,
                                size: 18,
                              ),
                            ),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.title,
                                  maxLines: item.subtitle.isEmpty ? 2 : 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                  ),
                                ),
                                if (item.subtitle.isNotEmpty)
                                  Text(
                                    item.subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 11,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (item.favorite)
                            const Icon(
                              Icons.star,
                              color: Colors.amber,
                              size: 16,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
  );
}
