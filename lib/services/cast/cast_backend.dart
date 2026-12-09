// Chooses the Cast implementation per build. The browser build gets a no-op;
// native builds get the Google Cast SDK (used on Android phones and tablets).
export 'cast_models.dart';
export 'cast_backend_google.dart'
    if (dart.library.js_interop) 'cast_backend_stub.dart';
