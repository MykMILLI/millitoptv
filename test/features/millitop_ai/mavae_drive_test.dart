import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/features/millitop_ai/mavae_drive.dart';
import 'package:millitop_tv/services/global_playlists.dart';

MavaeDrive drive(
  List<Map<String, dynamic>> sent,
  Map<String, dynamic> reply, {
  List<String>? played,
}) => MavaeDrive(
  profileId: 3,
  send: (body, key) async {
    sent.add(body);
    return reply;
  },
  player: (profileId, title, url, kind) async => played?.add('$title|$url|$kind'),
  playlists: (_) async => const [],
);

void main() {
  test('plans are checked exactly, and there is no way to delete', () {
    expect(MavaeDrive.validate('drive_link', {}), isTrue);
    expect(MavaeDrive.validate('drive_play', {'query': 'Up'}), isTrue);
    expect(MavaeDrive.validate('drive_play', {'query': 'Up', 'path': '/x'}), isFalse);
    expect(MavaeDrive.validate('drive_search', {'query': 'a', 'kind': 'everything'}), isFalse);
    expect(MavaeDrive.validate('drive_about', {'query': 'trip', 'question': 'when?'}), isTrue);
    expect(MavaeDrive.validate('preview_drive_note', {'title': 'T', 'body': 'B'}), isTrue);
    expect(MavaeDrive.validate('preview_drive_note', {'title': '', 'body': 'B'}), isFalse);
    expect(MavaeDrive.validate('drive_delete', {'path': '/a'}), isFalse);
  });

  test('only talk about Drive skips the local shortcuts', () {
    expect(MavaeDrive.mentionsDrive('play up from my drive'), isTrue);
    expect(MavaeDrive.mentionsDrive('save a note to drive'), isTrue);
    expect(MavaeDrive.mentionsDrive('link my drive'), isTrue);
    expect(MavaeDrive.mentionsDrive('play the channel abc'), isFalse);
    expect(MavaeDrive.mentionsDrive('what is the drive time to dallas'), isFalse);
  });

  test('a TV item reference holds no address', () {
    final ref = MavaeDrive.itemRef(
      const HubItem(
        type: HubMediaType.movie,
        sourceId: 'src 1',
        id: 'a/b',
        title: 'Up',
        sourceName: 'Source',
        payload: {'url': 'http://user:pass@host/stream'},
      ),
    );
    expect(ref, 'millitop:movie/src%201/a%2Fb');
    expect(ref.contains('pass'), isFalse);
  });

  test('play starts the player only for an https link', () async {
    final sent = <Map<String, dynamic>>[];
    final played = <String>[];
    final ok = await drive(sent, {
      'text': 'Playing Up.',
      'actions': [
        {'type': 'play_drive', 'url': 'https://files.example.net/api/mavae/stream?t=x', 'title': 'Up', 'kind': 'video'},
      ],
    }, played: played).run('drive_play', {'query': 'Up'}, 'key');
    expect(ok.text, 'Playing Up.');
    expect(played, ['Up|https://files.example.net/api/mavae/stream?t=x|video']);
    expect(sent.single['profileId'], 3);
    expect(sent.single['tool'], 'drive.play');

    played.clear();
    await drive(sent, {
      'text': 'x',
      'actions': [
        {'type': 'play_drive', 'url': 'http://files.example.net/a', 'title': 'Up', 'kind': 'video'},
        {'type': 'play_drive', 'url': 'javascript:alert(1)', 'title': 'Up', 'kind': 'video'},
      ],
    }, played: played).run('drive_play', {'query': 'Up'}, 'key');
    expect(played, isEmpty);
  });

  test('a link to approve is shown in the words', () async {
    final reply = await drive([], {
      'text': 'Open this link.',
      'actions': [
        {'type': 'open_link', 'url': 'https://files.example.net/settings/connect-desktop?request=abc'},
      ],
    }).run('drive_link', {}, 'key');
    expect(reply.text, contains('connect-desktop?request=abc'));
  });

  test('saving is a preview first; nothing is sent until confirmed', () async {
    final sent = <Map<String, dynamic>>[];
    final reply = await drive(sent, {'text': 'Saved'}).preview(
      'preview_drive_note',
      {'title': 'Pizza', 'body': 'Friday'},
      'key',
      'state',
    );
    expect(reply.proposal, isNotNull);
    expect(reply.proposal!.summary, contains('Pizza'));
    expect(sent, isEmpty);
  });

  test('an unknown playlist is reported, not saved', () async {
    final sent = <Map<String, dynamic>>[];
    final reply = await drive(sent, {'text': 'Saved'}).preview(
      'preview_drive_playlist',
      {'playlistName': 'Road trip'},
      'key',
      'state',
    );
    expect(reply.proposal, isNull);
    expect(reply.text, contains('Road trip'));
    expect(sent, isEmpty);
  });

  test('a failure becomes a friendly line, never an error', () async {
    final service = MavaeDrive(
      profileId: 1,
      send: (_, __) async => throw StateError('boom'),
      player: (a, b, c, d) async {},
      playlists: (_) async => const [],
    );
    final reply = await service.run('drive_search', {'query': 'a', 'kind': 'any'}, 'key');
    expect(reply.text, contains("couldn't reach your Drive"));
  });
}
