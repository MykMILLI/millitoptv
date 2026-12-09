import 'dart:async';

import 'package:flutter/material.dart';

import '../services/device_connection.dart';
import '../services/music_service.dart';
import '../services/sound/nfc_tags.dart';
import '../services/sound/sound_hub_client.dart';
import '../services/sound/sound_models.dart';

String _clock(int ms) {
  final s = (ms < 0 ? 0 : ms) ~/ 1000;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

String _zoneName(SoundSnapshot snap, String id, String myId) {
  final z = snap.zone(id);
  if (z == null) return 'Unknown room';
  return z.solo && z.playerIds.contains(myId) ? '${z.name} (this device)' : z.name;
}

/// Picks a room and starts the given songs there, from [position].
Future<void> showPlayInRoomsSheet(
  BuildContext context, {
  required List<MusicTrack> tracks,
  required int index,
  Duration position = Duration.zero,
}) async {
  final hub = SoundHubClient.instance..start();
  try {
    await hub.refresh();
  } catch (_) {}
  if (!context.mounted) return;
  final snap = hub.snapshot;
  final zones = [...snap.zones]..sort((a, b) => a.solo == b.solo ? 0 : (a.solo ? 1 : -1));
  final picked = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          const ListTile(
            title: Text('Play in…', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text('Every device in a room plays together, in sync.'),
          ),
          if (zones.isEmpty)
            const ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('No rooms yet'),
              subtitle: Text('Open MILLITOP TV on your other devices and they will appear here.'),
            ),
          for (final z in zones)
            ListTile(
              leading: Icon(z.solo ? Icons.speaker_outlined : Icons.speaker_group_rounded),
              title: Text(_zoneName(snap, z.id, hub.myId)),
              subtitle: Text(z.solo ? 'Single device' : '${z.playerIds.length} devices'),
              onTap: () => Navigator.pop(ctx, z.id),
            ),
        ],
      ),
    ),
  );
  if (picked == null || tracks.isEmpty) return;
  try {
    await hub.playIn(picked, tracks, index.clamp(0, tracks.length - 1), position: position);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Playing in ${_zoneName(hub.snapshot, picked, hub.myId)}')),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(hub.error.isEmpty ? 'Could not start playback.' : hub.error)));
    }
  }
}

class RoomsScreen extends StatefulWidget {
  const RoomsScreen({super.key});
  @override
  State<RoomsScreen> createState() => _RoomsScreenState();
}

class _RoomsScreenState extends State<RoomsScreen> {
  final hub = SoundHubClient.instance;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    hub.start();
    unawaited(hub.refresh().catchError((_) {}));
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && hub.snapshot.sessions.any((s) => s.playing)) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(hub.error.isEmpty ? 'That did not work.' : hub.error)),
        );
      }
    }
  }

  Future<void> _moveTo(SoundSession s) async {
    final snap = hub.snapshot;
    final target = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: const Text('Send playback to…', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                'Keeps your place in "${s.track?.title ?? 'this song'}".',
              ),
            ),
            ListTile(
              leading: const Icon(Icons.smartphone_rounded),
              title: const Text('This device'),
              onTap: () => Navigator.pop(ctx, hub.mySoloZone),
            ),
            for (final z in snap.zones)
              if (z.id != s.zoneId && z.id != hub.mySoloZone)
                ListTile(
                  leading: Icon(z.solo ? Icons.speaker_outlined : Icons.speaker_group_rounded),
                  title: Text(z.name),
                  onTap: () => Navigator.pop(ctx, z.id),
                ),
          ],
        ),
      ),
    );
    if (target != null && target != s.zoneId) {
      await _run(() => hub.transfer(target, fromZoneId: s.zoneId));
    }
  }

  Future<void> _editRoom([SoundZone? zone]) async {
    final snap = hub.snapshot;
    final name = TextEditingController(text: zone?.name ?? '');
    final chosen = {...?zone?.playerIds};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(zone == null ? 'New room' : 'Edit room'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: name,
                    maxLength: 60,
                    decoration: const InputDecoration(labelText: 'Room name', hintText: 'Downstairs'),
                  ),
                  const Text('Devices that play together'),
                  for (final p in snap.players)
                    CheckboxListTile(
                      dense: true,
                      value: chosen.contains(p.id),
                      title: Text(p.id == hub.myId ? '${p.name} (this device)' : p.name),
                      subtitle: Text(p.online ? 'Online' : 'Offline'),
                      onChanged: (v) => set(() => v == true ? chosen.add(p.id) : chosen.remove(p.id)),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
          ],
        ),
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    final groups = snap.zones.where((z) => !z.solo && z.id != zone?.id).toList()
      ..add(SoundZone(id: zone?.id ?? '', name: name.text.trim(), playerIds: chosen.toList(), solo: false));
    await _run(() => hub.saveZones(groups));
  }

  Future<void> _deleteRoom(SoundZone z) async {
    final groups = hub.snapshot.zones.where((x) => !x.solo && x.id != z.id).toList();
    await _run(() => hub.saveZones(groups));
  }

  Widget _nowPlaying(SoundSession s) {
    final snap = hub.snapshot;
    final t = s.track;
    final pos = s.positionAt(hub.serverNow);
    final total = (t?.durationSeconds ?? 0) * 1000;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.graphic_eq_rounded, size: 18),
                const SizedBox(width: 6),
                Expanded(child: Text(_zoneName(snap, s.zoneId, hub.myId), style: const TextStyle(fontWeight: FontWeight.w700))),
                Text(s.playing ? 'Playing' : 'Paused', style: const TextStyle(color: Colors.white70)),
              ],
            ),
            const SizedBox(height: 8),
            Text(t?.title ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            Text('${t?.artist ?? ''} · ${t?.album ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70)),
            if (total > 0) ...[
              LinearProgressIndicator(value: (pos / total).clamp(0.0, 1.0)),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [Text(_clock(pos)), Text(_clock(total))],
              ),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Previous',
                  onPressed: () => _run(() => hub.command({'action': 'prev', 'zoneId': s.zoneId})),
                  icon: const Icon(Icons.skip_previous_rounded),
                ),
                IconButton.filled(
                  tooltip: s.playing ? 'Pause' : 'Play',
                  onPressed: () => _run(() => hub.command({'action': s.playing ? 'pause' : 'resume', 'zoneId': s.zoneId})),
                  icon: Icon(s.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                ),
                IconButton(
                  tooltip: 'Next',
                  onPressed: () => _run(() => hub.command({'action': 'next', 'zoneId': s.zoneId})),
                  icon: const Icon(Icons.skip_next_rounded),
                ),
              ],
            ),
            Row(
              children: [
                const Icon(Icons.volume_down_rounded, size: 20),
                Expanded(
                  child: Slider(
                    value: s.volume.toDouble().clamp(0, 100),
                    max: 100,
                    onChanged: (_) {},
                    onChangeEnd: (v) => _run(() => hub.command({'action': 'volume', 'zoneId': s.zoneId, 'value': v.round()})),
                  ),
                ),
                const Icon(Icons.volume_up_rounded, size: 20),
              ],
            ),
            Wrap(
              spacing: 8,
              children: [
                if (s.zoneId != hub.mySoloZone)
                  OutlinedButton.icon(
                    onPressed: () => _run(() => hub.transfer(hub.mySoloZone, fromZoneId: s.zoneId)),
                    icon: const Icon(Icons.smartphone_rounded),
                    label: const Text('Bring to this device'),
                  ),
                OutlinedButton.icon(
                  onPressed: () => _moveTo(s),
                  icon: const Icon(Icons.cast_connected_rounded),
                  label: const Text('Send to…'),
                ),
                TextButton(
                  onPressed: () => _run(() => hub.command({'action': 'stop', 'zoneId': s.zoneId})),
                  child: const Text('Stop'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: hub,
      builder: (context, _) {
        final snap = hub.snapshot;
        final groups = snap.zones.where((z) => !z.solo).toList();
        final sessions = snap.sessions.where((s) => s.track != null && s.status != 'stopped').toList()
          ..sort((a, b) => a.zoneId.compareTo(b.zoneId));
        return Scaffold(
          appBar: AppBar(title: const Text('Rooms & speakers')),
          floatingActionButton: DeviceConnection.instance.isEnrolled
              ? FloatingActionButton.extended(
                  onPressed: () => _editRoom(),
                  icon: const Icon(Icons.add),
                  label: const Text('New room'),
                )
              : null,
          body: !DeviceConnection.instance.isEnrolled
              ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Pair this device with your Millitop server to use rooms.')))
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  children: [
                    if (hub.error.isNotEmpty)
                      Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(hub.error, style: const TextStyle(color: Colors.orangeAccent))),
                    const Text('Now playing', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    if (sessions.isEmpty)
                      const Text('Nothing is playing. Open Music and choose “Play in rooms”, or tap an NFC tag.', style: TextStyle(color: Colors.white70)),
                    for (final s in sessions) _nowPlaying(s),
                    const SizedBox(height: 20),
                    const Text('Rooms', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                    const Text('A room is a group of devices that play the same music at the same time.', style: TextStyle(color: Colors.white70)),
                    if (groups.isEmpty)
                      const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('No rooms yet. Use “New room” to group devices.')),
                    for (final z in groups)
                      ListTile(
                        leading: const Icon(Icons.speaker_group_rounded),
                        title: Text(z.name),
                        subtitle: Text(z.playerIds.map((id) => snap.players.where((p) => p.id == id).map((p) => p.name).firstOrNull ?? 'Unknown').join(', ')),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(tooltip: 'Edit', onPressed: () => _editRoom(z), icon: const Icon(Icons.edit_outlined)),
                            IconButton(tooltip: 'Delete', onPressed: () => _deleteRoom(z), icon: const Icon(Icons.delete_outline)),
                          ],
                        ),
                      ),
                    const SizedBox(height: 20),
                    const Text('Devices', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                    const Text('Whatever speaker is connected to a device (Bluetooth, USB, HDMI, wired) plays what that device plays.', style: TextStyle(color: Colors.white70)),
                    for (final p in snap.players)
                      ListTile(
                        leading: Icon(Icons.circle, size: 12, color: p.online ? Colors.greenAccent : Colors.white24),
                        title: Text(p.id == hub.myId ? '${p.name} (this device)' : p.name),
                        subtitle: Text(p.online ? 'Online' : 'Offline'),
                      ),
                    const SizedBox(height: 20),
                    const Text('Cast this screen', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                    const Text('Mirror this phone to a Chromecast, Google TV or Miracast display using Android\'s own screen cast.', style: TextStyle(color: Colors.white70)),
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            final opened = await NfcTagWriter.openCastSettings();
                            if (!opened && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Open Cast screen from your phone\'s quick settings.')));
                            }
                          },
                          icon: const Icon(Icons.cast_rounded),
                          label: const Text('Cast screen'),
                        ),
                      ),
                    ),
                    if (!snap.persistent)
                      const Padding(
                        padding: EdgeInsets.only(top: 16),
                        child: Text(
                          'Rooms and NFC tags are held in server memory and reset if the dashboard restarts. Apply sound-schema.sql to keep them.',
                          style: TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                      ),
                  ],
                ),
        );
      },
    );
  }
}
