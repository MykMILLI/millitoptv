import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// The deploy stamps `main.dart.js?v=<hash>` into every web release. Reading it
/// back tells which deploy this browser is really running (the pubspec version
/// is the same on every deploy).
String? webBuildId() {
  try {
    final document = globalContext.getProperty<JSObject>('document'.toJS);
    final scripts = document.callMethod<JSObject>(
      'querySelectorAll'.toJS,
      'script'.toJS,
    );
    final count = scripts.getProperty<JSNumber>('length'.toJS).toDartInt;
    final pattern = RegExp(r'main\.dart\.js\?v=([0-9a-fA-F]+)');
    for (var i = 0; i < count; i++) {
      final script = scripts.callMethod<JSObject>('item'.toJS, i.toJS);
      final src = script.getProperty<JSString?>('src'.toJS)?.toDart ?? '';
      final match = pattern.firstMatch(src);
      if (match != null) {
        return match.group(1);
      }
    }
  } catch (_) {}
  return null;
}
