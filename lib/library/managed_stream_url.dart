import 'package:millitop_tv/services/io_compat.dart' show Platform;

/// Turns a dashboard (SMB) library path into something the player can open.
///
/// On Windows `smb://host/share/file` becomes a `file:` URL for the UNC path
/// `\\host\share\file`. Never throws: a file name with a stray `%` (for example
/// `100% Wolf.mkv`) is kept literally instead of failing the whole catalog.
String managedPathToStreamUrl(String value, {bool? windows}) {
  final path = value.trim();
  if (path.isEmpty) {
    return path;
  }
  final isWindows = windows ?? Platform.isWindows;
  if (path.startsWith(r'\\')) {
    return Uri.file(path, windows: true).toString();
  }
  final smb = RegExp(
    r'^smb://([^/]+)/(.*)$',
    caseSensitive: false,
  ).firstMatch(path);
  if (smb != null && isWindows) {
    final host = smb.group(1)!.trim();
    final sharePath = smb
        .group(2)!
        .split('/')
        .where((segment) => segment.trim().isNotEmpty)
        .map((segment) => decodeLeniently(segment).trim())
        .join(r'\');
    if (host.isNotEmpty && sharePath.isNotEmpty) {
      return Uri.file(
        r'\\' + host + r'\' + sharePath,
        windows: true,
      ).toString();
    }
  }
  final uri = Uri.tryParse(path);
  if (uri != null && uri.hasScheme) {
    return uri.toString();
  }
  if (smb != null) {
    // Not Windows and not a valid URI (stray `%`): escape it for the player.
    return Uri.encodeFull(path);
  }
  return Uri.file(path, windows: true).toString();
}

/// Percent-decodes [segment]; one with a stray `%` is kept as it is.
String decodeLeniently(String segment) {
  try {
    return Uri.decodeComponent(segment);
  } on ArgumentError {
    return segment;
  }
}
