// Browser fullscreen (web only). No-ops on native platforms.
export 'package:millitop_tv/services/web_fullscreen_io.dart'
    if (dart.library.js_interop) 'package:millitop_tv/services/web_fullscreen_web.dart';
