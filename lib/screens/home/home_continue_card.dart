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
    this.onMarkPlayed,
    this.onGoToSeries,
    this.percentLabel,
    this.completed = false,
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

  /// Marks this item as played (hides it, or moves a show to its next episode).
  final VoidCallback? onMarkPlayed;

  /// Opens the show's page (series only).
  final VoidCallback? onGoToSeries;

  /// "42%": how much has been watched, shown on the card beside the bar.
  final String? percentLabel;

  /// Shown with a "Completed" tag instead of a percentage.
  final bool completed;

  /// Finds the stream to preview when the card stays highlighted.
  final Future<PreviewStream?> Function()? preview;
  final String? previewKey;

  static double heightFor(double imageHeight) => imageHeight + 62;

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

  bool get _hasMenu =>
      widget.onRemove != null ||
      widget.onMarkPlayed != null ||
      widget.onGoToSeries != null;

  /// Long-press, the Menu key, or the "⋮" button.
  Future<void> _openMenu(BuildContext context) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(widget.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        children: [
          if (widget.onMarkPlayed != null)
            ListTile(
              autofocus: true,
              leading: const Icon(Icons.check_circle_outline),
              title: const Text('Mark as played'),
              onTap: () => Navigator.of(dialogContext).pop('played'),
            ),
          if (widget.onGoToSeries != null)
            ListTile(
              autofocus: widget.onMarkPlayed == null,
              leading: const Icon(Icons.tv_outlined),
              title: const Text('Go to series'),
              onTap: () => Navigator.of(dialogContext).pop('series'),
            ),
          if (widget.onRemove != null)
            ListTile(
              autofocus:
                  widget.onMarkPlayed == null && widget.onGoToSeries == null,
              leading: const Icon(Icons.remove_circle_outline),
              title: const Text('Remove from Continue watching'),
              onTap: () => Navigator.of(dialogContext).pop('remove'),
            ),
          ListTile(
            leading: const Icon(Icons.close),
            title: const Text('Cancel'),
            onTap: () => Navigator.of(dialogContext).pop(),
          ),
        ],
      ),
    );
    if (choice == 'played') widget.onMarkPlayed?.call();
    if (choice == 'series') widget.onGoToSeries?.call();
    if (choice == 'remove') widget.onRemove?.call();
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
        onSecondaryAction: _hasMenu ? () => _openMenu(context) : null,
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
                      top: 8,
                      left: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: widget.badgeColor,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          widget.badge,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                    if (widget.progress != null)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: ClipRRect(
                          borderRadius: BorderRadius.zero,
                          child: LinearProgressIndicator(
                            value: widget.progress!.clamp(0.0, 1.0),
                            minHeight: 5,
                            // Watched part in red over a dark track, so the
                            // two parts can be told apart at a glance.
                            color: const Color(0xFFE5484D),
                            backgroundColor: Colors.black.withAlpha(170),
                          ),
                        ),
                      ),
                    if (widget.completed || widget.percentLabel != null)
                      Positioned(
                        right: 8,
                        bottom: widget.progress != null ? 11 : 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: widget.completed
                                ? const Color(0xFF16A34A)
                                : Colors.black.withAlpha(185),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            widget.completed
                                ? 'Completed'
                                : widget.percentLabel!,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    if (_hasMenu)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: ExcludeFocus(
                          child: Material(
                            color: Colors.black.withAlpha(120),
                            shape: const CircleBorder(),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              canRequestFocus: false,
                              onTap: () => _openMenu(context),
                              child: const Padding(
                                padding: EdgeInsets.all(4),
                                child: Icon(
                                  Icons.more_vert,
                                  size: 18,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
                child: Text(
                  widget.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: tokens.mutedColor),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
