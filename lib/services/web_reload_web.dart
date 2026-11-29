import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('window.location')
external JSObject get _location;

@JS('window.history')
external JSObject get _history;

void reloadPage() {
  _location.callMethod<JSAny?>('reload'.toJS);
}

/// Removes a query parameter from the address bar without reloading (used
/// for the one-time ?sso= token from Home Hub).
void removeQueryParameter(String name) {
  final current = Uri.base;
  if (!current.queryParameters.containsKey(name)) return;
  final rest = Map<String, String>.from(current.queryParameters)..remove(name);
  final cleaned = rest.isEmpty
      ? Uri(
          scheme: current.scheme,
          host: current.host,
          port: current.port,
          path: current.path,
          fragment: current.hasFragment ? current.fragment : null,
        )
      : current.replace(queryParameters: rest);
  final url = cleaned.toString();
  _history.callMethod<JSAny?>('replaceState'.toJS, null, ''.toJS, url.toJS);
}
