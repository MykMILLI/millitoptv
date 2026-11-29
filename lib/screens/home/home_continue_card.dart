import 'package:flutter/material.dart';

import '../../theme/millitop_visual_theme.dart';
import '../../widgets/millitop_focusable.dart';

/// One uniform card in Home's "Continue watching" row: artwork (or a
/// gradient), a kind badge, a progress line, then title and one line of info.
class HomeContinueCard extends StatelessWidget {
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

  static double heightFor(double imageHeight) => imageHeight + 76;

  Future<void> _confirmRemove(BuildContext context) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove from Continue watching?'),
        content: Text(title),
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
    if (remove == true) onRemove?.call();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final url = imageUrl?.trim() ?? '';
    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [badgeColor.withAlpha(210), tokens.panelColor],
        ),
      ),
      child: Center(
        child: Icon(icon, size: 52, color: Colors.white.withAlpha(220)),
      ),
    );
    return SizedBox(
      width: width,
      child: MillitopFocusable(
        borderRadius: 18,
        semanticLabel: '$badge: $title. $subtitle',
        onPressed: onPressed,
        onSecondaryAction: onRemove == null ? null : () => _confirmRemove(context),
        child: Container(
          color: Colors.white.withAlpha(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: imageHeight,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (url.isEmpty)
                      placeholder
                    else
                      Image.network(
                        url,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => placeholder,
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
                          color: badgeColor,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          badge,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                    if (progress != null)
                      Positioned(
                        left: 14,
                        right: 14,
                        bottom: 12,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: progress!.clamp(0.0, 1.0),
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
                  title,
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
                  subtitle,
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
