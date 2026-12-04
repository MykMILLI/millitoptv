import 'dart:async';

import 'package:flutter/foundation.dart';
import '../../services/app_log.dart';
import 'ai_models.dart';
import 'ai_service.dart';

class AiController extends ChangeNotifier {
  AiController({required this.service, required this.profileId});
  final AiService service;
  final String profileId;
  final List<AiMessage> _messages = [];
  List<AiMessage> get messages => List.unmodifiable(_messages);
  bool _busy = false;
  bool get busy => _busy;
  String? _error;
  String? get error => _error;
  bool _disposed = false;
  int _generation = 0;
  Future<void> send(String input) async {
    final text = input.trim();
    if (_disposed || _busy || text.isEmpty) return;
    if (text.length > 12000) {
      _error = 'Please keep messages under 12,000 characters.';
      notifyListeners();
      return;
    }
    _messages.add(AiMessage(role: AiRole.user, text: text));
    _busy = true;
    _error = null;
    final generation = ++_generation;
    notifyListeners();
    try {
      final result = await service
          .reply(AiRequest(profileId: profileId, messages: _messages))
          .timeout(const Duration(seconds: 65));
      if (_disposed || generation != _generation) return;
      _messages.add(
        AiMessage(
          role: AiRole.assistant,
          text: result.text,
          media: result.media,
          proposal: result.proposal,
        ),
      );
    } on TimeoutException catch (error, stack) {
      if (_disposed || generation != _generation) return;
      _messages.removeLast();
      _error =
          'Mavae timed out waiting for a reply. Check connection quality and try again.';
      AppLog.warn(
        LogCategory.network,
        'Mavae reply timed out',
        error: error,
        stackTrace: stack,
        details: {'profileId': profileId, 'timeoutSeconds': 65},
      );
    } catch (error, stack) {
      if (_disposed || generation != _generation) return;
      _messages.removeLast();
      _error =
          'Unable to get a reply. Check that this device is signed in and online, or wait a moment and try again.';
      AppLog.error(
        LogCategory.network,
        'Mavae reply failed',
        error: error,
        stackTrace: stack,
        details: {'profileId': profileId},
      );
    } finally {
      if (!_disposed && generation == _generation) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  void clear() {
    if (_disposed) return;
    ++_generation;
    _messages.clear();
    _busy = false;
    _error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    super.dispose();
  }
}
