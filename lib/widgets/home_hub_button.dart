import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/device_connection.dart';

/// Family Home Hub "home screen" address. Override at build time with
/// `--dart-define=HOMEHUB_HOME_SCREEN_URL=https://...`.
const String homeHubHomeScreenUrl = String.fromEnvironment(
  'HOMEHUB_HOME_SCREEN_URL',
  defaultValue: 'https://hub.millitop.net/home-screen',
);

/// Opens MILLITOP Home Hub. When this device is signed in with an email,
/// the person arrives already signed in (one-time Supabase link); otherwise
/// Home Hub shows its own sign-in. Browser: same tab. Apps: the browser.
Future<void> openHomeHub({String? page}) async {
  final configured = Uri.parse(homeHubHomeScreenUrl);
  final target = page ?? (configured.path.isEmpty ? '/' : configured.path);
  final url = await DeviceConnection.instance.homeHubLink(
    page: target,
    fallback: page == null ? configured : configured.replace(path: target),
  );
  await launchUrl(
    url,
    mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
    webOnlyWindowName: '_self',
  );
}

/// "Go to Home Hub" button at the top of the browser version's wide layout
/// (phones and tablets have it in More; the sidebar has it too).
class HomeHubButton extends StatelessWidget {
  const HomeHubButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return const SizedBox.shrink();
    return ValueListenableBuilder<bool>(
      valueListenable: DeviceConnection.instance.homeHub,
      builder: (context, enabled, _) => enabled ? _button(context) : const SizedBox.shrink(),
    );
  }

  Widget _button(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: OutlinedButton.icon(
          key: const ValueKey('homehub-home-screen'),
          onPressed: () => openHomeHub(),
          icon: const Icon(Icons.home_work_outlined),
          label: const Text('Go to Home Hub'),
        ),
      ),
    );
  }
}
