// Reloads the browser page (web only). No-op on native platforms.
export 'package:millitop_tv/services/web_reload_io.dart'
    if (dart.library.js_interop) 'package:millitop_tv/services/web_reload_web.dart';
