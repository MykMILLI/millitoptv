import 'dart:async';

import 'package:flutter/material.dart';

import '../services/moodist_frame.dart';
import '../services/pc_agent.dart';

/// Web app only: shows whether the Millitop PC Agent is running on this
/// computer and offers it for download. The agent is what lets a web page turn
/// the screen off.
class PcAgentCard extends StatefulWidget {
  const PcAgentCard({super.key});

  @override
  State<PcAgentCard> createState() => _PcAgentCardState();
}

class _PcAgentCardState extends State<PcAgentCard> {
  final agent = PcAgent.instance;
  bool _checking = true;
  String _note = '';

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _note = '';
    });
    await agent.check();
    if (mounted) {
      setState(() => _checking = false);
    }
  }

  Future<void> _run(Future<void> Function() work, String done) async {
    try {
      await work();
      if (mounted) {
        setState(() => _note = done);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _note = error.toString().replaceFirst('Bad state: ', ''),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!agent.supported) {
      return const SizedBox.shrink();
    }
    final connected = agent.connected;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF152645),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                connected ? Icons.check_circle : Icons.desktop_windows_outlined,
                size: 18,
                color: connected ? const Color(0xFF3DDC84) : Colors.white70,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _checking
                      ? 'Looking for the PC agent...'
                      : connected
                      ? 'PC agent connected'
                      : 'PC agent not found',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                onPressed: _checking ? null : _check,
                child: const Text('Check again'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            connected
                ? 'The screen-off timer can turn this PC\'s display off and keep the PC awake for Sleep Sounds.'
                : 'A browser cannot turn a screen off. Install the small PC agent (Windows) and the screen-off timer will do it for you.',
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!connected)
                FilledButton.icon(
                  onPressed: () => startBrowserDownload(
                    assetUrlOnPage(PcAgent.assetPath),
                    'MillitopPcAgent-Windows.zip',
                  ),
                  icon: const Icon(Icons.download),
                  label: const Text('Download for Windows'),
                ),
              if (connected) ...[
                OutlinedButton(
                  onPressed: () => _run(
                    () => agent.screenOff(delay: const Duration(seconds: 5)),
                    'The display will turn off in 5 seconds. Move the mouse to wake it.',
                  ),
                  child: const Text('Test screen off'),
                ),
                OutlinedButton(
                  onPressed: () => _run(
                    () => agent.keepAwake(!agent.keepAwakeOn),
                    agent.keepAwakeOn
                        ? 'This PC will stay awake.'
                        : 'This PC may sleep normally again.',
                  ),
                  child: Text(
                    agent.keepAwakeOn ? 'Allow PC sleep' : 'Keep PC awake',
                  ),
                ),
              ],
            ],
          ),
          if (!connected && !_checking)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Unzip it and double-click millitop-agent.exe once. Windows may ask you to confirm because the program is new.',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
            ),
          if (!connected && !_checking && agent.lastFailure.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                agent.lastFailure,
                style: const TextStyle(
                  color: Color(0xFFFFB4A9),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          if (!connected && !_checking)
            Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                title: const Text(
                  'Installed it but still not found?',
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SelectableText(
                      '1. Open http://127.0.0.1:47831/health in a new tab. If it '
                      'shows "millitop-pc-agent", the agent is running and the '
                      'browser is the one blocking it. If the page will not load, '
                      'start millitop-agent.exe again.\n'
                      '2. Chrome and Edge ask before a website may reach devices '
                      'on your own computer or network. Click the tune/lock icon '
                      'left of the address bar, open Site settings, set "Local '
                      'network access" (or "Local network") to Allow, then reload.\n'
                      '3. This page\'s address is ${agent.pageOrigin}. The agent '
                      'accepts https://tvadmin.millitop.net and other millitop.net '
                      'addresses (newer agents), unless you add '
                      'this address on its own line in origins.txt in the '
                      'agent\'s folder, then restart the agent.'
                      '${agent.lastFailure.isEmpty ? '' : '\n\nLast result: ${agent.lastFailure}'}',
                      style: const TextStyle(color: Colors.white60, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          if (_note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _note,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}
