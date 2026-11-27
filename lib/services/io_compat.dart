// Platform-neutral access to the parts of dart:io that differ in the browser.
//
// Native builds (Windows, Android, Android TV) get the real dart:io classes.
// The web build gets browser-safe versions, because dart:io compiles for the
// web but throws as soon as its HTTP client or Platform is used.
export 'package:millitop_tv/services/io_compat_io.dart'
    if (dart.library.js_interop) 'package:millitop_tv/services/io_compat_web.dart';
