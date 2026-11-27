import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Family Home Hub "home screen" address. Override at build time with
/// `--dart-define=HOMEHUB_HOME_SCREEN_URL=https://...`.
const String homeHubHomeScreenUrl = String.fromEnvironment(
  'HOMEHUB_HOME_SCREEN_URL',
  defaultValue: 'https://hub.millitop.net/home-screen',
);

/// "Home Screen" button shown only in the browser version of MILLITOP TV
/// (tvadmin.millitop.net/app). Opens the family Home Hub in the same tab.
class HomeHubButton extends StatelessWidget {
  const HomeHubButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: OutlinedButton.icon(
          key: const ValueKey('homehub-home-screen'),
          onPressed: () => launchUrl(
            Uri.parse(homeHubHomeScreenUrl),
            webOnlyWindowName: '_self',
          ),
          icon: const Icon(Icons.home_outlined),
          label: const Text('Home Screen'),
        ),
      ),
    );
  }
}
