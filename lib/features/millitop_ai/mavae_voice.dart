// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../services/app_log.dart';
import '../../services/home_preferences.dart';
import 'mavae_own_voice.dart';

enum VoiceAvailability {
  unknown,
  ready,
  unavailable,
  permissionDenied,
  permissionPermanentlyDenied,
  noMicrophone,
  error,
}

class MavaeTtsVoice {
  const MavaeTtsVoice({
    required this.id,
    required this.name,
    required this.locale,
    this.attributes = const {},
  });
  final String id;
  final String name;
  final String locale;
  final Map<String, String> attributes;

  String get languageCode {
    final split = locale.split(RegExp(r'[-_]'));
    return split.isEmpty ? locale.toLowerCase() : split.first.toLowerCase();
  }

  String get displayTitle => name.trim().isEmpty ? 'Unknown voice' : name;

  String get _searchText {
    final attributesText = attributes.entries
        .map((entry) => '${entry.key}:${entry.value}')
        .join(' ');
    return '${name.toLowerCase()} ${locale.toLowerCase()} $attributesText';
  }

  bool get likelyFemale {
    final text = _searchText;
    return text.contains('female') ||
        text.contains('woman') ||
        text.contains('feminine') ||
        text.contains('gender:f') ||
        text.contains('gender=f');
  }

  bool get likelyWarm {
    final text = _searchText;
    return text.contains('warm') ||
        text.contains('natural') ||
        text.contains('friendly') ||
        text.contains('neural') ||
        text.contains('expressive');
  }
}

class MavaeSpeechPrefs {
  const MavaeSpeechPrefs({
    required this.speakResponses,
    required this.speakSensitiveResponses,
    required this.preferredVoiceId,
    required this.preferredVoiceName,
    required this.preferredVoiceLocale,
    required this.rate,
    required this.volume,
    required this.pitch,
  });
  final bool speakResponses;
  final bool speakSensitiveResponses;
  final String? preferredVoiceId;
  final String? preferredVoiceName;
  final String? preferredVoiceLocale;
  final double rate;
  final double volume;
  final double pitch;
}

class VoiceMessageSummary {
  const VoiceMessageSummary({required this.text, required this.sensitive});
  final String text;
  final bool sensitive;
}

abstract class MavaeSpeechRecognizer {
  Future<VoiceAvailability> initialize({
    required void Function(String status) onStatus,
    required void Function(String code, String message, bool permanent) onError,
  });

  Future<void> start({
    required void Function(String text, bool isFinal) onTranscript,
  });

  Future<void> stop();
  Future<void> cancel();
  bool get isListening;
}

abstract class MavaeSpeechSynthesizer {
  Future<bool> initialize({
    required VoidCallback onStart,
    required VoidCallback onComplete,
    required void Function(String message) onError,
  });
  Future<List<MavaeTtsVoice>> listVoices();
  Future<void> applyVoiceSettings({
    required MavaeTtsVoice? voice,
    required double rate,
    required double volume,
    required double pitch,
    required bool usePitch,
  });
  bool get supportsPitch;
  Future<void> speak(String text);
  Future<void> stop();
}

class SpeechToTextRecognizer implements MavaeSpeechRecognizer {
  SpeechToTextRecognizer({SpeechToText? engine})
    : _engine = engine ?? SpeechToText();
  final SpeechToText _engine;

  @override
  Future<VoiceAvailability> initialize({
    required void Function(String status) onStatus,
    required void Function(String code, String message, bool permanent) onError,
  }) async {
    try {
      final ready = await _engine.initialize(
        onStatus: onStatus,
        onError: (SpeechRecognitionError error) {
          onError(error.errorMsg, error.errorMsg, error.permanent);
        },
      );
      if (ready) {
        return VoiceAvailability.ready;
      }
      if (!await _engine.hasPermission) {
        return VoiceAvailability.permissionDenied;
      }
      return VoiceAvailability.unavailable;
    } catch (_) {
      return VoiceAvailability.error;
    }
  }

  @override
  Future<void> start({
    required void Function(String text, bool isFinal) onTranscript,
  }) {
    return _engine.listen(
      onResult: (SpeechRecognitionResult result) {
        onTranscript(result.recognizedWords, result.finalResult);
      },
      listenMode: ListenMode.confirmation,
      partialResults: true,
      cancelOnError: true,
      listenFor: const Duration(seconds: 30),
      pauseFor: const Duration(seconds: 4),
    );
  }

  @override
  Future<void> stop() => _engine.stop();

  @override
  Future<void> cancel() => _engine.cancel();

  @override
  bool get isListening => _engine.isListening;
}

class FlutterTtsSynthesizer implements MavaeSpeechSynthesizer {
  FlutterTtsSynthesizer({FlutterTts? engine})
    : _engine = engine ?? FlutterTts();
  final FlutterTts _engine;
  bool _initialized = false;
  bool _supportsPitch = true;

  @override
  Future<bool> initialize({
    required VoidCallback onStart,
    required VoidCallback onComplete,
    required void Function(String message) onError,
  }) async {
    if (_initialized) {
      return true;
    }
    try {
      _engine.setStartHandler(onStart);
      _engine.setCompletionHandler(onComplete);
      _engine.setCancelHandler(onComplete);
      _engine.setErrorHandler((message) => onError(message.toString()));
      await _engine.setSpeechRate(0.48);
      await _engine.setVolume(1.0);
      try {
        await _engine.setPitch(1.0);
        _supportsPitch = true;
      } catch (_) {
        _supportsPitch = false;
      }
      _initialized = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<MavaeTtsVoice>> listVoices() async {
    final raw = await _engine.getVoices;
    final voices = <MavaeTtsVoice>[];
    if (raw is! List) {
      return voices;
    }
    for (final entry in raw) {
      if (entry is Map) {
        final map = Map<String, dynamic>.from(entry);
        final name = (map['name'] ?? map['voice'] ?? map['id'] ?? '')
            .toString()
            .trim();
        final locale = (map['locale'] ?? map['language'] ?? map['lang'] ?? '')
            .toString()
            .trim();
        if (name.isEmpty && locale.isEmpty) {
          continue;
        }
        final identifier = (map['identifier'] ?? map['id'] ?? name).toString();
        final attrs = <String, String>{};
        for (final key in [
          'quality',
          'gender',
          'network_required',
          'engine',
          'latency',
        ]) {
          final value = map[key];
          if (value != null && value.toString().trim().isNotEmpty) {
            attrs[key] = value.toString().trim();
          }
        }
        voices.add(
          MavaeTtsVoice(
            id: '${locale.toLowerCase()}|${name.toLowerCase()}|$identifier',
            name: name,
            locale: locale.isEmpty ? 'und' : locale,
            attributes: attrs,
          ),
        );
        continue;
      }
      final text = entry.toString().trim();
      if (text.isEmpty) {
        continue;
      }
      voices.add(
        MavaeTtsVoice(
          id: 'und|${text.toLowerCase()}|$text',
          name: text,
          locale: 'und',
        ),
      );
    }
    voices.sort((a, b) {
      final localeCmp = a.locale.toLowerCase().compareTo(b.locale.toLowerCase());
      if (localeCmp != 0) {
        return localeCmp;
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return voices;
  }

  @override
  Future<void> applyVoiceSettings({
    required MavaeTtsVoice? voice,
    required double rate,
    required double volume,
    required double pitch,
    required bool usePitch,
  }) async {
    if (voice != null) {
      await _engine.setVoice({
        'name': voice.name,
        'locale': voice.locale,
      });
    }
    await _engine.setSpeechRate(rate.clamp(0.2, 1.0));
    await _engine.setVolume(volume.clamp(0.0, 1.0));
    if (usePitch && _supportsPitch) {
      await _engine.setPitch(pitch.clamp(0.5, 2.0));
    }
  }

  @override
  bool get supportsPitch => _supportsPitch;

  @override
  Future<void> speak(String text) async {
    await _engine.stop();
    await _engine.speak(text);
  }

  @override
  Future<void> stop() => _engine.stop();
}

class MavaeVoiceController extends ChangeNotifier {
  MavaeVoiceController({
    required this.profileId,
    HomePreferences? preferences,
    MavaeSpeechRecognizer? recognizer,
    MavaeSpeechSynthesizer? synthesizer,
  }) : _preferences = preferences ?? HomePreferences(),
       _recognizer = recognizer ?? SpeechToTextRecognizer(),
       _synthesizer = synthesizer ?? MavaeOwnVoiceSynthesizer();

  final int profileId;
  final HomePreferences _preferences;
  final MavaeSpeechRecognizer _recognizer;
  final MavaeSpeechSynthesizer _synthesizer;
  static const previewSample =
      "Hi, I'm Mavae! I can find you something to watch, put on some music, or just keep you company. What sounds good?";

  VoiceAvailability availability = VoiceAvailability.unknown;
  bool ttsReady = false;
  bool listening = false;
  bool speaking = false;
  bool voicesLoading = false;
  bool speakResponses = false;
  bool speakSensitiveResponses = false;
  double speechRate = 0.48;
  double speechVolume = 1.0;
  double speechPitch = 1.0;
  String? preferredVoiceId;
  String? preferredVoiceName;
  String? preferredVoiceLocale;
  String? effectiveVoiceId;
  String? voiceFallbackMessage;
  String? voiceError;
  final List<MavaeTtsVoice> _voices = [];
  String? statusMessage;
  String _voiceDraft = '';
  String _draftBase = '';
  bool _disposed = false;
  bool _initialized = false;
  bool _needsOwnVoice = false;
  bool _submitInFlight = false;
  int _listenToken = 0;
  int _lastSpokenMessageIndex = -1;
  Timer? _statusTimer;

  String get draftText => _voiceDraft;
  bool get hasVoiceDraft => _voiceDraft.trim().isNotEmpty;
  int get lastSpokenMessageIndex => _lastSpokenMessageIndex;
  List<MavaeTtsVoice> get voices => List.unmodifiable(_voices);
  bool get supportsPitch => _synthesizer.supportsPitch;

  MavaeTtsVoice? _firstWhereOrNull(
    Iterable<MavaeTtsVoice> source,
    bool Function(MavaeTtsVoice voice) test,
  ) {
    for (final voice in source) {
      if (test(voice)) {
        return voice;
      }
    }
    return null;
  }

  Future<void> initialize() async {
    if (_initialized || _disposed) {
      return;
    }
    final settings = await _loadPrefs();
    speakResponses = settings.speakResponses;
    speakSensitiveResponses = settings.speakSensitiveResponses;
    preferredVoiceId = settings.preferredVoiceId;
    preferredVoiceName = settings.preferredVoiceName;
    preferredVoiceLocale = settings.preferredVoiceLocale;
    speechRate = settings.rate;
    speechVolume = settings.volume;
    speechPitch = settings.pitch;
    await _initSpeech();
    ttsReady = await _synthesizer.initialize(
      onStart: () {
        if (_disposed) {
          return;
        }
        speaking = true;
        notifyListeners();
      },
      onComplete: () {
        if (_disposed) {
          return;
        }
        speaking = false;
        notifyListeners();
      },
      onError: (message) {
        if (_disposed) {
          return;
        }
        speaking = false;
        _setStatus('Speech output error: $message');
      },
    );
    await refreshVoices();
    if (_needsOwnVoice && selectedVoiceById(mavaeOwnVoiceId) != null) {
      // Mavae now has her own voice (the same in MILLITOP TV and Home Hub),
      // and she speaks her replies unless someone turns that off.
      preferredVoiceId = mavaeOwnVoiceId;
      preferredVoiceName = mavaeOwnVoice.name;
      preferredVoiceLocale = mavaeOwnVoice.locale;
      speakResponses = true;
      _resolveEffectiveVoice();
      await _saveSettings();
    }
    _initialized = true;
    notifyListeners();
  }

  Future<MavaeSpeechPrefs> _loadPrefs() async {
    final settings = await _preferences.mavaeVoiceSettings(profileId);
    _needsOwnVoice = (int.tryParse('${settings['voiceVersion'] ?? ''}') ?? 1) < 2;
    double asDouble(dynamic value, double fallback) {
      final parsed = double.tryParse(value?.toString() ?? '');
      return parsed ?? fallback;
    }

    return MavaeSpeechPrefs(
      speakResponses: settings['speakResponses'] == true,
      speakSensitiveResponses: settings['speakSensitiveResponses'] == true,
      preferredVoiceId: settings['preferredVoiceId']?.toString(),
      preferredVoiceName: settings['preferredVoiceName']?.toString(),
      preferredVoiceLocale: settings['preferredVoiceLocale']?.toString(),
      rate: asDouble(settings['speechRate'], 0.48).clamp(0.2, 1.0),
      volume: asDouble(settings['speechVolume'], 1.0).clamp(0.0, 1.0),
      pitch: asDouble(settings['speechPitch'], 1.0).clamp(0.5, 2.0),
    );
  }

  Future<void> _initSpeech() async {
    availability = await _recognizer.initialize(
      onStatus: _onSpeechStatus,
      onError: _onSpeechError,
    );
    if (availability == VoiceAvailability.unavailable) {
      _setStatus(
        'Speech recognition is unavailable on this device. You can still type.',
      );
    } else if (availability == VoiceAvailability.permissionDenied ||
        availability == VoiceAvailability.permissionPermanentlyDenied) {
      _setStatus(
        'Microphone permission is required for voice input. You can still type.',
      );
    }
  }

  Future<void> setSpeakResponses(bool value) async {
    speakResponses = value;
    await _saveSettings();
    notifyListeners();
  }

  Future<void> setSpeakSensitiveResponses(bool value) async {
    speakSensitiveResponses = value;
    await _saveSettings();
    notifyListeners();
  }

  Future<void> refreshVoices() async {
    if (_disposed || !ttsReady) {
      return;
    }
    voicesLoading = true;
    voiceError = null;
    voiceFallbackMessage = null;
    notifyListeners();
    try {
      final listed = await _synthesizer.listVoices();
      _voices
        ..clear()
        ..addAll(listed);
      _resolveEffectiveVoice();
    } catch (error, stack) {
      AppLog.warn(
        LogCategory.app,
        'Could not enumerate TTS voices',
        error: error,
        stackTrace: stack,
      );
      _voices.clear();
      effectiveVoiceId = null;
      voiceError = 'Voices could not be loaded on this device.';
    } finally {
      voicesLoading = false;
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  void _resolveEffectiveVoice() {
    final preferred = selectedVoiceById(preferredVoiceId);
    if (preferred != null) {
      effectiveVoiceId = preferred.id;
      voiceFallbackMessage = null;
      return;
    }
    if ((preferredVoiceName ?? '').isNotEmpty &&
        (preferredVoiceLocale ?? '').isNotEmpty) {
      final locale = preferredVoiceLocale!.toLowerCase();
      final name = preferredVoiceName!.toLowerCase();
      final byIdentity = _firstWhereOrNull(_voices, (voice) {
        return voice.locale.toLowerCase() == locale &&
            voice.name.toLowerCase() == name;
      });
      if (byIdentity != null) {
        effectiveVoiceId = byIdentity.id;
        voiceFallbackMessage = null;
        return;
      }
    }
    final recommended = recommendedWarmVoices();
    final fallback =
        selectedVoiceById(mavaeOwnVoiceId) ??
        (recommended.isNotEmpty ? recommended.first : null) ??
        _firstWhereOrNull(_voices, (voice) => voice.languageCode == 'en') ??
        (_voices.isEmpty ? null : _voices.first);
    effectiveVoiceId = fallback?.id;
    if ((preferredVoiceId ?? '').isNotEmpty && fallback != null) {
      voiceFallbackMessage =
          'Preferred voice is unavailable on this device. Using ${fallback.displayTitle} (${fallback.locale}) for now.';
    } else {
      voiceFallbackMessage = null;
    }
  }

  MavaeTtsVoice? selectedVoiceById(String? id) {
    if (id == null || id.trim().isEmpty) {
      return null;
    }
    for (final voice in _voices) {
      if (voice.id == id) {
        return voice;
      }
    }
    return null;
  }

  List<String> localeFilters() {
    final locales = <String>{};
    for (final voice in _voices) {
      if (voice.locale.trim().isNotEmpty) {
        locales.add(voice.locale);
      }
    }
    final sorted = locales.toList()..sort();
    return ['all', 'recommended', 'en', ...sorted];
  }

  List<MavaeTtsVoice> filterVoices(String filter) {
    if (filter == 'all') {
      return voices;
    }
    if (filter == 'recommended') {
      return recommendedWarmVoices();
    }
    if (filter == 'en') {
      return _voices.where((voice) => voice.languageCode == 'en').toList();
    }
    final lowered = filter.toLowerCase();
    return _voices
        .where((voice) => voice.locale.toLowerCase() == lowered)
        .toList();
  }

  List<MavaeTtsVoice> recommendedWarmVoices() {
    final candidates = _voices.where((voice) => voice.languageCode == 'en');
    final preferred = candidates.where((voice) {
      final text = voice.displayTitle.toLowerCase();
      final likelyFemaleName =
          text.contains('aria') ||
          text.contains('jenny') ||
          text.contains('sara') ||
          text.contains('susan') ||
          text.contains('hazel') ||
          text.contains('zira') ||
          text.contains('eva') ||
          text.contains('libby');
      return voice.likelyFemale || voice.likelyWarm || likelyFemaleName;
    }).toList();
    preferred.sort((a, b) {
      int score(MavaeTtsVoice voice) {
        var value = voice.id == mavaeOwnVoiceId ? 100 : 0;
        if (voice.likelyFemale) {
          value += 4;
        }
        if (voice.likelyWarm) {
          value += 3;
        }
        final lowered = voice.displayTitle.toLowerCase();
        if (lowered.contains('aria') ||
            lowered.contains('jenny') ||
            lowered.contains('sara') ||
            lowered.contains('hazel') ||
            lowered.contains('eva')) {
          value += 2;
        }
        return value;
      }

      final scoreCmp = score(b).compareTo(score(a));
      if (scoreCmp != 0) {
        return scoreCmp;
      }
      return a.displayTitle.toLowerCase().compareTo(b.displayTitle.toLowerCase());
    });
    return preferred;
  }

  Future<void> saveVoicePreferences({
    required String? selectedVoiceId,
    required double rate,
    required double volume,
    required double pitch,
    required bool speakResponsesEnabled,
    required bool speakSensitiveEnabled,
  }) async {
    final chosen = selectedVoiceById(selectedVoiceId);
    preferredVoiceId = selectedVoiceId;
    preferredVoiceName = chosen?.name ?? preferredVoiceName;
    preferredVoiceLocale = chosen?.locale ?? preferredVoiceLocale;
    speechRate = rate.clamp(0.2, 1.0);
    speechVolume = volume.clamp(0.0, 1.0);
    speechPitch = pitch.clamp(0.5, 2.0);
    speakResponses = speakResponsesEnabled;
    speakSensitiveResponses = speakSensitiveEnabled;
    _resolveEffectiveVoice();
    await _saveSettings();
    notifyListeners();
  }

  Future<void> restoreDefaults() async {
    final english =
        selectedVoiceById(mavaeOwnVoiceId) ??
        _firstWhereOrNull(_voices, (voice) => voice.languageCode == 'en');
    preferredVoiceId = english?.id;
    preferredVoiceName = english?.name;
    preferredVoiceLocale = english?.locale;
    speechRate = 0.48;
    speechVolume = 1.0;
    speechPitch = 1.0;
    speakResponses = english?.id == mavaeOwnVoiceId;
    speakSensitiveResponses = false;
    _resolveEffectiveVoice();
    await _saveSettings();
    notifyListeners();
  }

  Future<void> previewVoice({
    required MavaeTtsVoice? voice,
    required double rate,
    required double volume,
    required double pitch,
  }) async {
    await stopSpeaking();
    await speakText(
      const VoiceMessageSummary(text: previewSample, sensitive: false),
      userInitiated: true,
      messageIndex: -1,
      voiceOverride: voice,
      rateOverride: rate,
      volumeOverride: volume,
      pitchOverride: pitch,
    );
  }

  Future<void> _saveSettings() {
    return _preferences.saveMavaeVoiceSettings(profileId, {
      'speakResponses': speakResponses,
      'speakSensitiveResponses': speakSensitiveResponses,
      'preferredVoiceId': preferredVoiceId,
      'preferredVoiceName': preferredVoiceName,
      'preferredVoiceLocale': preferredVoiceLocale,
      'speechRate': speechRate,
      'speechVolume': speechVolume,
      'speechPitch': speechPitch,
      'voiceVersion': 2,
    });
  }

  Future<void> startListening(String existingDraft) async {
    if (_disposed || listening) {
      return;
    }
    await initialize();
    if (availability != VoiceAvailability.ready) {
      if (availability == VoiceAvailability.permissionDenied ||
          availability == VoiceAvailability.permissionPermanentlyDenied) {
        _setStatus(
          'Microphone permission was denied. Allow microphone access to use voice input.',
        );
      } else {
        _setStatus(
          'Speech recognition is unavailable on this device. You can still type messages.',
        );
      }
      notifyListeners();
      return;
    }
    await stopSpeaking();
    _draftBase = existingDraft;
    _voiceDraft = existingDraft;
    _listenToken += 1;
    final token = _listenToken;
    await _setAudioActive(true);
    listening = true;
    statusMessage = 'Listening…';
    notifyListeners();
    try {
      await _recognizer.start(
        onTranscript: (text, isFinal) {
          if (_disposed || token != _listenToken || !listening) {
            return;
          }
          final recognized = text.trim();
          final buffer = <String>[
            _draftBase.trim(),
            recognized,
          ].where((part) => part.isNotEmpty).join(' ');
          _voiceDraft = buffer;
          statusMessage = isFinal ? 'Transcript ready.' : 'Listening…';
          notifyListeners();
        },
      );
    } catch (error, stack) {
      AppLog.warn(
        LogCategory.app,
        'Speech recognition failed to start',
        error: error,
        stackTrace: stack,
      );
      listening = false;
      await _setAudioActive(false);
      _setStatus('Could not start microphone capture.');
      notifyListeners();
    }
  }

  Future<void> stopListening({bool keepTranscript = true}) async {
    if (_disposed) {
      return;
    }
    if (!listening) {
      return;
    }
    _listenToken += 1;
    listening = false;
    try {
      await _recognizer.stop();
    } finally {
      await _setAudioActive(false);
      if (!keepTranscript) {
        _voiceDraft = _draftBase;
      }
      if (!_disposed) {
        _setStatus(
          keepTranscript ? 'Transcript captured.' : 'Voice input canceled.',
        );
        notifyListeners();
      }
    }
  }

  Future<void> cancelListening() async {
    if (_disposed) {
      return;
    }
    if (!listening) {
      _voiceDraft = _draftBase;
      notifyListeners();
      return;
    }
    _listenToken += 1;
    listening = false;
    try {
      await _recognizer.cancel();
    } finally {
      await _setAudioActive(false);
      if (!_disposed) {
        _voiceDraft = _draftBase;
        _setStatus('Voice input canceled.');
        notifyListeners();
      }
    }
  }

  void clearDraft() {
    if (_disposed) {
      return;
    }
    _draftBase = '';
    _voiceDraft = '';
    notifyListeners();
  }

  Future<void> submitDraft(Future<void> Function(String text) submit) async {
    final message = _voiceDraft.trim();
    if (_submitInFlight || message.isEmpty) {
      return;
    }
    _submitInFlight = true;
    try {
      await submit(message);
      clearDraft();
    } finally {
      _submitInFlight = false;
    }
  }

  Future<void> speakText(
    VoiceMessageSummary summary, {
    required bool userInitiated,
    required int messageIndex,
    MavaeTtsVoice? voiceOverride,
    double? rateOverride,
    double? volumeOverride,
    double? pitchOverride,
  }) async {
    if (_disposed) {
      return;
    }
    await initialize();
    if (!ttsReady) {
      _setStatus('Speech output is unavailable on this device.');
      notifyListeners();
      return;
    }
    if (summary.text.trim().isEmpty) {
      return;
    }
    if (!userInitiated && summary.sensitive && !speakSensitiveResponses) {
      return;
    }
    await cancelListening();
    await _setAudioActive(true);
    try {
      final voice = voiceOverride ?? selectedVoiceById(effectiveVoiceId);
      await _synthesizer.applyVoiceSettings(
        voice: voice,
        rate: (rateOverride ?? speechRate).clamp(0.2, 1.0),
        volume: (volumeOverride ?? speechVolume).clamp(0.0, 1.0),
        pitch: (pitchOverride ?? speechPitch).clamp(0.5, 2.0),
        usePitch: supportsPitch,
      );
      _lastSpokenMessageIndex = messageIndex;
      await _synthesizer.speak(summary.text);
    } catch (error, stack) {
      AppLog.warn(
        LogCategory.app,
        'Text-to-speech output failed',
        error: error,
        stackTrace: stack,
      );
      _setStatus('Could not read this response aloud.');
    } finally {
      await _setAudioActive(false);
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  Future<void> stopSpeaking() async {
    if (_disposed) {
      return;
    }
    try {
      await _synthesizer.stop();
    } finally {
      if (!_disposed) {
        speaking = false;
        await _setAudioActive(false);
        notifyListeners();
      }
    }
  }

  VoiceMessageSummary summarizeForSpeech({
    required String text,
    required int resultCount,
    required bool sensitive,
  }) {
    var clean = text
        .replaceAll(RegExp(r'https?:\/\/\S+'), ' link omitted ')
        .replaceAll(RegExp(r'\[(.*?)\]\((.*?)\)'), r'$1')
        .replaceAll(RegExp(r'[`*_#>\[\]]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (clean.length > 260) {
      clean = '${clean.substring(0, 257).trimRight()}...';
    }
    if (resultCount > 1) {
      clean = '$clean I found $resultCount, and they\'re on screen for you.';
    } else if (resultCount == 1) {
      clean = '$clean It\'s right there on screen.';
    }
    return VoiceMessageSummary(text: clean, sensitive: sensitive);
  }

  bool looksSensitive(String text) {
    final lowered = text.toLowerCase();
    return lowered.contains('invoice') ||
        lowered.contains('balance') ||
        lowered.contains('billing') ||
        lowered.contains('account') ||
        lowered.contains('support request') ||
        lowered.contains('payment due');
  }

  void _onSpeechStatus(String status) {
    if (_disposed) {
      return;
    }
    if (status == 'done' || status == 'notListening') {
      listening = false;
      _setStatus('Transcript ready.');
      unawaited(_setAudioActive(false));
      notifyListeners();
    }
  }

  void _onSpeechError(String code, String message, bool permanent) {
    if (_disposed) {
      return;
    }
    listening = false;
    if (code.contains('permission')) {
      availability = permanent
          ? VoiceAvailability.permissionPermanentlyDenied
          : VoiceAvailability.permissionDenied;
      _setStatus(
        permanent
            ? 'Microphone permission is blocked for this app.'
            : 'Microphone permission denied.',
      );
    } else if (code.contains('audio') || code.contains('microphone')) {
      availability = VoiceAvailability.noMicrophone;
      _setStatus('No microphone is available.');
    } else if (code.contains('no_match')) {
      _setStatus('No speech was recognized. Try again.');
    } else {
      _setStatus('Speech recognition error: $message');
    }
    unawaited(_setAudioActive(false));
    notifyListeners();
  }

  Future<void> _setAudioActive(bool active) async {
    try {
      final session = await AudioSession.instance;
      await session.configure(AudioSessionConfiguration.speech());
      await session.setActive(active);
    } catch (_) {}
  }

  void _setStatus(String value) {
    statusMessage = value;
    _statusTimer?.cancel();
    _statusTimer = Timer(const Duration(seconds: 4), () {
      if (_disposed) {
        return;
      }
      statusMessage = null;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _statusTimer?.cancel();
    unawaited(_recognizer.cancel());
    unawaited(_synthesizer.stop());
    unawaited(_setAudioActive(false));
    super.dispose();
  }
}
