import 'dart:async';
import 'package:flutter/material.dart';

class TvPipBar extends StatefulWidget {
  const TvPipBar({
    super.key,
    required this.title,
    required this.preview,
    required this.onExpand,
    required this.onStop,
  });
  final String title;
  final Widget preview;
  final Future<void> Function() onExpand;
  final Future<void> Function() onStop;
  @override
  State<TvPipBar> createState() => _TvPipBarState();
}

class _TvPipBarState extends State<TvPipBar> {
  bool _busy = false;
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Playback action failed. Please retry.'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Material(
    key: const ValueKey('tv-pip-bar'),
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    child: SizedBox(
      height: 104,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            SizedBox(
              width: 144,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: ExcludeFocus(child: widget.preview),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Now playing: ${widget.title}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              key: const ValueKey('tv-pip-expand'),
              onPressed: _busy ? null : () => unawaited(_run(widget.onExpand)),
              icon: const Icon(Icons.open_in_full),
              label: const Text('Expand'),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              key: const ValueKey('tv-pip-stop'),
              onPressed: _busy ? null : () => unawaited(_run(widget.onStop)),
              icon: const Icon(Icons.stop),
              label: const Text('Stop & close'),
            ),
          ],
        ),
      ),
    ),
  );
}
