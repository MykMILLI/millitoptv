import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:media_kit/media_kit.dart';

/// mpv property access for [PlatformPlayer]s.
///
/// Windows and Android use the libmpv-backed `NativePlayer`, which declares its
/// own `setProperty`; that instance method always wins over this extension, so
/// native behavior is unchanged. The browser build has no libmpv and its
/// `NativePlayer` stub has no `setProperty`, so this extension makes the same
/// call compile there and turns it into a no-op.
extension MpvPropertyAccess on PlatformPlayer {
  Future<void> setProperty(String name, String value) async {
    if (kIsWeb) {
      return;
    }
    await (this as dynamic).setProperty(name, value);
  }

  Future<String> getProperty(String name) async {
    if (kIsWeb) {
      return '';
    }
    return await (this as dynamic).getProperty(name) as String;
  }
}
