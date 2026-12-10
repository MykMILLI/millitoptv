// Chooses the Cast implementation per build. The browser build uses Chrome's
// built-in Cast sender; native builds use the Google Cast SDK (Android phones,
// tablets and TVs). cast_backend_stub.dart is for builds with neither.
export 'cast_models.dart';
export 'cast_backend_google.dart'
    if (dart.library.js_interop) 'cast_backend_web.dart';
