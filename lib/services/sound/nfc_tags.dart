import 'package:flutter/services.dart';

import 'sound_hub_client.dart';
import 'sound_models.dart';

/// Android-only bridge for writing a `millitop://nfc/<id>` link onto a tag.
/// Scanning needs no code: the link opens MILLITOP TV by itself.
class NfcTagWriter {
  static const _channel = MethodChannel('millitop/nfc');

  /// "on", "off" (switched off in system settings) or "none".
  static Future<String> availability() async {
    try {
      return await _channel.invokeMethod<String>('availability') ?? 'none';
    } on MissingPluginException {
      return 'none';
    } on PlatformException {
      return 'none';
    }
  }

  /// Waits for a tag, then returns "ok" or a short reason.
  static Future<String> write(String uri) async {
    try {
      return await _channel.invokeMethod<String>('write', {'uri': uri}) ??
          'unavailable';
    } on MissingPluginException {
      return 'unavailable';
    } on PlatformException catch (e) {
      return 'error: ${e.message}';
    }
  }

  /// Opens Android's "Cast screen" picker (Chromecast and Miracast).
  static Future<bool> openCastSettings() async {
    try {
      return await _channel.invokeMethod<bool>('castSettings') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } catch (_) {}
  }

  static String explain(String outcome) {
    if (outcome == 'ok') return 'Tag written.';
    if (outcome == 'cancelled') return 'Cancelled.';
    if (outcome == 'readonly') return 'That tag is locked and cannot be written.';
    if (outcome == 'toosmall') return 'That tag is too small for the link.';
    if (outcome == 'unsupported') return 'That tag type cannot hold a link.';
    if (outcome == 'unavailable') {
      return 'NFC is not available. Turn NFC on in your phone settings.';
    }
    return outcome.startsWith('error:')
        ? 'Could not write the tag (${outcome.substring(6).trim()}). Hold it steady and try again.'
        : 'Could not write the tag.';
  }
}

/// Result a screen can show after a tag was scanned.
class NfcRun {
  final String message;
  final List<NfcAction> openActions;
  const NfcRun(this.message, this.openActions);
}

class NfcAutomation {
  /// Runs a scanned tag. Room actions happen on the server; the caller opens
  /// any returned `open` actions.
  static Future<NfcRun> run(String tagId) async {
    final hub = SoundHubClient.instance..start();
    try {
      final result = await hub.fireTag(tagId);
      final note = result.notes.isEmpty ? '' : ' ${result.notes.first}';
      return NfcRun('${result.name}.$note', result.clientActions);
    } catch (_) {
      return const NfcRun(
        'This tag is not set up on your household yet.',
        [],
      );
    }
  }
}
