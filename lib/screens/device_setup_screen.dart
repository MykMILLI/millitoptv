import 'dart:async';

import 'package:flutter/material.dart';

import '../profiles/profile_gate.dart';
import '../services/device_connection.dart';
import '../theme/millitop_visual_theme.dart';

/// Footer "Connected" button: shows who is signed in on this device and lets
/// them sign out. (Devices are added by signing in; there are no pairing
/// codes any more.)
class DeviceSetupScreen extends StatefulWidget {
  const DeviceSetupScreen({super.key});

  @override
  State<DeviceSetupScreen> createState() => _DeviceSetupScreenState();
}

class _DeviceSetupScreenState extends State<DeviceSetupScreen> {
  bool _busy = false;

  DeviceConnection get _connection => DeviceConnection.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_connection.start());
  }

  Future<void> _signOut() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Sign out of this device?'),
        content: const Text(
          'You can sign in again any time with your email and password.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Sign out')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final scope = SelectedProfileScope.maybeOf(context);
    final navigator = Navigator.of(context);
    setState(() => _busy = true);
    await _connection.signOut();
    if (!mounted) return;
    navigator.pop();
    scope?.switchProfile();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.millitopTheme;
    final email = _connection.memberEmail;
    final household = _connection.householdName;
    return Scaffold(
      appBar: AppBar(title: const Text('This device')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ValueListenableBuilder<String>(
              valueListenable: _connection.status,
              builder: (context, status, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        _connection.isConnected ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
                        color: tokens.accentColor,
                        size: 32,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _connection.isConnected ? 'Connected to MILLITOP' : status,
                          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    email != null
                        ? 'Signed in as $email${household == null ? '' : ' · $household'}'
                        : 'This device was connected before email sign-in. Sign out, then sign in with your email to link it to your account.',
                    style: const TextStyle(fontSize: 17, height: 1.4),
                  ),
                  const SizedBox(height: 24),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _busy ? null : () => unawaited(_connection.checkNow()),
                        icon: const Icon(Icons.refresh),
                        label: const Text('Check connection'),
                      ),
                      FilledButton.icon(
                        key: const ValueKey('device-sign-out'),
                        onPressed: _busy || !_connection.isEnrolled ? null : _signOut,
                        icon: const Icon(Icons.logout),
                        label: Text(_busy ? 'Signing out…' : 'Sign out of this device'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
