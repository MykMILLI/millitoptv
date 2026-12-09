import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/device_connection.dart';
import '../services/sound/nfc_tags.dart';
import '../services/sound/sound_hub_client.dart';
import '../services/sound/sound_models.dart';

class NfcTagsScreen extends StatefulWidget {
  const NfcTagsScreen({super.key});
  @override
  State<NfcTagsScreen> createState() => _NfcTagsScreenState();
}

class _NfcTagsScreenState extends State<NfcTagsScreen> {
  final hub = SoundHubClient.instance;
  String nfc = 'none';

  @override
  void initState() {
    super.initState();
    hub.start();
    unawaited(hub.refresh().catchError((_) {}));
    unawaited(NfcTagWriter.availability().then((v) {
      if (mounted) setState(() => nfc = v);
    }));
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _write(NfcTagConfig tag) async {
    final waiting = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text('Write "${tag.name}"'),
        content: const Text('Hold a blank tag against the back of your phone and keep it still.'),
        actions: [
          TextButton(
            onPressed: () {
              unawaited(NfcTagWriter.cancel());
            },
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    final outcome = await NfcTagWriter.write(tag.uri);
    if (mounted) Navigator.of(context, rootNavigator: true).maybePop();
    await waiting;
    _say(NfcTagWriter.explain(outcome));
  }

  Future<void> _test(NfcTagConfig tag) async {
    final run = await NfcAutomation.run(tag.id);
    _say(run.message);
  }

  Future<void> _delete(NfcTagConfig tag) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete "${tag.name}"?'),
        content: const Text('A tag already written will do nothing until you set it up again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true) {
      try {
        await hub.deleteTag(tag.id);
      } catch (_) {
        _say('Could not delete the tag.');
      }
    }
  }

  Future<void> _edit([NfcTagConfig? existing]) async {
    final saved = await showDialog<NfcTagConfig>(
      context: context,
      builder: (ctx) => _TagEditor(existing: existing, snapshot: hub.snapshot),
    );
    if (saved == null) return;
    final tag = saved.id.isEmpty
        ? NfcTagConfig(id: _newId(), name: saved.name, actions: saved.actions)
        : saved;
    try {
      await hub.saveTag(tag);
      if (existing == null && nfc == 'on' && mounted) {
        await _write(tag);
      } else if (existing == null) {
        _say('Saved. Copy its link to write it with any NFC app.');
      }
    } catch (_) {
      _say(hub.error.isEmpty ? 'Could not save the tag.' : hub.error);
    }
  }

  static String _newId() {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final r = math.Random.secure();
    return List.generate(10, (_) => chars[r.nextInt(chars.length)]).join();
  }

  static const _ideas = [
    'Nightstand: move the music to this phone and set the volume low',
    'Front door: pause every room when you leave',
    'Kitchen counter: resume what was last playing in the kitchen',
    'Desk: open Live TV on the office screen',
  ];

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: hub,
      builder: (context, _) {
        final tags = hub.snapshot.tags;
        return Scaffold(
          appBar: AppBar(title: const Text('NFC tags')),
          floatingActionButton: DeviceConnection.instance.isEnrolled
              ? FloatingActionButton.extended(
                  onPressed: () => _edit(),
                  icon: const Icon(Icons.nfc_rounded),
                  label: const Text('New tag'),
                )
              : null,
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
            children: [
              if (nfc == 'off')
                const ListTile(
                  leading: Icon(Icons.warning_amber_rounded, color: Colors.orangeAccent),
                  title: Text('NFC is switched off'),
                  subtitle: Text('Turn it on in your phone settings to write tags.'),
                )
              else if (nfc == 'none')
                const ListTile(
                  leading: Icon(Icons.info_outline),
                  title: Text('This device cannot write tags'),
                  subtitle: Text('You can still set tags up here and write them from a phone with NFC. Anyone in the household can tap them.'),
                ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'A tag stores only a link. What it does is set up here, so you can change it any time without rewriting the tag. Tapping it on any household phone with MILLITOP TV runs the same actions.',
                  style: TextStyle(color: Colors.white70),
                ),
              ),
              if (tags.isEmpty) ...[
                const Text('Ideas to start with', style: TextStyle(fontWeight: FontWeight.w700)),
                for (final idea in _ideas) ListTile(dense: true, leading: const Icon(Icons.lightbulb_outline), title: Text(idea)),
              ],
              for (final t in tags)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.nfc_rounded),
                    title: Text(t.name),
                    subtitle: Text(
                      t.actions.isEmpty ? 'No actions yet' : t.actions.map((a) => _describe(a, hub.snapshot)).join('\n'),
                    ),
                    isThreeLine: t.actions.length > 1,
                    trailing: PopupMenuButton<String>(
                      onSelected: (v) {
                        switch (v) {
                          case 'test':
                            unawaited(_test(t));
                          case 'write':
                            unawaited(_write(t));
                          case 'copy':
                            unawaited(Clipboard.setData(ClipboardData(text: t.uri)).then((_) => _say('Link copied.')));
                          case 'edit':
                            unawaited(_edit(t));
                          case 'delete':
                            unawaited(_delete(t));
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(value: 'test', child: Text('Test now')),
                        if (nfc == 'on') const PopupMenuItem(value: 'write', child: Text('Write to a tag')),
                        const PopupMenuItem(value: 'copy', child: Text('Copy tag link')),
                        const PopupMenuItem(value: 'edit', child: Text('Edit')),
                        const PopupMenuItem(value: 'delete', child: Text('Delete')),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

String _zoneLabel(String id, SoundSnapshot snap) {
  if (id.isEmpty || id == 'here') return 'the phone that taps';
  return snap.zone(id)?.name ?? 'a room that was removed';
}

String _describe(NfcAction a, SoundSnapshot snap) {
  switch (a.type) {
    case 'sound.toggle':
      return 'Play / pause in ${_zoneLabel(a.zoneId, snap)}';
    case 'sound.resume_last':
      return 'Resume last music in ${_zoneLabel(a.zoneId, snap)}';
    case 'sound.transfer':
      return 'Move music to ${_zoneLabel(a.zoneId, snap)}';
    case 'sound.next':
      return 'Next song in ${_zoneLabel(a.zoneId, snap)}';
    case 'sound.volume':
      return 'Volume ${a.value ?? 50}% in ${_zoneLabel(a.zoneId, snap)}';
    default:
      return a.label;
  }
}

class _TagEditor extends StatefulWidget {
  final NfcTagConfig? existing;
  final SoundSnapshot snapshot;
  const _TagEditor({required this.existing, required this.snapshot});
  @override
  State<_TagEditor> createState() => _TagEditorState();
}

class _TagEditorState extends State<_TagEditor> {
  late final name = TextEditingController(text: widget.existing?.name ?? '');
  late List<NfcAction> actions = [...?widget.existing?.actions];

  static const _types = {
    'sound.toggle': 'Play / pause',
    'sound.resume_last': 'Resume what was last playing',
    'sound.transfer': 'Move the music to…',
    'sound.next': 'Next song',
    'sound.volume': 'Set volume',
    'sound.pause_all': 'Pause every room',
    'open:music': 'Open Music',
    'open:livetv': 'Open Live TV',
    'open:rooms': 'Open Rooms',
    'open:home': 'Go to Home',
  };

  String _typeKey(NfcAction a) => a.type == 'open' ? 'open:${a.route}' : a.type;

  NfcAction _build(String key, NfcAction? old) {
    if (key.startsWith('open:')) return NfcAction(type: 'open', route: key.substring(5));
    final needsZone = key != 'sound.pause_all';
    return NfcAction(
      type: key,
      zoneId: needsZone ? (old?.zoneId.isNotEmpty == true ? old!.zoneId : 'here') : '',
      value: key == 'sound.volume' ? (old?.value ?? 40) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final zones = widget.snapshot.zones;
    return AlertDialog(
      title: Text(widget.existing == null ? 'New NFC tag' : 'Edit tag'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: name,
                maxLength: 60,
                decoration: const InputDecoration(labelText: 'Tag name', hintText: 'Nightstand'),
              ),
              const Text('When tapped, do this in order:'),
              for (var i = 0; i < actions.length; i++)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              value: _typeKey(actions[i]),
                              items: [for (final e in _types.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                              onChanged: (v) => setState(() => actions[i] = _build(v!, actions[i])),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Remove',
                            onPressed: () => setState(() => actions.removeAt(i)),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      if (actions[i].type.startsWith('sound.') && actions[i].type != 'sound.pause_all')
                        DropdownButton<String>(
                          isExpanded: true,
                          value: (actions[i].zoneId.isEmpty || actions[i].zoneId == 'here' || zones.any((z) => z.id == actions[i].zoneId)) ? (actions[i].zoneId.isEmpty ? 'here' : actions[i].zoneId) : 'here',
                          items: [
                            const DropdownMenuItem(value: 'here', child: Text('The phone that taps the tag')),
                            for (final z in zones) DropdownMenuItem(value: z.id, child: Text(z.name)),
                          ],
                          onChanged: (v) => setState(() => actions[i] = NfcAction(type: actions[i].type, zoneId: v!, value: actions[i].value)),
                        ),
                      if (actions[i].type == 'sound.volume')
                        Slider(
                          value: (actions[i].value ?? 40).toDouble(),
                          max: 100,
                          divisions: 20,
                          label: '${actions[i].value ?? 40}%',
                          onChanged: (v) => setState(() => actions[i] = NfcAction(type: 'sound.volume', zoneId: actions[i].zoneId, value: v.round())),
                        ),
                    ],
                  ),
                ),
              TextButton.icon(
                onPressed: actions.length >= 8 ? null : () => setState(() => actions.add(_build('sound.toggle', null))),
                icon: const Icon(Icons.add),
                label: const Text('Add an action'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final n = name.text.trim();
            if (n.isEmpty || actions.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Name the tag and add at least one action.')));
              return;
            }
            Navigator.pop(context, NfcTagConfig(id: widget.existing?.id ?? '', name: n, actions: actions));
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
