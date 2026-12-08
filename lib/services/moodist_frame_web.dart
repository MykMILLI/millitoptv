import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';

@JS('document')
external JSObject get _document;

@JS('window')
external JSObject get _window;

const _viewType = 'millitop-moodist-frame';
JSObject? _frame;
bool _registered = false;

bool get moodistFrameSupported => true;

/// The Moodist page in an iframe filling its parent.
Widget moodistFrame(String url) {
  if (!_registered) {
    _registered = true;
    ui_web.platformViewRegistry.registerViewFactory(_viewType, (int viewId) {
      final frame = _document.callMethod<JSObject>(
        'createElement'.toJS,
        'iframe'.toJS,
      );
      frame.setProperty('src'.toJS, url.toJS);
      frame.setProperty('allow'.toJS, 'autoplay; fullscreen'.toJS);
      final style = frame.getProperty<JSObject>('style'.toJS);
      style.setProperty('border'.toJS, '0'.toJS);
      style.setProperty('width'.toJS, '100%'.toJS);
      style.setProperty('height'.toJS, '100%'.toJS);
      _frame = frame;
      return frame;
    });
  }
  return const HtmlElementView(viewType: _viewType);
}

/// Calls [onMessage] for each JSON message the page at [origin] sends up.
void Function() listenMoodist(
  String origin,
  void Function(Map<String, dynamic> message) onMessage,
) {
  final handler = ((JSObject event) {
    final from = event.getProperty<JSAny?>('origin'.toJS);
    if (from == null || !from.isA<JSString>() || (from as JSString).toDart != origin) {
      return;
    }
    final data = event.getProperty<JSAny?>('data'.toJS);
    if (data == null || !data.isA<JSString>()) {
      return;
    }
    try {
      final decoded = jsonDecode((data as JSString).toDart);
      if (decoded is Map) {
        onMessage(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
  }).toJS;
  _window.callMethod<JSAny?>('addEventListener'.toJS, 'message'.toJS, handler);
  return () {
    _window.callMethod<JSAny?>(
      'removeEventListener'.toJS,
      'message'.toJS,
      handler,
    );
  };
}

void postToMoodist(String origin, Map<String, dynamic> message) {
  final frame = _frame;
  if (frame == null) {
    return;
  }
  final target = frame.getProperty<JSAny?>('contentWindow'.toJS);
  if (target == null || target.isUndefinedOrNull) {
    return;
  }
  (target as JSObject).callMethod<JSAny?>(
    'postMessage'.toJS,
    jsonEncode(message).toJS,
    origin.toJS,
  );
}

void startBrowserDownload(String url, String fileName) {
  final link = _document.callMethod<JSObject>('createElement'.toJS, 'a'.toJS);
  link.setProperty('href'.toJS, url.toJS);
  link.setProperty('download'.toJS, fileName.toJS);
  link.callMethod<JSAny?>('click'.toJS);
}

String assetUrlOnPage(String path) {
  final base = _document.getProperty<JSAny?>('baseURI'.toJS);
  final root = base != null && base.isA<JSString>()
      ? Uri.parse((base as JSString).toDart)
      : Uri.base;
  return root.resolve(path).toString();
}
