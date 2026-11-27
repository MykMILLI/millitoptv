import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/firefox_browser.dart';
import '../services/android_tv_platform.dart';
import '../services/sleep_mode.dart';
import 'sleep_mode_panel.dart';

/// Shows a web app (Emby, Discovery+, Tennis Channel, ...) in the profile's
/// app-owned Firefox, docked inside the MILLITOP window below this top bar.
class WebAppScreen extends StatefulWidget {
  final String title, url;
  final int profileId;
  final String? appId;
  final AndroidTvPlatform? androidTv;
  const WebAppScreen({
    super.key,
    required this.title,
    required this.url,
    required this.profileId,
    this.appId,
    this.androidTv,
  });

  /// Height of the top bar Firefox is docked under (logical pixels).
  static const double barHeight = 56;

  @override
  State<WebAppScreen> createState() => _WebAppScreenState();
}

class _WebAppScreenState extends State<WebAppScreen> {
  bool _closing = false;
  bool _tvBusy = false;
  String? _tvError;
  AndroidTvPlatform get _tv => widget.androidTv ?? AndroidTvPlatform.instance;
  bool get _nativeEmby =>
      useNativeEmbyOnTv(isAndroidTv: _tv.isTv, appId: widget.appId);

  Future<void> _launchTv() async {
    if (_tvBusy) {
      return;
    }
    setState(() {
      _tvBusy = true;
      _tvError = null;
    });
    try {
      final opened = _nativeEmby
          ? await _tv.launchEmby()
          : await _tv.openWeb(widget.url);
      if (!mounted) {
        return;
      }
      if (opened) {
        Navigator.of(context).pop();
      } else {
        setState(
          () => _tvError = _nativeEmby
              ? 'No compatible native Emby TV app was found. Install Emby from Google Play, then retry. Emby manages its own sign-in.'
              : 'No installed Android app could open this website. A compatible TV browser is required.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _tvError =
              'Android could not open this app. Check that it is installed and enabled, then retry.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _tvBusy = false);
      }
    }
  }

  Future<void> _openEmbyStore() async {
    try {
      final opened = await _tv.openEmbyStore();
      if (!opened && mounted) {
        setState(
          () => _tvError =
              'Google Play could not be opened. Install the official Emby TV app, then return and retry.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _tvError = 'Google Play is unavailable on this device.');
      }
    }
  }

  Widget _tvHandoff() => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_tvBusy) const CircularProgressIndicator(),
              const SizedBox(height: 20),
              Text(
                _tvError ?? 'Opening ${widget.title}...',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  if (_nativeEmby && _tvError != null)
                    FilledButton(
                      autofocus: true,
                      onPressed: _tvBusy ? null : _openEmbyStore,
                      child: const Text('Open Emby in Google Play'),
                    ),
                  OutlinedButton(
                    onPressed: _tvBusy ? null : _launchTv,
                    child: const Text('Retry'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Back to MILLITOPTV'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_launch());
    });
  }

  /// Browsers cannot dock a managed Firefox, so a web app opens in its own tab.
  /// The button gives the click a popup blocker will allow.
  Widget _webHandoff() => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${widget.title} opens in a new browser tab.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              autofocus: true,
              icon: const Icon(Icons.open_in_new),
              label: Text('Open ${widget.title}'),
              onPressed: () => unawaited(
                launchUrl(
                  Uri.parse(widget.url),
                  mode: LaunchMode.externalApplication,
                  webOnlyWindowName: '_blank',
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Back to MILLITOP TV'),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> _launch() async {
    if (kIsWeb) {
      return;
    }
    if (_tv.isTv) {
      await _launchTv();
      return;
    }
    await FirefoxBrowser.open(
      context,
      profileId: widget.profileId,
      url: widget.url,
      appFullscreen: true,
      dock: true,
      dockTopInset: WebAppScreen.barHeight,
    );
    if (mounted) Navigator.pop(context);
  }

  Future<void> _back() async {
    if (_closing) return;
    setState(() => _closing = true);
    await FirefoxBrowser.requestClose();
  }

  /// MILLITOP sheets would open behind the docked browser, so hide it while
  /// one is showing.
  Future<void> _withBrowserHidden(Future<void> Function() action) async {
    await FirefoxBrowser.setDockHidden(true);
    try {
      await action();
    } finally {
      await FirefoxBrowser.setDockHidden(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      return _webHandoff();
    }
    if (_tv.isTv) {
      return _tvHandoff();
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0B0D14),
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(WebAppScreen.barHeight),
          child: Material(
            color: const Color(0xFF121520),
            child: SizedBox(
              height: WebAppScreen.barHeight,
              child: Row(
                children: [
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Back to MILLITOP TV',
                    color: Colors.white,
                    onPressed: _closing ? null : _back,
                    icon: const Icon(Icons.arrow_back),
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Sleep timer',
                    color: Colors.white,
                    onPressed: () => unawaited(
                      _withBrowserHidden(
                        () => showSleepModeSheet(
                          context,
                          profileId: widget.profileId,
                        ),
                      ),
                    ),
                    icon: ListenableBuilder(
                      listenable: SleepMode.instance,
                      builder: (context, _) => Icon(
                        SleepMode.instance.deadline == null
                            ? Icons.nightlight_round_outlined
                            : Icons.timer_outlined,
                      ),
                    ),
                  ),
                  ValueListenableBuilder(
                    valueListenable: FirefoxBrowser.docked,
                    builder: (context, docked, _) => IconButton(
                      tooltip: 'Open in its own Firefox window',
                      color: Colors.white,
                      onPressed: docked ? FirefoxBrowser.popOut : null,
                      icon: const Icon(Icons.open_in_new),
                    ),
                  ),
                  // Leaves room for the watch party pill on the right.
                  const Spacer(),
                ],
              ),
            ),
          ),
        ),
        body: Center(
          child: ValueListenableBuilder(
            valueListenable: FirefoxBrowser.docked,
            builder: (context, docked, _) => Text(
              _closing
                  ? 'Closing ${widget.title}…'
                  : docked
                  ? '${widget.title} is open in Firefox.'
                  : 'Opening ${widget.title} in your profile’s Firefox…',
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        ),
      ),
    );
  }
}
