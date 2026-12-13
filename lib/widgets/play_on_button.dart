import 'dart:async';

import 'package:flutter/material.dart';

import '../services/device_connection.dart';
import '../services/music_service.dart';
import '../services/sound/sound_hub_client.dart';
import '../services/sound/sound_models.dart';

/// What to send to another device: the song playing now followed by what
/// plays next, and how far into the first one this device is.
class PlayOnRequest {
  final List<MusicTrack> tracks;
  final Duration position;
  const PlayOnRequest({required this.tracks, this.position = Duration.zero});
}

/// "Play on…" - the Spotify-Connect style button. It sits next to Cast and
/// moves what is playing to any other MILLITOP device signed in to the same
/// account (phone, tablet, TV, PC) or to a room, keeping the place in the
/// song. Hidden until this device is linked to an account.
class PlayOnButton extends StatelessWidget {
  const PlayOnButton({
    super.key,
    required this.requestBuilder,
    this.color,
    this.iconSize,
  });

  final PlayOnRequest? Function() requestBuilder;
  final Color? color;
  final double? iconSize;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: DeviceConnection.instance.status,
    builder: (context, _) {
      if (!DeviceConnection.instance.isConnected) {
        return const SizedBox.shrink();
      }
      return IconButton(
        tooltip: 'Play on another device',
        color: color,
        iconSize: iconSize,
        icon: const Icon(Icons.devices_rounded),
        onPressed: () => unawaited(showPlayOnSheet(context, requestBuilder)),
      );
    },
  );
}

Future<void> showPlayOnSheet(
  BuildContext context,
  PlayOnRequest? Function() requestBuilder,
) async {
  final request = requestBuilder();
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (request == null || request.tracks.isEmpty) {
    messenger?.showSnackBar(
      const SnackBar(content: Text('Start a song first, then pick a device.')),
    );
    return;
  }
  final hub = SoundHubClient.instance..start();
  unawaited(hub.refresh().catchError((_) {}));
  final target = await showModalBottomSheet<SoundZone>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: ListenableBuilder(
        listenable: hub,
        builder: (ctx, _) {
          final snap = hub.snapshot;
          final online = {
            for (final p in snap.players) p.id: p.online,
          };
          final zones = [
            for (final z in snap.zones)
              if (z.id != hub.mySoloZone) z,
          ];
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.7,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 12),
              children: [
                ListTile(
                  title: const Text(
                    'Play on…',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
                  ),
                  subtitle: Text(
                    'Keeps your place in "${request.tracks.first.title}".',
                  ),
                ),
                if (zones.isEmpty)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 8, 20, 20),
                    child: Text(
                      'No other devices found. Open MILLITOP TV on your other '
                      'phone, tablet, TV or PC, signed in to this account, and '
                      'it will appear here.',
                    ),
                  ),
                for (final z in zones)
                  Builder(
                    builder: (_) {
                      final ready = z.solo
                          ? (online[z.playerIds.isEmpty ? '' : z.playerIds.first] ??
                                false)
                          : z.playerIds.any((p) => online[p] ?? false);
                      return ListTile(
                        enabled: ready,
                        leading: Icon(
                          z.solo
                              ? Icons.devices_other_rounded
                              : Icons.speaker_group_rounded,
                        ),
                        title: Text(z.name),
                        subtitle: Text(ready ? 'Available' : 'Offline'),
                        onTap: ready ? () => Navigator.pop(ctx, z) : null,
                      );
                    },
                  ),
              ],
            ),
          );
        },
      ),
    ),
  );
  if (target == null) {
    return;
  }
  try {
    await hub.playIn(
      target.id,
      request.tracks,
      0,
      position: request.position,
    );
    messenger?.showSnackBar(
      SnackBar(content: Text('Playing on ${target.name}')),
    );
  } catch (_) {
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          hub.error.isEmpty ? 'Could not start playback there.' : hub.error,
        ),
      ),
    );
  }
}
