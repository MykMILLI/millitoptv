import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../profiles/profile_gate.dart';
import '../services/device_connection.dart';
import '../theme/millitop_visual_theme.dart';
import '../widgets/millitop_focusable.dart';

/// Account > Household logins: who can sign in with email and password.
/// The household owner invites and removes people here.
class HouseholdLoginsCard extends StatefulWidget {
  const HouseholdLoginsCard({super.key, this.loadAccount, this.connection});

  /// Overridable for tests.
  final Future<Map<String, dynamic>> Function()? loadAccount;
  final DeviceConnection? connection;

  @override
  State<HouseholdLoginsCard> createState() => _HouseholdLoginsCardState();
}

class _HouseholdLoginsCardState extends State<HouseholdLoginsCard> {
  final _email = TextEditingController();
  final _name = TextEditingController();
  Map<String, dynamic>? _account;
  bool _loading = true;
  bool _unavailable = false;
  bool _busy = false;
  String? _error;
  String? _notice;
  String? _inviteLink;

  DeviceConnection get _connection => widget.connection ?? DeviceConnection.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final account = await (widget.loadAccount ?? _connection.account)();
      if (mounted) setState(() => _account = account);
    } catch (_) {
      // Older servers (or no connection): just hide the card.
      if (mounted) setState(() => _unavailable = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _act(Future<String?> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      final message = await work();
      await _load();
      if (mounted) setState(() => _notice = message);
    } catch (error) {
      if (mounted) {
        setState(() => _error = error is StateError ? error.message : error.toString());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _inviteOutcome(Map<String, dynamic> result, String email) {
    if (result['emailSent'] == true) {
      _inviteLink = null;
      return 'Invite emailed to $email. They choose a password, then sign in on any device.';
    }
    _inviteLink = result['inviteUrl'] as String?;
    return "$email was added, but the email didn't go out. Share the invite link below with them.";
  }

  Future<void> _invite() async {
    final email = _email.text.trim();
    if (!email.contains('@')) {
      setState(() => _error = 'Enter their email address.');
      return;
    }
    await _act(() async {
      final result = await _connection.inviteMember(email, name: _name.text);
      _email.clear();
      _name.clear();
      return _inviteOutcome(result, email);
    });
  }

  Future<bool> _confirm(String title, String body, String action) async {
    final answer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    );
    return answer == true;
  }

  Future<void> _remove(Map<String, dynamic> member) async {
    final email = '${member['email']}';
    final devices = member['devices'] is int && (member['devices'] as int) > 0
        ? ' They will be signed out on ${member['devices']} device(s).'
        : '';
    if (!await _confirm('Remove $email?', 'They will no longer be able to sign in.$devices Household profiles stay as they are.', 'Remove')) {
      return;
    }
    await _act(() async {
      await _connection.removeMember('${member['id']}');
      return '$email was removed.';
    });
  }

  Future<void> _makeOwner(Map<String, dynamic> member) async {
    final email = '${member['email']}';
    if (!await _confirm(
      'Make $email the owner?',
      'They will manage who can sign in, and you will become a regular member. You will not be able to undo this yourself; they would have to hand it back.',
      'Make owner',
    )) {
      return;
    }
    await _act(() async {
      await _connection.makeOwner('${member['id']}');
      return '$email is now the owner.';
    });
  }

  Future<void> _signOut() async {
    if (!await _confirm('Sign out of this device?', 'You can sign in again any time with your email and password.', 'Sign out')) {
      return;
    }
    if (!mounted) return;
    final scope = SelectedProfileScope.maybeOf(context);
    await _connection.signOut();
    scope?.switchProfile();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _unavailable || _account == null) return const SizedBox.shrink();
    final account = _account!;
    final tokens = context.millitopTheme;
    final member = account['member'] is Map ? Map<String, dynamic>.from(account['member'] as Map) : null;
    final household = account['household'] is Map ? Map<String, dynamic>.from(account['household'] as Map) : const {};
    final members = account['members'] is List
        ? [for (final m in account['members'] as List) if (m is Map) Map<String, dynamic>.from(m)]
        : const <Map<String, dynamic>>[];
    final owner = member?['role'] == 'owner';

    return Card(
      key: const ValueKey('household-logins-card'),
      margin: const EdgeInsets.only(top: 24),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Household logins', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(
              member == null
                  ? 'This device was connected to ${household['name'] ?? 'your household'} before email sign-in. '
                        'Sign out (Connected button at the bottom), then sign in with your email to link it to your account.'
                  : 'Signed in as ${member['email']} · ${owner ? 'Owner' : 'Member'} of ${household['name'] ?? 'your household'}',
              style: const TextStyle(fontSize: 16, height: 1.4),
            ),
            if (owner) ...[
              const SizedBox(height: 20),
              const Text('People who can sign in', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              for (final m in members)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 6,
                    children: [
                      Icon(m['role'] == 'owner' ? Icons.verified_user : Icons.person_outline, color: tokens.accentColor),
                      Text(
                        '${m['name'] != null ? '${m['name']} · ' : ''}${m['email']}',
                        style: const TextStyle(fontSize: 16),
                      ),
                      Text(
                        switch (m['status']) {
                          'active' => m['role'] == 'owner' ? 'Owner' : 'Signed up',
                          'invited' => 'Invite sent',
                          _ => 'Invite expired',
                        },
                        style: TextStyle(color: tokens.accentColor),
                      ),
                      if (m['status'] != 'active')
                        _SmallButton(
                          label: 'Send again',
                          onPressed: _busy
                              ? null
                              : () => _act(() async => _inviteOutcome(
                                    await _connection.resendInvite('${m['id']}'),
                                    '${m['email']}',
                                  )),
                        ),
                      if (m['role'] != 'owner' && m['status'] == 'active')
                        _SmallButton(label: 'Make owner', onPressed: _busy ? null : () => _makeOwner(m)),
                      if (m['role'] != 'owner')
                        _SmallButton(label: 'Remove', onPressed: _busy ? null : () => _remove(m)),
                    ],
                  ),
                ),
              if (_inviteLink != null) ...[
                const SizedBox(height: 8),
                SelectableText(_inviteLink!, style: const TextStyle(fontSize: 14)),
                const SizedBox(height: 4),
                _SmallButton(
                  label: 'Copy invite link',
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _inviteLink!));
                    if (mounted) setState(() => _notice = 'Invite link copied. It works once, for 7 days.');
                  },
                ),
              ],
              const SizedBox(height: 16),
              const Text('Invite someone', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 300,
                    child: TextField(
                      key: const ValueKey('household-invite-email'),
                      controller: _email,
                      enabled: !_busy,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      decoration: const InputDecoration(labelText: 'Their email', border: OutlineInputBorder()),
                      onSubmitted: (_) => _invite(),
                    ),
                  ),
                  SizedBox(
                    width: 220,
                    child: TextField(
                      controller: _name,
                      enabled: !_busy,
                      decoration: const InputDecoration(labelText: 'Name (optional)', border: OutlineInputBorder()),
                      onSubmitted: (_) => _invite(),
                    ),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('household-invite-send'),
                    onPressed: _busy ? null : _invite,
                    icon: const Icon(Icons.send),
                    label: Text(_busy ? 'Sending…' : 'Send invite'),
                  ),
                ],
              ),
              if (account['emailConfigured'] == false)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text("Email isn't set up on the server yet, so you'll get an invite link to share instead."),
                ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            if (_notice != null) ...[
              const SizedBox(height: 12),
              Text(_notice!),
            ],
            if (member != null) ...[
              const SizedBox(height: 20),
              _SmallButton(
                key: const ValueKey('household-sign-out'),
                label: 'Sign out of this device',
                onPressed: _busy ? null : _signOut,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SmallButton extends StatelessWidget {
  const _SmallButton({super.key, required this.label, required this.onPressed});
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return MillitopFocusable(
      onPressed: onPressed ?? () {},
      borderRadius: 10,
      semanticLabel: label,
      child: Opacity(
        opacity: onPressed == null ? 0.5 : 1,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            border: Border.all(color: Colors.white.withAlpha(60)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}
