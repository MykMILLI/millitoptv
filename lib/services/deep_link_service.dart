import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

import 'web_reload.dart';

class DeepLinkAction {
  final String route;
  final Map<String, String> query;
  const DeepLinkAction({required this.route, this.query = const {}});
}

class DeepLinkService {
  DeepLinkService._();
  static final DeepLinkService instance = DeepLinkService._();

  final _controller = StreamController<DeepLinkAction>.broadcast();
  Stream<DeepLinkAction> get actions => _controller.stream;

  // A link that arrives while the app is still starting (signing in, choosing
  // a profile) waits here until the home screen is listening.
  DeepLinkAction? _pending;
  DeepLinkAction? takePending() {
    final pending = _pending;
    _pending = null;
    return pending;
  }

  void _send(DeepLinkAction action) {
    if (_controller.hasListener) {
      _controller.add(action);
      return;
    }
    if (action.route == 'home' && _pending != null) {
      return;
    }
    _pending = action;
  }
  AppLinks? _appLinks;
  StreamSubscription<Uri>? _sub;

  Future<void> start() async {
    if (_appLinks != null) {
      return;
    }
    _appLinks = AppLinks();
    // Web: Home Hub opens /app/?open=livetv&channel=tvg:... (Mavae's "your morning channel").
    if (kIsWeb) {
      final query = Uri.base.queryParameters;
      if ((query['open'] ?? '').toLowerCase() == 'livetv') {
        _send(
          DeepLinkAction(
            route: 'livetv',
            query: Map<String, String>.from(query)..remove('sso'),
          ),
        );
        removeQueryParameter('open');
        removeQueryParameter('channel');
      }
    }
    try {
      final initial = await _appLinks!.getInitialLink();
      if (initial != null) {
        _emit(initial);
      }
    } catch (error) {
      debugPrint('Deep link initial read failed: $error');
    }
    _sub = _appLinks!.uriLinkStream.listen(
      _emit,
      onError: (error) {
        debugPrint('Deep link stream error: $error');
      },
    );
  }

  void _emit(Uri uri) {
    if (uri.scheme == 'millitop' && uri.host.toLowerCase() == 'nfc') {
      final id = uri.pathSegments.isEmpty ? '' : uri.pathSegments.first;
      if (id.isNotEmpty) {
        _send(DeepLinkAction(route: 'nfc', query: {'id': id}));
      }
      return;
    }
    final path = uri.path.toLowerCase();
    if (path.contains('music')) {
      _send(
        DeepLinkAction(
          route: 'music',
          query: uri.queryParameters.map((key, value) => MapEntry(key, value)),
        ),
      );
      return;
    }
    if (path.contains('livetv')) {
      _send(
        DeepLinkAction(
          route: 'livetv',
          query: uri.queryParameters.map((key, value) => MapEntry(key, value)),
        ),
      );
      return;
    }
    _send(const DeepLinkAction(route: 'home'));
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    await _controller.close();
  }
}
