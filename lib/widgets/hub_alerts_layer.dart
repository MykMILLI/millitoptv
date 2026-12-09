// Sits above every screen of the app (MaterialApp.builder in main.dart): Home Hub notifications pop up
// in the corner, and family calls ring full screen (answer on phones, tablets and computers; on a TV it
// says where to answer). See services/hub_calls.dart.
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../services/hub_calls.dart';

class HubAlertsLayer extends StatelessWidget {
  final Widget child;
  const HubAlertsLayer({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        ListenableBuilder(
          listenable: HubCalls.instance,
          builder: (context, _) {
            final calls = HubCalls.instance;
            return Stack(
              children: [
                if (calls.notes.isNotEmpty)
                  Positioned(
                    top: 16 + MediaQuery.paddingOf(context).top,
                    right: 16,
                    width: 380,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [for (final n in calls.notes) _NoteCard(note: n)],
                    ),
                  ),
                if (calls.phase != HubCallPhase.idle) const Positioned.fill(child: _CallScreen()),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _NoteCard extends StatelessWidget {
  final HubNote note;
  const _NoteCard({required this.note});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: scheme.surfaceContainerHigh,
        elevation: 8,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(padding: EdgeInsets.only(top: 2, right: 10), child: Icon(Icons.notifications_active_outlined, size: 22)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Home Hub', style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant, fontWeight: FontWeight.w700)),
                    Text(note.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                    if (note.message.isNotEmpty)
                      Text(note.message, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              // Not focusable on purpose: a pop-up mustn't steal the remote from what you're watching.
              ExcludeFocus(
                child: IconButton(
                  onPressed: () => HubCalls.instance.dismissNote(note.id),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CallScreen extends StatelessWidget {
  const _CallScreen();

  @override
  Widget build(BuildContext context) {
    final calls = HubCalls.instance;
    final inv = calls.invite;
    final ringing = calls.phase == HubCallPhase.ringing && inv != null;
    final title = ringing
        ? inv!.from
        : calls.peers.isNotEmpty
        ? calls.peers.keys.join(', ')
        : calls.people.where((p) => p != inv?.from).join(', ');
    String sub = calls.status;
    if (ringing) {
      final others = inv!.people.where((p) => p != inv.from && p != calls.me).toList();
      sub = '${inv.voice ? 'Voice' : 'Video'} call${others.isNotEmpty ? ' with ${others.join(', ')}' : ''}…';
      if (!calls.canAnswer) sub = '$sub\nAnswer it on your phone, tablet or computer.';
    }
    return Material(
      color: const Color(0xF2080514),
      child: SafeArea(
        child: FocusScope(
          autofocus: true,
          child: Column(
            children: [
              const SizedBox(height: 18),
              Text(title.isEmpty ? 'Call' : title, textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(sub, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFDDD6FE), fontSize: 16, fontWeight: FontWeight.w600)),
              Expanded(child: ringing ? _Ring(from: inv!.from) : const _Grid()),
              Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 20), child: _Buttons(ringing: ringing)),
            ],
          ),
        ),
      ),
    );
  }
}

class _Ring extends StatelessWidget {
  final String from;
  const _Ring({required this.from});

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 150,
      height: 150,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(colors: [Color(0xFF7C3AED), Color(0xFFDB2777)]),
      ),
      child: Text(from.isEmpty ? '?' : from.substring(0, 1).toUpperCase(),
          style: const TextStyle(color: Colors.white, fontSize: 64, fontWeight: FontWeight.w900)),
    ),
  );
}

class _Grid extends StatelessWidget {
  const _Grid();

  @override
  Widget build(BuildContext context) {
    final calls = HubCalls.instance;
    final list = calls.peers.values.where((p) => p.ready).toList();
    final cols = list.length <= 1 ? 1 : list.length <= 4 ? 2 : 3;
    final local = calls.localRenderer;
    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: list.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : GridView.count(
                  crossAxisCount: cols,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: cols == 1 ? 16 / 9 : 4 / 3,
                  children: [for (final p in list) _Tile(peer: p)],
                ),
        ),
        if (local != null && !calls.cameraOff)
          Positioned(
            right: 16,
            bottom: 16,
            width: 200,
            height: 150,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: RTCVideoView(local, mirror: true, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
            ),
          ),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  final HubCallPeer peer;
  const _Tile({required this.peer});

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: Container(
      color: const Color(0xFF120C26),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Audio plays through the renderer as well, so it's always there; the picture only when they send one.
          RTCVideoView(peer.renderer, objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover),
          if (!peer.hasVideo)
            Center(
              child: CircleAvatar(
                radius: 48,
                backgroundColor: const Color(0xFF7C3AED),
                child: Text(peer.name.substring(0, 1).toUpperCase(),
                    style: const TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w900)),
              ),
            ),
          Positioned(
            left: 10,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
              child: Text(peer.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Buttons extends StatelessWidget {
  final bool ringing;
  const _Buttons({required this.ringing});

  @override
  Widget build(BuildContext context) {
    final calls = HubCalls.instance;
    Widget btn(String label, IconData icon, VoidCallback onPressed, {Color? color, bool autofocus = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: FilledButton.icon(
        autofocus: autofocus,
        style: FilledButton.styleFrom(
          backgroundColor: color ?? const Color(0xFF2A2145),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        onPressed: onPressed,
        icon: Icon(icon),
        label: Text(label),
      ),
    );
    final List<Widget> children;
    if (calls.phase == HubCallPhase.ended) {
      children = const [];
    } else if (ringing && !calls.canAnswer) {
      children = [
        btn('Dismiss', Icons.notifications_off_outlined, calls.dismissRinging, autofocus: true),
        btn('Decline', Icons.call_end, () => calls.decline(), color: const Color(0xFFDC2626)),
      ];
    } else if (ringing) {
      final voice = calls.invite?.voice ?? false;
      children = [
        btn('Decline', Icons.call_end, () => calls.decline(), color: const Color(0xFFDC2626)),
        if (!voice) btn('Audio only', Icons.call, () => calls.answer(audioOnly: true)),
        btn('Answer', voice ? Icons.call : Icons.videocam, () => calls.answer(), color: const Color(0xFF16A34A), autofocus: true),
      ];
    } else {
      children = [
        btn(calls.muted ? 'Unmute' : 'Mute', calls.muted ? Icons.mic : Icons.mic_off, calls.toggleMute, autofocus: true),
        if (calls.hasVideo) btn(calls.cameraOff ? 'Camera on' : 'Camera off', calls.cameraOff ? Icons.videocam : Icons.videocam_off, calls.toggleCamera),
        btn('Hang up', Icons.call_end, () => calls.hangUp(), color: const Color(0xFFDC2626)),
      ];
    }
    return Wrap(alignment: WrapAlignment.center, children: children);
  }
}
