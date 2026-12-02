import 'package:flutter/material.dart';

import '../../theme/millitop_visual_theme.dart';
import '../millitop_focusable.dart';

enum CatalogSourceState { ready, updating, unreachable }

/// What the catalog knows about one source (a library, playlist or server).
class CatalogSourceStatus {
  const CatalogSourceStatus({
    required this.id,
    required this.name,
    required this.state,
    this.updatedAt,
  });

  final String id;
  final String name;
  final CatalogSourceState state;
  final DateTime? updatedAt;
}

/// "Updated 2 min ago" style label for the catalog freshness control.
String formatUpdatedAgo(DateTime? updatedAt, DateTime now) {
  if (updatedAt == null) return 'Not updated yet';
  final diff = now.difference(updatedAt);
  if (diff.inMinutes < 1) return 'Updated just now';
  if (diff.inMinutes < 60) return 'Updated ${diff.inMinutes} min ago';
  if (diff.inHours < 24) return 'Updated ${diff.inHours} h ago';
  if (diff.inHours < 48) return 'Updated yesterday';
  return 'Updated ${diff.inDays} days ago';
}

/// One pill per source so a slow or failing source never blocks the others.
/// Presentation-only: the parent owns loading and retry.
class SourceStatusStrip extends StatelessWidget {
  const SourceStatusStrip({
    super.key,
    required this.statuses,
    required this.onRetry,
  });

  final List<CatalogSourceStatus> statuses;
  final ValueChanged<String> onRetry;

  static const readyColor = Color(0xFF5FE3A0);
  static const errorColor = Color(0xFFFF5A6A);

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [for (final status in statuses) _pill(context, tokens, status)],
    );
  }

  Widget _pill(
    BuildContext context,
    MillitopThemeTokens tokens,
    CatalogSourceStatus status,
  ) {
    final (color, label) = switch (status.state) {
      CatalogSourceState.ready => (readyColor, 'Ready'),
      CatalogSourceState.updating => (tokens.accentColor, 'Updating'),
      CatalogSourceState.unreachable => (errorColor, 'Can’t reach · Retry'),
    };
    final pill = Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: tokens.panelColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: status.state == CatalogSourceState.unreachable
              ? errorColor.withAlpha(128)
              : tokens.softBorder,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '${status.name} · $label',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
    if (status.state != CatalogSourceState.unreachable) return pill;
    return MillitopFocusable(
      borderRadius: 8,
      focusScale: 1.03,
      semanticLabel: 'Retry ${status.name}',
      onPressed: () => onRetry(status.id),
      child: pill,
    );
  }
}
