import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:millitop_tv/services/web_reload.dart';

/// Tells a browser user when a newer web build has been deployed.
///
/// The app bundle is fingerprinted by its ETag/Last-Modified. The first value
/// seen is the build this tab loaded; if a later check differs, a banner offers
/// a one-click reload. Checks run every few minutes and when the tab regains
/// focus. Does nothing outside the browser.
class WebUpdateChecker extends ChangeNotifier {
  WebUpdateChecker._();
  static final WebUpdateChecker instance = WebUpdateChecker._();

  String? _loaded;
  Timer? _timer;
  bool _checking = false;
  bool updateAvailable = false;
  bool dismissed = false;

  void start() {
    if (!kIsWeb || _timer != null) {
      return;
    }
    unawaited(check());
    _timer = Timer.periodic(const Duration(minutes: 5), (_) => check());
  }

  Future<void> check() async {
    if (!kIsWeb || _checking) {
      return;
    }
    _checking = true;
    try {
      // The query string bypasses the service worker's cached copy.
      final uri = Uri.base.resolve(
        'main.dart.js?check=${DateTime.now().millisecondsSinceEpoch}',
      );
      final response = await http
          .head(uri, headers: const {'cache-control': 'no-cache'})
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) {
        return;
      }
      final fingerprint =
          '${response.headers['etag'] ?? ''}|'
          '${response.headers['last-modified'] ?? ''}|'
          '${response.headers['content-length'] ?? ''}';
      if (fingerprint == '||') {
        return;
      }
      if (_loaded == null) {
        _loaded = fingerprint;
      } else if (_loaded != fingerprint && !updateAvailable) {
        updateAvailable = true;
        notifyListeners();
      }
    } catch (_) {
      // Offline or server restarting; try again later.
    } finally {
      _checking = false;
    }
  }

  void dismiss() {
    dismissed = true;
    notifyListeners();
  }

  void reload() => reloadPage();
}

class WebUpdateBanner extends StatelessWidget {
  const WebUpdateBanner({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) {
      return child;
    }
    final checker = WebUpdateChecker.instance;
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        ListenableBuilder(
          listenable: checker,
          builder: (context, _) {
            if (!checker.updateAvailable || checker.dismissed) {
              return const SizedBox.shrink();
            }
            return Align(
              alignment: Alignment.topCenter,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Material(
                    elevation: 8,
                    color: const Color(0xFF1B2A41),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.system_update, color: Colors.white),
                          const SizedBox(width: 12),
                          const Flexible(
                            child: Text(
                              'A new version of MILLITOP TV is available.',
                              style: TextStyle(color: Colors.white),
                            ),
                          ),
                          const SizedBox(width: 12),
                          FilledButton(
                            onPressed: checker.reload,
                            child: const Text('Reload'),
                          ),
                          IconButton(
                            tooltip: 'Later',
                            color: Colors.white,
                            onPressed: checker.dismiss,
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
