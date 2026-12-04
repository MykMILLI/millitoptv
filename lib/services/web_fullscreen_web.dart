import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('document')
external JSObject get _document;

bool isBrowserFullscreen() {
  final element = _document.getProperty<JSAny?>('fullscreenElement'.toJS);
  return element != null && !element.isUndefinedOrNull;
}

/// Enters or leaves browser fullscreen. Must run from a user gesture (a tap
/// or click on the Fullscreen button), which is how the player calls it.
Future<void> setBrowserFullscreen(bool value) async {
  try {
    if (value) {
      final root = _document.getProperty<JSObject>('documentElement'.toJS);
      final result = root.callMethod<JSAny?>('requestFullscreen'.toJS);
      if (result != null && result.isA<JSPromise>()) {
        await (result as JSPromise).toDart;
      }
    } else if (isBrowserFullscreen()) {
      final result = _document.callMethod<JSAny?>('exitFullscreen'.toJS);
      if (result != null && result.isA<JSPromise>()) {
        await (result as JSPromise).toDart;
      }
    }
  } catch (_) {
    // The browser refused (no user gesture, or fullscreen is disabled).
  }
}

/// Reports fullscreen changes that the browser makes itself (the Esc key).
/// Returns a function that stops listening.
void Function() listenBrowserFullscreen(void Function(bool value) onChange) {
  final handler = ((JSAny? _) => onChange(isBrowserFullscreen())).toJS;
  _document.callMethod<JSAny?>(
    'addEventListener'.toJS,
    'fullscreenchange'.toJS,
    handler,
  );
  return () {
    _document.callMethod<JSAny?>(
      'removeEventListener'.toJS,
      'fullscreenchange'.toJS,
      handler,
    );
  };
}
