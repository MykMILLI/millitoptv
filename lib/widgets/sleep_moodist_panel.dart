import 'dart:async';

import 'package:flutter/material.dart';

import '../services/home_preferences.dart';
import '../services/moodist_frame.dart';
import '../services/profile_sync.dart';

/// The real Moodist (the family's own copy) inside Sleep Mode in the web app.
/// What is set there is saved to the profile, so the same mix is waiting each
/// night on any device.
class SleepMoodistPanel extends StatefulWidget {
  const SleepMoodistPanel({super.key, required this.profileId});
  final int profileId;

  @override
  State<SleepMoodistPanel> createState() => _SleepMoodistPanelState();
}

class _SleepMoodistPanelState extends State<SleepMoodistPanel> {
  String _url = 'https://sleep.millitop.net';
  bool _loaded = false;
  bool _saved = false;
  void Function()? _stopListening;

  String get _origin => Uri.parse(_url).origin;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final url = await HomePreferences().sleepUrl(widget.profileId);
    if (!mounted) {
      return;
    }
    setState(() {
      _url = url;
      _loaded = true;
    });
    _stopListening = listenMoodist(_origin, _onMessage);
  }

  Future<void> _onMessage(Map<String, dynamic> message) async {
    final prefs = HomePreferences();
    switch (message['type']) {
      case 'moodist-ready':
        final saved = await prefs.sleepMoodistState(widget.profileId);
        postToMoodist(_origin, {'type': 'moodist-restore', 'state': saved});
      case 'moodist-state':
        final raw = message['state'];
        if (raw is! Map) {
          return;
        }
        final state = {
          for (final entry in raw.entries)
            if (entry.value is String) entry.key.toString(): entry.value as String,
        };
        try {
          await prefs.setSleepMoodistState(widget.profileId, state);
          ProfileSync.schedulePush(widget.profileId);
          if (mounted) {
            setState(() => _saved = true);
          }
        } catch (_) {}
    }
  }

  @override
  void dispose() {
    _stopListening?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!moodistFrameSupported) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: 520,
            width: double.infinity,
            child: _loaded
                ? moodistFrame(_url)
                : const Center(child: CircularProgressIndicator()),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(
              _saved ? Icons.cloud_done_outlined : Icons.cloud_queue,
              size: 16,
              color: Colors.white60,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                _saved
                    ? 'Your mix is saved to this profile.'
                    : 'Your mix is saved to this profile as you change it.',
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
