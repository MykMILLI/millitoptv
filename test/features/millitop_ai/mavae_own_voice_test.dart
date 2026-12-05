import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_own_voice.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_voice.dart';
import 'package:millitop_tv/services/home_preferences.dart';

class _Prefs extends HomePreferences {
  _Prefs(this.settings);
  Map<String, dynamic> settings;

  @override
  Future<Map<String, dynamic>> mavaeVoiceSettings(int profile) async => settings;

  @override
  Future<void> saveMavaeVoiceSettings(int profile, Map<String, dynamic> value) async {
    settings = Map<String, dynamic>.from(value);
  }
}

class _Recognizer implements MavaeSpeechRecognizer {
  @override
  Future<VoiceAvailability> initialize({
    required void Function(String status) onStatus,
    required void Function(String code, String message, bool permanent) onError,
  }) async => VoiceAvailability.ready;
  @override
  Future<void> start({required void Function(String text, bool isFinal) onTranscript}) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> cancel() async {}
  @override
  bool get isListening => false;
}

class _DeviceVoice implements MavaeSpeechSynthesizer {
  final spoken = <String>[];
  MavaeTtsVoice? applied;
  @override
  Future<bool> initialize({
    required VoidCallback onStart,
    required VoidCallback onComplete,
    required void Function(String message) onError,
  }) async => true;
  @override
  Future<List<MavaeTtsVoice>> listVoices() async => const [
    MavaeTtsVoice(id: 'en-us|aria|1', name: 'Aria', locale: 'en-US', attributes: {'gender': 'female'}),
  ];
  @override
  Future<void> applyVoiceSettings({
    required MavaeTtsVoice? voice,
    required double rate,
    required double volume,
    required double pitch,
    required bool usePitch,
  }) async => applied = voice;
  @override
  bool get supportsPitch => true;
  @override
  Future<void> speak(String text) async => spoken.add(text);
  @override
  Future<void> stop() async {}
}

class _Player implements MavaeClipPlayer {
  final played = <Uri>[];
  bool fail = false;
  @override
  Future<void> play(Uri url, {required double volume}) async {
    if (fail) throw StateError('no audio');
    played.add(url);
  }

  @override
  Future<void> stop() async {}
}

void main() {
  final clip = Uri.parse('https://tvadmin.millitop.net/api/mavae/voice/abcdefghijklmnopqrstuvwx.mp3');

  test('Mavae speaks with her own voice, and the device voice is the backup', () async {
    final device = _DeviceVoice();
    final player = _Player();
    Uri? url = clip;
    final synth = MavaeOwnVoiceSynthesizer(device: device, player: player, speechUrl: (_) async => url);
    await synth.initialize(onStart: () {}, onComplete: () {}, onError: (_) {});
    final voices = await synth.listVoices();
    expect(voices.first.id, mavaeOwnVoiceId);

    await synth.applyVoiceSettings(voice: mavaeOwnVoice, rate: .5, volume: 1, pitch: 1, usePitch: true);
    await synth.speak('Hi Mykal!');
    expect(player.played, [clip]);
    expect(device.spoken, isEmpty);

    url = null; // server voice unavailable
    await synth.speak('Still here!');
    expect(device.spoken, ['Still here!']);

    url = clip;
    player.fail = true; // clip would not play
    await synth.speak('Try again');
    expect(device.spoken.last, 'Try again');
  });

  test('her backup voice is a woman, never the device default', () {
    const voices = [
      MavaeTtsVoice(id: 'd', name: 'Microsoft David - English (United States)', locale: 'en-US'),
      MavaeTtsVoice(id: 'm', name: 'Microsoft Mark - English (United States)', locale: 'en-US'),
      MavaeTtsVoice(id: 'z', name: 'Microsoft Zira - English (United States)', locale: 'en-US'),
      MavaeTtsVoice(id: 'a', name: 'Microsoft Ava Online (Natural) - English (United States)', locale: 'en-US'),
    ];
    expect(mavaeFemaleBackupVoice(voices)?.id, 'a');
    expect(mavaeFemaleBackupVoice(voices.take(3).toList())?.id, 'z');
    expect(mavaeFemaleBackupVoice(voices.take(2).toList()), isNull);
  });

  test('when her voice is unreachable, the backup gets a female device voice', () async {
    final device = _DeviceVoice();
    final synth = MavaeOwnVoiceSynthesizer(device: device, player: _Player(), speechUrl: (_) async => null);
    await synth.listVoices();
    await synth.applyVoiceSettings(voice: mavaeOwnVoice, rate: .5, volume: 1, pitch: 1, usePitch: true);
    expect(device.applied?.id, 'en-us|aria|1');
  });

  test('long replies are spoken a sentence at a time, next one fetched while the first plays', () async {
    expect(mavaeSentences('Ok! Rachel is reading tonight. Avery picks the movie. Want a reminder?'),
        ['Ok! Rachel is reading tonight.', 'Avery picks the movie.', 'Want a reminder?']);
    expect(mavaeSentences(List.generate(8, (i) => 'This is sentence number $i.').join(' ')), hasLength(8));
    final asked = <String>[];
    final player = _Player();
    final synth = MavaeOwnVoiceSynthesizer(
      device: _DeviceVoice(),
      player: player,
      speechUrl: (t) async {
        asked.add(t);
        return Uri.parse('https://x/api/mavae/voice/${'a' * 23}${asked.length}.mp3');
      },
    );
    await synth.applyVoiceSettings(voice: mavaeOwnVoice, rate: .5, volume: 1, pitch: 1, usePitch: true);
    await synth.speak('Rachel is reading tonight. Avery picks the movie.');
    expect(asked, ['Rachel is reading tonight.', 'Avery picks the movie.']);
    expect(player.played.length, 2);
  });

  test('picking a device voice uses the device', () async {
    final device = _DeviceVoice();
    final player = _Player();
    final synth = MavaeOwnVoiceSynthesizer(device: device, player: player, speechUrl: (_) async => clip);
    final aria = (await synth.listVoices()).last;
    await synth.applyVoiceSettings(voice: aria, rate: .5, volume: 1, pitch: 1, usePitch: true);
    await synth.speak('Hello');
    expect(player.played, isEmpty);
    expect(device.spoken, ['Hello']);
    expect(device.applied?.id, 'en-us|aria|1');
  });

  test('existing users move to her own voice, with spoken replies on', () async {
    final prefs = _Prefs({'speakResponses': false, 'preferredVoiceId': 'en-us|aria|1'});
    final controller = MavaeVoiceController(
      profileId: 1,
      preferences: prefs,
      recognizer: _Recognizer(),
      synthesizer: MavaeOwnVoiceSynthesizer(device: _DeviceVoice(), player: _Player(), speechUrl: (_) async => clip),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.effectiveVoiceId, mavaeOwnVoiceId);
    expect(controller.speakResponses, isTrue);
    expect(prefs.settings['voiceVersion'], 2);
    expect(controller.filterVoices('recommended').first.id, mavaeOwnVoiceId);
  });

  test('a choice made after the move is kept', () async {
    final prefs = _Prefs({'speakResponses': false, 'preferredVoiceId': 'en-us|aria|1', 'voiceVersion': 2});
    final controller = MavaeVoiceController(
      profileId: 1,
      preferences: prefs,
      recognizer: _Recognizer(),
      synthesizer: MavaeOwnVoiceSynthesizer(device: _DeviceVoice(), player: _Player(), speechUrl: (_) async => clip),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.effectiveVoiceId, 'en-us|aria|1');
    expect(controller.speakResponses, isFalse);
  });
}
