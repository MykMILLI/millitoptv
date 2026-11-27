import 'package:flutter/material.dart';

class TvMediaTitleDialog extends StatelessWidget {
  const TvMediaTitleDialog({
    super.key,
    required this.title,
    this.description,
    required this.isSeries,
  });
  final String title;
  final String? description;
  final bool isSeries;
  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const ValueKey('tv-media-title-dialog'),
    title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Text(
          description?.trim().isNotEmpty == true
              ? description!
              : 'Ready to open. Full online metadata is available separately.',
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
      OutlinedButton(
        onPressed: () => Navigator.pop(context, 'metadata'),
        child: const Text('Full metadata'),
      ),
      FilledButton(
        autofocus: true,
        key: const ValueKey('tv-media-primary-action'),
        onPressed: () => Navigator.pop(context, 'play'),
        child: Text(isSeries ? 'Episodes' : 'Play'),
      ),
    ],
  );
}
