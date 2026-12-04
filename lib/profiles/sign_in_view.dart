import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show TextInput;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:package_info_plus/package_info_plus.dart';

import '../services/device_connection.dart';
import '../services/web_reload.dart';
import '../theme/millitop_visual_theme.dart';

/// First screen on a new device: sign in with email and password, then the
/// normal profile picker. Signing in adds this device to the household and
/// links it to the person who signed in.
class SignInView extends StatefulWidget {
  const SignInView({
    super.key,
    required this.address,
    required this.onSignedIn,
  });

  /// Dashboard server address (shared with the pairing form).
  final TextEditingController address;
  final Future<void> Function() onSignedIn;

  @override
  State<SignInView> createState() => _SignInViewState();
}

enum _Mode { signIn, forgot, choose }

class _SignInViewState extends State<SignInView> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  _Mode _mode = _Mode.signIn;
  bool _busy = false;
  bool _showPassword = false;
  String? _error;
  String? _notice;
  List<SignInHousehold> _households = const [];
  late final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();

  DeviceConnection get _connection => DeviceConnection.instance;

  @override
  void initState() {
    super.initState();
    // Arriving from Home Hub's "Open MILLITOP TV": sign in with the one-time
    // token and remove it from the address bar.
    if (kIsWeb) {
      final token = Uri.base.queryParameters['sso'];
      if (token != null && token.isNotEmpty) {
        removeQueryParameter('sso');
        _ssoToken = token;
        WidgetsBinding.instance.addPostFrameCallback((_) => _signInWithSso());
      }
    }
  }

  String? _ssoToken;

  Future<void> _signInWithSso({String? householdId}) => _run(() async {
    final token = _ssoToken;
    if (token == null) return;
    setState(() => _notice = 'Signing you in from Home Hub…');
    final choices = await _connection.signInWithSso(token, householdId: householdId);
    if (choices != null && choices.isNotEmpty) {
      setState(() {
        _households = choices;
        _mode = _Mode.choose;
        _notice = null;
      });
      return;
    }
    _ssoToken = null;
    _notice = null;
    if (_connection.isEnrolled && !_connection.isSuspended) {
      await widget.onSignedIn();
    }
  });

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  String _message(Object error) {
    if (error is FormatException) return error.message;
    if (error is StateError) return error.message;
    return error.toString();
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await work();
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signIn({String? householdId}) => _run(() async {
    final choices = await _connection.signIn(
      widget.address.text,
      _email.text,
      _password.text,
      householdId: householdId,
    );
    // The credentials worked: let the password manager offer to save them.
    TextInput.finishAutofillContext();
    if (choices != null && choices.isNotEmpty) {
      setState(() {
        _households = choices;
        _mode = _Mode.choose;
      });
      return;
    }
    _password.clear();
    await widget.onSignedIn();
  });

  Future<void> _sendReset() => _run(() async {
    final message = await _connection.requestPasswordReset(
      widget.address.text,
      _email.text,
    );
    setState(() {
      _notice = message;
      _mode = _Mode.signIn;
    });
  });

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 700;
    final tokens = context.millitopTheme;
    final theme = Theme.of(context);

    final heading = switch (_mode) {
      _Mode.forgot => 'Reset your password',
      _Mode.choose => 'Which household?',
      _ => 'Welcome to MILLITOP TV',
    };
    final intro = switch (_mode) {
      _Mode.forgot => "Enter the email you sign in with. We'll email you a link to choose a new password.",
      _Mode.choose => 'Your email is part of more than one household. Pick the one to use on this device.',
      _ => 'Sign in with your email and password. Then pick your profile and start watching.',
    };

    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(compact ? 16 : 36),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: compact ? 520 : 600),
          child: FocusTraversalGroup(
            // One autofill form so password managers (browsers, Android
            // autofill) recognise the email and password as a pair.
            child: AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'MILLITOP TV',
                  style: TextStyle(
                    fontSize: 16,
                    letterSpacing: 4,
                    fontWeight: FontWeight.w700,
                    color: tokens.accentColor,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  heading,
                  style: TextStyle(
                    fontSize: compact ? 30 : 40,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  intro,
                  style: TextStyle(fontSize: compact ? 16 : 19, height: 1.5),
                ),
                const SizedBox(height: 28),
                if (_mode == _Mode.choose)
                  for (final household in _households) ...[
                    FilledButton.tonal(
                      key: ValueKey('sign-in-household-${household.id}'),
                      onPressed: _busy
                          ? null
                          : () => _ssoToken != null
                                ? _signInWithSso(householdId: household.id)
                                : _signIn(householdId: household.id),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 20),
                        alignment: Alignment.centerLeft,
                      ),
                      child: Text(
                        household.role == 'owner' ? '${household.name}  ·  Owner' : household.name,
                        style: const TextStyle(fontSize: 18),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ]
                else ...[
                  TextField(
                    key: const ValueKey('sign-in-email'),
                    controller: _email,
                    enabled: !_busy,
                    autofocus: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: _mode == _Mode.forgot ? TextInputAction.send : TextInputAction.next,
                    autofillHints: const [AutofillHints.email, AutofillHints.username],
                    style: const TextStyle(fontSize: 18),
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      prefixIcon: Icon(Icons.mail_outline),
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _mode == _Mode.forgot
                        ? _sendReset()
                        : _passwordFocus.requestFocus(),
                  ),
                  if (_mode == _Mode.signIn) ...[
                    const SizedBox(height: 16),
                    TextField(
                      key: const ValueKey('sign-in-password'),
                      controller: _password,
                      focusNode: _passwordFocus,
                      enabled: !_busy,
                      obscureText: !_showPassword,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.go,
                      autofillHints: const [AutofillHints.password],
                      style: const TextStyle(fontSize: 18),
                      decoration: InputDecoration(
                        labelText: 'Password',
                        prefixIcon: const Icon(Icons.lock_outline),
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          tooltip: _showPassword ? 'Hide password' : 'Show password',
                          icon: Icon(_showPassword ? Icons.visibility_off : Icons.visibility),
                          onPressed: () => setState(() => _showPassword = !_showPassword),
                        ),
                      ),
                      onSubmitted: (_) => _signIn(),
                    ),
                  ],
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    key: const ValueKey('sign-in-submit'),
                    onPressed: _busy
                        ? null
                        : (_mode == _Mode.forgot ? _sendReset : () => _signIn()),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                    ),
                    icon: Icon(_mode == _Mode.forgot ? Icons.send : Icons.login),
                    label: Text(
                      _busy
                          ? (_mode == _Mode.forgot ? 'Sending…' : 'Signing in…')
                          : (_mode == _Mode.forgot ? 'Send reset link' : 'Sign in'),
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 18),
                  Text(
                    _error!,
                    key: const ValueKey('sign-in-error'),
                    style: TextStyle(color: theme.colorScheme.error, fontSize: 16, height: 1.4),
                  ),
                ],
                if (_notice != null) ...[
                  const SizedBox(height: 18),
                  Text(_notice!, style: const TextStyle(fontSize: 16, height: 1.4)),
                ],
                const SizedBox(height: 20),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (_mode == _Mode.signIn)
                      TextButton(
                        key: const ValueKey('sign-in-forgot'),
                        onPressed: _busy ? null : () => setState(() {
                          _mode = _Mode.forgot;
                          _error = null;
                          _notice = null;
                        }),
                        child: const Text('Forgot password?'),
                      ),
                    if (_mode != _Mode.signIn)
                      TextButton(
                        onPressed: _busy ? null : () => setState(() {
                          _mode = _Mode.signIn;
                          _error = null;
                        }),
                        child: const Text('Back to sign in'),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                const Text(
                  "Don't have a login? Ask the account owner in your household to invite you.",
                  style: TextStyle(fontSize: 15, height: 1.4),
                ),
                FutureBuilder<PackageInfo>(
                  future: _packageInfo,
                  builder: (context, snapshot) => snapshot.hasData
                      ? Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: Text(
                            'Version ${snapshot.data!.version}+${snapshot.data!.buildNumber}',
                            key: const ValueKey('sign-in-version'),
                            style: TextStyle(fontSize: 12, color: theme.hintColor),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                if (_connection.isEnrolled && _connection.isSuspended) ...[
                  const SizedBox(height: 8),
                  Text(
                    'This device was signed out or removed. Sign in again to continue.',
                    style: TextStyle(color: tokens.accentColor, fontSize: 15),
                  ),
                ],
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }
}
