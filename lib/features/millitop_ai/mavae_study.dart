import 'dart:async';

import '../../profiles/household_store.dart';
import '../../services/device_connection.dart';
import 'mavae_own_voice.dart';

/// Mavae the teacher and storyteller (the dashboard's study service, the same
/// one Home Hub's Kids' corner and Drive's Study use). On the TV each profile is
/// its own student, so stories and classes are kept per profile.
abstract class MavaeStudyApi {
  Future<Map<String, dynamic>> call(
    String action, [
    Map<String, dynamic> args = const {},
  ]);
}

/// Calls [action] until Mavae has written what it needs (a lesson plan is
/// written first when a lesson is opened before the background reached it).
/// [onWaiting] gets her message while waiting; [cancelled] stops early (null).
Future<Map<String, dynamic>?> mavaeWhenReady(
  MavaeStudyApi api,
  String action,
  Map<String, dynamic> args, {
  void Function(String message)? onWaiting,
  bool Function()? cancelled,
  int tries = 40,
}) async {
  for (var i = 0; i < tries; i++) {
    final reply = await api.call(action, args);
    if (cancelled?.call() ?? false) return null;
    if (reply['preparing'] != true) return reply;
    onWaiting?.call('${reply['message'] ?? 'Mavae is getting this ready…'}');
    final wait = (reply['retry_after'] as num?)?.toInt() ?? 15;
    await Future<void>.delayed(Duration(seconds: wait < 1 ? 1 : wait));
    if (cancelled?.call() ?? false) return null;
  }
  throw StateError(
    'Mavae is taking longer than usual. Try again in a few minutes.',
  );
}

class DeviceMavaeStudy implements MavaeStudyApi {
  DeviceMavaeStudy({required this.profileId, DeviceConnection? connection})
    : _connection = connection ?? DeviceConnection.instance;
  final int profileId;
  final DeviceConnection _connection;
  String? _name;

  @override
  Future<Map<String, dynamic>> call(
    String action, [
    Map<String, dynamic> args = const {},
  ]) async {
    _name ??= await _profileName();
    return _connection.postDevice('/api/device/mavae/study', {
      'profileId': profileId,
      'profileName': _name ?? '',
      'action': action,
      'args': {...args, 'v': 2},
    }, expectedConnection: _connection.connectionKey);
  }

  Future<String> _profileName() async {
    try {
      return (await HouseholdStore.instance.profileById(profileId))?.name ?? '';
    } catch (_) {
      return '';
    }
  }
}

/// One line of a story: who says it and how.
class MavaeStoryLine {
  const MavaeStoryLine({
    required this.text,
    this.voice,
    this.mood,
    this.speaker,
  });
  final String text;
  final String? voice;
  final String? mood;
  final String? speaker;

  static MavaeStoryLine? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final text = '${raw['text'] ?? ''}'.trim();
    if (text.isEmpty) return null;
    String? str(Object? v) =>
        v is String && v.trim().isNotEmpty ? v.trim() : null;
    return MavaeStoryLine(
      text: text,
      voice: str(raw['voice']),
      mood: str(raw['mood']),
      speaker: str(raw['speaker']),
    );
  }
}

List<MavaeStoryLine> mavaeStoryLines(Object? part) {
  final segments = part is Map ? part['segments'] : null;
  if (segments is! List) return const [];
  return segments
      .map(MavaeStoryLine.fromJson)
      .whereType<MavaeStoryLine>()
      .toList();
}

enum MavaeReaderState { idle, preparing, playing, paused, done, failed }

/// Reads a story aloud a line at a time in her expressive voice (each
/// character in their own voice and mood), fetching the next part as it goes.
/// Waits until enough of her voice is ready to play through without stopping,
/// and can pause and pick up at the same line.
class MavaeStoryReader {
  MavaeStoryReader({
    required this.api,
    required this.storyId,
    required this.lines,
    required this.part,
    required this.hasMore,
    Future<Uri?> Function(MavaeStoryLine line)? speech,
    MavaeClipPlayer? player,
    this.pollEvery = const Duration(seconds: 5),
  }) : _speech =
           speech ??
           ((line) => DeviceConnection.instance.mavaeSpeechUrl(
             line.text,
             style: 'story',
             voice: line.voice,
             mood: line.mood,
           )),
       _player = player ?? MediaKitClipPlayer();

  final MavaeStudyApi api;
  final String storyId;
  final Duration pollEvery;
  final Future<Uri?> Function(MavaeStoryLine line) _speech;
  final MavaeClipPlayer _player;

  List<MavaeStoryLine> lines;
  int part;
  bool hasMore;
  int line = 0;
  MavaeReaderState state = MavaeReaderState.idle;

  /// While preparing: roughly how long until she can start, in seconds.
  int waitSeconds = 0;
  String? error;
  String? endText;
  void Function()? onChange;
  int _run = 0;

  MavaeStoryLine? get current => line < lines.length ? lines[line] : null;

  void _set(MavaeReaderState next) {
    state = next;
    onChange?.call();
  }

  /// Plays from the current line until paused, stopped or the story ends.
  Future<void> play() async {
    final run = ++_run;
    error = null;
    try {
      if (!await _waitForVoice(run)) return;
      _set(MavaeReaderState.playing);
      Future<Uri?>? next;
      while (run == _run) {
        if (line >= lines.length) {
          if (!hasMore) {
            _set(MavaeReaderState.done);
            return;
          }
          final reply = await api.call('story.next', {
            'storyId': storyId,
            'part': part + 1,
          });
          if (run != _run) return;
          if (reply['done'] == true || reply['part'] == null) {
            endText = '${reply['say'] ?? 'The end.'}';
            hasMore = false;
            _set(MavaeReaderState.done);
            return;
          }
          part = (reply['part'] as Map)['position'] as int? ?? part + 1;
          lines = mavaeStoryLines(reply['part']);
          hasMore = reply['has_more'] == true;
          line = 0;
          next = null;
          onChange?.call();
          if (!await _waitForVoice(run)) return;
          _set(MavaeReaderState.playing);
          continue;
        }
        final url = await (next ?? _speech(lines[line]));
        if (run != _run) return;
        next = line + 1 < lines.length ? _speech(lines[line + 1]) : null;
        if (url == null) {
          throw StateError("Mavae's voice isn't available right now.");
        }
        onChange?.call();
        await _player.play(url, volume: 1);
        if (run != _run) return;
        line++;
      }
    } catch (e) {
      if (run != _run) return;
      error = e.toString().replaceFirst(
        RegExp(r'^(Bad state|Exception): '),
        '',
      );
      _set(MavaeReaderState.failed);
    }
  }

  /// True once her voice is ready enough to play through (or there's no way to tell).
  Future<bool> _waitForVoice(int run) async {
    while (run == _run) {
      final audio = await api.call('story.audio', {
        'storyId': storyId,
        'part': part,
        'from': line,
      });
      if (run != _run) return false;
      if (audio['can_start'] != false) return true;
      waitSeconds = (audio['wait_seconds'] as num?)?.round() ?? 0;
      _set(MavaeReaderState.preparing);
      await Future<void>.delayed(pollEvery);
    }
    return false;
  }

  /// Stops after saving the place; [play] continues from the same line.
  Future<void> pause() async {
    _run++;
    await _player.stop();
    _set(MavaeReaderState.paused);
  }

  Future<void> stop() async {
    _run++;
    await _player.stop();
  }
}

/// Reads a few paragraphs aloud in her expressive voice (lessons, answers),
/// making the next one while the current one plays. [onLine] gets the index
/// being read, and -1 when finished or stopped.
class MavaeReadAloud {
  MavaeReadAloud({
    Future<Uri?> Function(String text)? speech,
    MavaeClipPlayer? player,
  }) : _speech =
           speech ??
           ((text) => DeviceConnection.instance.mavaeSpeechUrl(
             text,
             style: 'story',
             mood: 'warm',
           )),
       _player = player ?? MediaKitClipPlayer();
  final Future<Uri?> Function(String text) _speech;
  final MavaeClipPlayer _player;
  int _run = 0;

  bool get speaking => _speaking;
  bool _speaking = false;

  Future<void> read(
    List<String> paragraphs, {
    void Function(int index)? onLine,
  }) async {
    final run = ++_run;
    final parts = [
      for (final p in paragraphs)
        if (p.trim().isNotEmpty) p.trim(),
    ];
    _speaking = parts.isNotEmpty;
    try {
      Future<Uri?>? next = parts.isEmpty ? null : _speech(parts.first);
      for (var i = 0; i < parts.length && run == _run; i++) {
        final url = await next;
        if (run != _run) return;
        next = i + 1 < parts.length ? _speech(parts[i + 1]) : null;
        if (url == null) return;
        onLine?.call(i);
        await _player.play(url, volume: 1);
      }
    } finally {
      if (run == _run) {
        _speaking = false;
        onLine?.call(-1);
      }
    }
  }

  Future<void> stop() async {
    _run++;
    _speaking = false;
    await _player.stop();
  }
}
