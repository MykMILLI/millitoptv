import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

/// Image for a stored profile avatar: a file on TV/PC/phone apps, or a
/// `data:` URI in the web app (browsers have no file storage).
ImageProvider? householdAvatarImage(String? path) {
  final value = path?.trim() ?? '';
  if (value.isEmpty) return null;
  if (value.startsWith('data:')) {
    final comma = value.indexOf(',');
    if (comma < 0) return null;
    try {
      return MemoryImage(base64Decode(value.substring(comma + 1)));
    } catch (_) {
      return null;
    }
  }
  if (kIsWeb) return null;
  return FileImage(File(value));
}

/// Bytes and extension of a `data:` avatar, or null.
({List<int> bytes, String extension})? avatarDataUriBytes(String? path) {
  final value = path?.trim() ?? '';
  if (!value.startsWith('data:')) return null;
  final comma = value.indexOf(',');
  if (comma < 0) return null;
  final mime = value.substring(5, value.indexOf(';') > 0 ? value.indexOf(';') : comma);
  final extension = switch (mime) {
    'image/jpeg' => 'jpg',
    'image/webp' => 'webp',
    'image/gif' => 'gif',
    _ => 'png',
  };
  try {
    return (bytes: base64Decode(value.substring(comma + 1)), extension: extension);
  } catch (_) {
    return null;
  }
}
