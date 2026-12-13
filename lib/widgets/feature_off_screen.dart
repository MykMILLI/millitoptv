import 'package:flutter/material.dart';

/// Shown if a screen is reached (a link, a shortcut, a voice request) for an
/// optional feature that isn't switched on for this household. The entry points
/// are hidden, so this is only a safety net.
class FeatureOffScreen extends StatelessWidget {
  const FeatureOffScreen({super.key, required this.name});
  final String name;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(name)),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(
          '$name isn\'t included with your service. Contact support to add it.',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
    ),
  );
}
