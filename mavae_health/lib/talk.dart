part of 'main.dart';

// ------------------------------------------------------------------ walkie-talkie
// Pick who to talk to, then hold the button while you talk (or tap to start and tap to send).
// The clip goes to Home Hub; their phones play it out loud straight away, even with Mavae closed.

Future<void> openTalk(BuildContext context, {String? to}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: const Color(0xFF120D24),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => TalkSheet(to: to),
    );

class TalkSheet extends StatefulWidget {
  const TalkSheet({super.key, this.to});

  final String? to;

  @override
  State<TalkSheet> createState() => _TalkSheetState();
}

class _TalkSheetState extends State<TalkSheet> {
  static const _max = 60;                          // seconds a clip can be
  List<String> _family = const [];
  Set<String> _to = <String>{};
  List<Map<String, dynamic>> _clips = const [];
  String _me = '';
  bool _hold = true;                               // hold to talk (true) or tap to start, tap to send (false)
  bool _recording = false;
  bool _starting = false;
  bool _stopWanted = false;                        // let go before the microphone had started
  bool _sending = false;
  DateTime? _since;
  Timer? _tick;
  String _status = '';

  @override
  void initState() {
    super.initState();
    talkTick.addListener(_refresh);
    _init();
  }

  @override
  void dispose() {
    talkTick.removeListener(_refresh);
    _tick?.cancel();
    if (_recording) _device.invokeMethod('run', {'action': 'talk_stop', 'send': false});
    super.dispose();
  }

  Future<void> _init() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _hold = p.getBool('talkHold') ?? true;
      _to = widget.to != null && widget.to!.isNotEmpty ? {widget.to!} : (p.getStringList('talkTo') ?? const []).toSet();
    });
    await _refresh();
  }

  Future<void> _refresh() async {
    try {
      final r = Map<String, dynamic>.from(
          (await _device.invokeMethod('run', {'action': 'hub_get', 'path': '/api/talk/recent', 'hub': await hubAddress()}) as Map?) ?? {});
      final d = r['data'];
      if (r['status'] == 401) {
        if (mounted) setState(() => _status = 'Sign in to Home Hub in the Mavae tab first.');
        return;
      }
      if (d is! Map || !mounted) return;
      setState(() {
        _me = '${d['me'] ?? ''}';
        _family = [for (final n in (d['family'] as List? ?? const [])) '$n'];
        _clips = [for (final c in (d['clips'] as List? ?? const [])) Map<String, dynamic>.from(c as Map)];
        _to = _to.where(_family.contains).toSet();
      });
    } catch (_) {
      if (mounted) setState(() => _status = "Couldn't reach Home Hub.");
    }
  }

  Future<void> _pick(String name) async {
    setState(() => _to.contains(name) ? _to.remove(name) : _to.add(name));
    final p = await SharedPreferences.getInstance();
    await p.setStringList('talkTo', _to.toList());
  }

  Future<void> _start() async {
    if (_recording || _starting || _sending) return;
    if (_to.isEmpty) {
      setState(() => _status = 'Pick who to talk to first.');
      return;
    }
    _starting = true;
    _stopWanted = false;
    try {
      final mic = Map<String, dynamic>.from(
          (await _device.invokeMethod('run', {'action': 'media_access', 'camera': false, 'mic': true}) as Map?) ?? {});
      if (mic['mic'] != true) {
        setState(() => _status = 'Allow the microphone for Mavae to use the walkie-talkie.');
        return;
      }
      final r = Map<String, dynamic>.from((await _device.invokeMethod('run', {'action': 'talk_start'}) as Map?) ?? {});
      if (r['ok'] != true) {
        setState(() => _status = '${r['message'] ?? 'The microphone didn\'t start.'}');
        return;
      }
      HapticFeedback.heavyImpact();
      setState(() {
        _recording = true;
        _since = DateTime.now();
        _status = '';
      });
      _tick = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (!mounted) return;
        setState(() {});
        if (_secs >= _max) _stop(true);
      });
      if (_stopWanted) await _stop(true);
    } finally {
      _starting = false;
    }
  }

  int get _secs => _since == null ? 0 : DateTime.now().difference(_since!).inSeconds;

  Future<void> _stop(bool send) async {
    if (_starting && !_recording) {
      _stopWanted = true;
      return;
    }
    if (!_recording) return;
    _tick?.cancel();
    HapticFeedback.mediumImpact();
    setState(() {
      _recording = false;
      _sending = send;
      _status = send ? 'Sending…' : 'Cancelled.';
    });
    final r = Map<String, dynamic>.from(
        (await _device.invokeMethod('run', {'action': 'talk_stop', 'send': send, 'to': _to.toList()}) as Map?) ?? {});
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (!send) return;
      _status = r['ok'] == true ? 'Sent to ${(r['to'] as List?)?.join(', ') ?? _to.join(', ')} ✓' : '${r['message'] ?? 'It didn\'t send.'}';
    });
    if (r['ok'] == true) _refresh();
  }

  String _ago(String iso) {
    final t = DateTime.tryParse(iso);
    if (t == null) return '';
    final d = DateTime.now().toUtc().difference(t.toUtc());
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }

  @override
  Widget build(BuildContext context) {
    const purple = Color(0xFF8B5CF6), lime = Color(0xFFA3E635);
    final label = _recording
        ? (_hold ? 'Talking… let go to send' : 'Talking… tap to send')
        : _sending
            ? 'Sending…'
            : (_hold ? 'Hold to talk' : 'Tap to talk');
    final button = AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: _recording ? 196 : 180,
      height: _recording ? 196 : 180,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(colors: _recording ? const [Color(0xFFEF4444), Color(0xFFF97316)] : const [purple, Color(0xFFEC4899)]),
        boxShadow: [BoxShadow(color: (_recording ? Colors.redAccent : purple).withValues(alpha: .55), blurRadius: _recording ? 40 : 22)],
      ),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(_recording ? Icons.graphic_eq : Icons.mic, size: 64, color: Colors.white),
        if (_recording) Text('0:${_secs.toString().padLeft(2, '0')}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white)),
      ]),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * .88,
        child: Column(children: [
          const SizedBox(height: 10),
          Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4))),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
            child: Row(children: [
              const Icon(Icons.settings_voice, color: purple),
              const SizedBox(width: 8),
              const Expanded(child: Text('Walkie-talkie', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close), tooltip: 'Close'),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(height: 6),
              const Text('Talk to', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final n in _family)
                  FilterChip(
                    label: Text(n),
                    selected: _to.contains(n),
                    onSelected: _recording ? null : (_) => _pick(n),
                    selectedColor: purple.withValues(alpha: .35),
                    checkmarkColor: lime,
                  ),
                if (_family.length > 1)
                  ActionChip(
                    label: Text(_to.length == _family.length ? 'No one' : 'Everyone'),
                    onPressed: _recording ? null : () => setState(() => _to = _to.length == _family.length ? <String>{} : _family.toSet()),
                  ),
              ]),
              const SizedBox(height: 14),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, icon: Icon(Icons.touch_app), label: Text('Hold to talk')),
                  ButtonSegment(value: false, icon: Icon(Icons.radio_button_checked), label: Text('Tap on, tap off')),
                ],
                selected: {_hold},
                showSelectedIcon: false,
                onSelectionChanged: _recording
                    ? null
                    : (s) async {
                        setState(() => _hold = s.first);
                        final p = await SharedPreferences.getInstance();
                        await p.setBool('talkHold', _hold);
                      },
              ),
            ]),
          ),
          Expanded(
            flex: 5,
            child: Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Semantics(
                  button: true,
                  label: label,
                  child: _hold
                      ? Listener(
                          onPointerDown: (_) => _start(),
                          onPointerUp: (_) => _stop(true),
                          onPointerCancel: (_) => _stop(true),
                          child: button,
                        )
                      : GestureDetector(onTap: () => _recording ? _stop(true) : _start(), child: button),
                ),
                const SizedBox(height: 14),
                Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                if (_recording && !_hold)
                  TextButton(onPressed: () => _stop(false), child: const Text('Cancel')),
                if (_status.isNotEmpty)
                  Padding(padding: const EdgeInsets.only(top: 6), child: Text(_status, style: const TextStyle(color: Colors.white70), textAlign: TextAlign.center)),
                if (_to.isNotEmpty && !_recording)
                  Padding(padding: const EdgeInsets.only(top: 4), child: Text('To ${_to.join(', ')}', style: const TextStyle(color: Colors.white54))),
              ]),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            flex: 4,
            child: _clips.isEmpty
                ? const Center(child: Text('Nothing yet today.', style: TextStyle(color: Colors.white54)))
                : ListView(padding: const EdgeInsets.symmetric(vertical: 6), children: [
                    for (final c in _clips)
                      ListTile(
                        dense: true,
                        leading: CircleAvatar(
                            backgroundColor: c['from'] == _me ? Colors.white12 : purple.withValues(alpha: .4),
                            child: Text('${c['from']}'.isEmpty ? '?' : '${c['from']}'.substring(0, 1))),
                        title: Text(c['from'] == _me ? 'You → ${c['to']}' : '${c['from']} → you'),
                        subtitle: Text('${(c['seconds'] as num?)?.round() ?? 0} s · ${_ago('${c['at']}')}'),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(
                              tooltip: 'Play',
                              icon: const Icon(Icons.play_arrow),
                              onPressed: () => _device.invokeMethod('run', {'action': 'talk_play', 'id': c['id']})),
                          if (c['from'] != _me)
                            IconButton(
                                tooltip: 'Reply to ${c['from']}',
                                icon: const Icon(Icons.reply),
                                onPressed: () => setState(() => _to = {'${c['from']}'})),
                        ]),
                      ),
                  ]),
          ),
        ]),
      ),
    );
  }
}
