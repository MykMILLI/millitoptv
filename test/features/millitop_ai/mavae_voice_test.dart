import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_voice.dart';
import 'package:millitop_tv/services/home_preferences.dart';

class _FakePreferences extends HomePreferences {
  Map<String, dynamic> settings = const {
    'speakResponses': false,
    'speakSensitiveResponses': false,
  };

  @override
  Future<Map<String, dynamic>> mavaeVoiceSettings(int profile) async =>
      settings;

  @override
  Future<void> saveMavaeVoiceSettings(
    int profile,
    Map<String, dynamic> value,
  ) async {
    settings = Map<String, dynamic>.from(value);
  }
}

class _FakeRecognizer implements MavaeSpeechRecognizer {
  VoiceAvailability availability;
  _FakeRecognizer({this.availability = VoiceAvailability.ready});

  void Function(String status)? _onStatus;
  void Function(String code, String message, bool permanent)? _onError;
  void Function(String text, bool isFinal)? _onTranscript;
  bool started = false;
  bool stopped = false;
  bool canceled = false;
  bool _listening = false;

  @override
  Future<VoiceAvailability> initialize({
    required void Function(String status) onStatus,
    required void Function(String code, String message, bool permanent) onError,
  }) async {
    _onStatus = onStatus;
    _onError = onError;
    return availability;
  }

  @override
  Future<void> start({
    required void Function(String text, bool isFinal) onTranscript,
  }) async {
    started = true;
    _listening = true;
    _onTranscript = onTranscript;
  }

  @override
  Future<void> stop() async {
    stopped = true;
    _listening = false;
    _onStatus?.call('done');
  }

  @override
  Future<void> cancel() async {
    canceled = true;
    _listening = false;
    _onStatus?.call('notListening');
  }

  @override
  bool get isListening => _listening;

  void emitTranscript(String text, {required bool finalResult}) {
    _onTranscript?.call(text, finalResult);
  }

  void emitError(String code, {bool permanent = false}) {
    _onError?.call(code, code, permanent);
  }
}

class _FakeSynthesizer implements MavaeSpeechSynthesizer {
  _FakeSynthesizer({List<MavaeTtsVoice>? voices}) : voices = voices ?? const [];
  final List<MavaeTtsVoice> voices;
  @override
  bool get supportsPitch => true;
  VoidCallback? _onStart;
  VoidCallback? _onComplete;
  void Function(String message)? _onError;
  String? lastSpoken;
  MavaeTtsVoice? lastAppliedVoice;
  double lastRate = 0.0;
  double lastVolume = 0.0;
  double lastPitch = 0.0;
  bool lastUsePitch = false;
  int speakCalls = 0;
  int stopCalls = 0;

  @override
  Future<bool> initialize({
    required VoidCallback onStart,
    required VoidCallback onComplete,
    required void Function(String message) onError,
  }) async {
    _onStart = onStart;
    _onComplete = onComplete;
    _onError = onError;
    return true;
  }

  @override
  Future<List<MavaeTtsVoice>> listVoices() async => voices;

  @override
  Future<void> applyVoiceSettings({
    required MavaeTtsVoice? voice,
    required double rate,
    required double volume,
    required double pitch,
    required bool usePitch,
  }) async {
    lastAppliedVoice = voice;
    lastRate = rate;
    lastVolume = volume;
    lastPitch = pitch;
    lastUsePitch = usePitch;
  }

  @override
  Future<void> speak(String text) async {
    speakCalls += 1;
    lastSpoken = text;
    _onStart?.call();
    _onComplete?.call();
  }

  @override
  Future<void> stop() async {
    stopCalls += 1;
    _onComplete?.call();
  }

  void emitError(String message) {
    _onError?.call(message);
  }
}

void main() {
  test('start, stop, and cancel listening update draft safely', () async {
    final recognizer = _FakeRecognizer();
    final controller = MavaeVoiceController(
      profileId: 1,
      preferences: _FakePreferences(),
      recognizer: recognizer,
      synthesizer: _FakeSynthesizer(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await controller.startListening('Play');
    expect(controller.listening, isTrue);
    recognizer.emitTranscript('NBA TV', finalResult: false);
    expect(controller.draftText, 'Play NBA TV');
    await controller.stopListening(keepTranscript: true);
    expect(controller.listening, isFalse);
    expect(controller.draftText, 'Play NBA TV');

    await controller.startListening('Play');
    recognizer.emitTranscript('ESPN', finalResult: false);
    await controller.cancelListening();
    expect(controller.listening, isFalse);
    expect(controller.draftText, 'Play');
  });

  test('permission denied and unavailable keep text chat usable', () async {
    final denied = _FakeRecognizer(
      availability: VoiceAvailability.permissionDenied,
    );
    final controller = MavaeVoiceController(
      profileId: 1,
      preferences: _FakePreferences(),
      recognizer: denied,
      synthesizer: _FakeSynthesizer(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await controller.startListening('hello');
    expect(controller.listening, isFalse);
    expect(controller.statusMessage, isNotNull);
  });

  test(
    'partial and final transcripts update draft once without auto-submit',
    () async {
      final recognizer = _FakeRecognizer();
      final controller = MavaeVoiceController(
        profileId: 1,
        preferences: _FakePreferences(),
        recognizer: recognizer,
        synthesizer: _FakeSynthesizer(),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.startListening('');
      recognizer.emitTranscript('Cop and', finalResult: false);
      expect(controller.draftText, 'Cop and');
      recognizer.emitTranscript('Cop and a Half', finalResult: true);
      expect(controller.draftText, 'Cop and a Half');
    },
  );

  test('submitDraft sends exactly once per accepted utterance', () async {
    final recognizer = _FakeRecognizer();
    final controller = MavaeVoiceController(
      profileId: 1,
      preferences: _FakePreferences(),
      recognizer: recognizer,
      synthesizer: _FakeSynthesizer(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await controller.startListening('');
    recognizer.emitTranscript('Play NBA TV', finalResult: true);
    var submissions = 0;
    String? sent;
    await controller.submitDraft((text) async {
      submissions += 1;
      sent = text;
    });
    await controller.submitDraft((text) async {
      submissions += 1;
    });
    expect(submissions, 1);
    expect(sent, 'Play NBA TV');
  });

  test('typed draft is preserved when voice input is canceled', () async {
    final recognizer = _FakeRecognizer();
    final controller = MavaeVoiceController(
      profileId: 1,
      preferences: _FakePreferences(),
      recognizer: recognizer,
      synthesizer: _FakeSynthesizer(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await controller.startListening('User typed text');
    recognizer.emitTranscript('new words', finalResult: false);
    expect(controller.draftText, 'User typed text new words');
    await controller.cancelListening();
    expect(controller.draftText, 'User typed text');
  });

  test(
    'dispose during listening prevents stale updates from changing draft',
    () async {
      final recognizer = _FakeRecognizer();
      final controller = MavaeVoiceController(
        profileId: 1,
        preferences: _FakePreferences(),
        recognizer: recognizer,
        synthesizer: _FakeSynthesizer(),
      );
      await controller.initialize();
      await controller.startListening('Keep');
      controller.dispose();
      recognizer.emitTranscript('Should ignore', finalResult: true);
      expect(controller.draftText, isNot('Keep Should ignore'));
    },
  );

  test('sensitive responses are not auto-spoken without opt-in', () async {
    final synth = _FakeSynthesizer();
    final controller = MavaeVoiceController(
      profileId: 1,
      preferences: _FakePreferences(),
      recognizer: _FakeRecognizer(),
      synthesizer: synth,
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    await controller.speakText(
      const VoiceMessageSummary(
        text: 'Billing balance due tomorrow.',
        sensitive: true,
      ),
      userInitiated: false,
      messageIndex: 1,
    );
    expect(synth.speakCalls, 0);

    await controller.speakText(
      const VoiceMessageSummary(
        text: 'Billing balance due tomorrow.',
        sensitive: true,
      ),
      userInitiated: true,
      messageIndex: 2,
    );
    expect(synth.speakCalls, 1);
  });

  test('speech output can be interrupted and stopped explicitly', () async {
    final synth = _FakeSynthesizer();
    final controller = MavaeVoiceController(
      profileId: 1,
      preferences: _FakePreferences(),
      recognizer: _FakeRecognizer(),
      synthesizer: synth,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await controller.speakText(
      const VoiceMessageSummary(
        text: 'Testing playback summary.',
        sensitive: false,
      ),
      userInitiated: true,
      messageIndex: 3,
    );
    await controller.stopSpeaking();
    expect(synth.stopCalls, greaterThanOrEqualTo(1));
    expect(controller.speaking, isFalse);
  });

  test(
    'voice enumeration, filter, and fallback work when preferred voice is missing',
    () async {
      final prefs = _FakePreferences()
        ..settings = {
          'speakResponses': true,
          'speakSensitiveResponses': false,
          'preferredVoiceId': 'en-us|missing|x',
          'preferredVoiceName': 'Missing Voice',
          'preferredVoiceLocale': 'en-US',
        };
      final synth = _FakeSynthesizer(
        voices: const [
          MavaeTtsVoice(id: 'en-us|ava|1', name: 'Ava', locale: 'en-US'),
          MavaeTtsVoice(id: 'es-es|jorge|1', name: 'Jorge', locale: 'es-ES'),
        ],
      );
      final controller = MavaeVoiceController(
        profileId: 1,
        preferences: prefs,
        recognizer: _FakeRecognizer(),
        synthesizer: synth,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(controller.voices.length, 2);
      expect(controller.filterVoices('en').single.name, 'Ava');
      expect(controller.effectiveVoiceId, 'en-us|ava|1');
      expect(controller.voiceFallbackMessage, isNotNull);
    },
  );

  test(
    'recommended warm voice filter prioritizes likely female English voices',
    () async {
      final controller = MavaeVoiceController(
        profileId: 1,
        preferences: _FakePreferences(),
        recognizer: _FakeRecognizer(),
        synthesizer: _FakeSynthesizer(
          voices: const [
            MavaeTtsVoice(
              id: 'en-us|aria|1',
              name: 'Aria Natural',
              locale: 'en-US',
              attributes: {'gender': 'female'},
            ),
            MavaeTtsVoice(id: 'en-us|david|1', name: 'David', locale: 'en-US'),
            MavaeTtsVoice(id: 'es-es|jorge|1', name: 'Jorge', locale: 'es-ES'),
          ],
        ),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      final recommended = controller.filterVoices('recommended');
      expect(recommended, isNotEmpty);
      expect(recommended.first.name, contains('Aria'));
    },
  );

  test(
    'preview uses selected temporary voice without persisting selection',
    () async {
      final prefs = _FakePreferences();
      final synth = _FakeSynthesizer(
        voices: const [
          MavaeTtsVoice(id: 'en-us|ava|1', name: 'Ava', locale: 'en-US'),
          MavaeTtsVoice(id: 'en-gb|sonia|1', name: 'Sonia', locale: 'en-GB'),
        ],
      );
      final controller = MavaeVoiceController(
        profileId: 1,
        preferences: prefs,
        recognizer: _FakeRecognizer(),
        synthesizer: synth,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.previewVoice(
        voice: controller.voices[1],
        rate: 0.55,
        volume: 0.9,
        pitch: 1.2,
      );
      expect(synth.lastAppliedVoice?.id, controller.voices[1].id);
      expect(synth.lastSpoken, MavaeVoiceController.previewSample);
      expect(controller.preferredVoiceId, isNull);
    },
  );

  test(
    'save preferences persist and survive restart for same profile',
    () async {
      final prefs = _FakePreferences();
      final synth = _FakeSynthesizer(
        voices: const [
          MavaeTtsVoice(id: 'en-us|ava|1', name: 'Ava', locale: 'en-US'),
        ],
      );
      final controller = MavaeVoiceController(
        profileId: 1,
        preferences: prefs,
        recognizer: _FakeRecognizer(),
        synthesizer: synth,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.saveVoicePreferences(
        selectedVoiceId: 'en-us|ava|1',
        rate: 0.6,
        volume: 0.8,
        pitch: 1.1,
        speakResponsesEnabled: true,
        speakSensitiveEnabled: false,
      );
      final restarted = MavaeVoiceController(
        profileId: 1,
        preferences: prefs,
        recognizer: _FakeRecognizer(),
        synthesizer: _FakeSynthesizer(voices: synth.voices),
      );
      addTearDown(restarted.dispose);
      await restarted.initialize();
      expect(restarted.preferredVoiceId, 'en-us|ava|1');
      expect(restarted.speechRate, closeTo(0.6, 0.0001));
      expect(restarted.speechVolume, closeTo(0.8, 0.0001));
      expect(restarted.speechPitch, closeTo(1.1, 0.0001));
    },
  );

  test('profile-scoped settings do not leak across profiles', () async {
    final prefsByProfile = <int, Map<String, dynamic>>{};
    final prefs = _ProfilePrefs(prefsByProfile);
    final voices = const [
      MavaeTtsVoice(id: 'en-us|ava|1', name: 'Ava', locale: 'en-US'),
      MavaeTtsVoice(id: 'en-gb|sonia|1', name: 'Sonia', locale: 'en-GB'),
    ];
    final first = MavaeVoiceController(
      profileId: 1,
      preferences: prefs,
      recognizer: _FakeRecognizer(),
      synthesizer: _FakeSynthesizer(voices: voices),
    );
    addTearDown(first.dispose);
    await first.initialize();
    await first.saveVoicePreferences(
      selectedVoiceId: voices[0].id,
      rate: 0.5,
      volume: 0.7,
      pitch: 1.0,
      speakResponsesEnabled: true,
      speakSensitiveEnabled: false,
    );

    final second = MavaeVoiceController(
      profileId: 2,
      preferences: prefs,
      recognizer: _FakeRecognizer(),
      synthesizer: _FakeSynthesizer(voices: voices),
    );
    addTearDown(second.dispose);
    await second.initialize();
    expect(second.preferredVoiceId, isNull);
    expect(second.speakResponses, isFalse);
  });
}

class _ProfilePrefs extends HomePreferences {
  _ProfilePrefs(this._settings);
  final Map<int, Map<String, dynamic>> _settings;

  @override
  Future<Map<String, dynamic>> mavaeVoiceSettings(int profile) async {
    return _settings[profile] ??
        const {
          'speakResponses': false,
          'speakSensitiveResponses': false,
          'preferredVoiceId': null,
          'preferredVoiceName': null,
          'preferredVoiceLocale': null,
          'speechRate': 0.48,
          'speechVolume': 1.0,
          'speechPitch': 1.0,
        };
  }

  @override
  Future<void> saveMavaeVoiceSettings(
    int profile,
    Map<String, dynamic> settings,
  ) async {
    _settings[profile] = Map<String, dynamic>.from(settings);
  }
}
