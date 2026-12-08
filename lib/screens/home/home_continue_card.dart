import 'package:millitop_tv/widgets/net_image.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../services/preview_playback.dart';
import '../../theme/millitop_visual_theme.dart';
import '../../widgets/millitop_focusable.dart';

/// One uniform card in Home's "Continue watching" row: artwork (or a
/// gradient), a kind badge, a progress line, then title and one line of info.
class HomeContinueCard extends StatefulWidget {
  const HomeContinueCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.badgeColor,
    required this.icon,
    required this.onPressed,
    this.imageUrl,
    this.progress,
    this.width = 300,
    this.imageHeight = 168,
    this.onRemove,
    this.preview,
    this.previewKey,
  });

  final String title;
  final String subtitle;
  final String badge;
  final Color badgeColor;
  final IconData icon;
  final VoidCallback onPressed;
  final String? imageUrl;
  final double? progress;
  final double width;
  final double imageHeight;

  /// Removes this item from Continue watching (long-press or Menu key).
  final VoidCallback? onRemove;

  /// Finds the stream to preview when the card stays highlighted.
  final Future<PreviewStream?> Function()? preview;
  final String? previewKey;

  static double heightFor(double imageHeight) => imageHeight + 76;

  @override
  State<HomeContinueCard> createState() => _HomeContinueCardState();
}

class _HomeContinueCardState extends State<HomeContinueCard> {
  Timer? _dwell;
  bool _highlighted = false;

  String get _key => widget.previewKey ?? 'card:${widget.title}';

  void _onHighlight(bool highlighted) {
    _highlighted = highlighted;
    _dwell?.cancel();
    final preview = widget.preview;
    if (preview == null || !PreviewPlayback.isAvailable) return;
    if (!highlighted) {
      unawaited(PreviewPlayback.instance.stop(_key));
      return;
    }
    // Start only after resting on the card, so scrolling past costs nothing.
    _dwell = Timer(const Duration(milliseconds: 1100), () async {
      final stream = await preview();
      if (stream == null || !mounted || !_highlighted) return;
      await PreviewPlayback.instance.start(_key, stream);
    });
  }

  @override
  void dispose() {
    _dwell?.cancel();
    unawaited(PreviewPlayback.instance.stop(_key));
    super.dispose();
  }

  Future<void> _confirmRemove(BuildContext context) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove from Continue watching?'),
        content: Text(widget.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (remove == true) widget.onRemove?.call();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final url = widget.imageUrl?.trim() ?? '';
    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [widget.badgeColor.withAlpha(210), tokens.panelColor],
        ),
      ),
      child: Center(
        child: Icon(widget.icon, size: 52, color: Colors.white.withAlpha(220)),
      ),
    );
    return SizedBox(
      width: widget.width,
      child: MillitopFocusable(
        borderRadius: 18,
        semanticLabel: '${widget.badge}: ${widget.title}. ${widget.subtitle}',
        onPressed: () async {
          // Free the provider stream before the full player opens.
          _dwell?.cancel();
          await PreviewPlayback.instance.stop(_key);
          widget.onPressed();
        },
        onSecondaryAction: widget.onRemove == null ? null : () => _confirmRemove(context),
        onHighlightChanged: _onHighlight,
        child: Container(
          color: Colors.white.withAlpha(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: widget.imageHeight,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (url.isEmpty)
                      placeholder
                    else
                      NetImage(
                        url,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => placeholder,
                      ),
                    if (widget.preview != null)
                      ListenableBuilder(
                        listenable: PreviewPlayback.instance,
                        builder: (context, _) {
                          final preview = PreviewPlayback.instance;
                          final video = preview.video;
                          if (preview.activeKey != _key || video == null) {
                            return const SizedBox.shrink();
                          }
                          return Video(
                            controller: video,
                            controls: NoVideoControls,
                            fit: BoxFit.cover,
                          );
                        },
                      ),
                    Positioned(
                      top: 12,
                      left: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: widget.badgeColor,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          widget.badge,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                    if (widget.progress != null)
                      Positioned(
                        left: 14,
                        right: 14,
                        bottom: 12,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: widget.progress!.clamp(0.0, 1.0),
                            minHeight: 6,
                            color: Colors.white,
                            backgroundColor: Colors.white.withAlpha(50),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 3, 14, 12),
                child: Text(
                  widget.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15, color: tokens.mutedColor),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
