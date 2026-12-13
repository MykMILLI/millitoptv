import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/jellyfin_client.dart';

JellyfinApi _api(
  Future<JellyfinHttpResponse> Function(Uri uri) handler,
  List<String> paths,
) => JellyfinApi(
  serverUrl: 'http://den.local:8096',
  deviceId: 'dev1',
  deviceName: 'Test',
  accessToken: 'tok',
  transport: (method, uri, headers, body) {
    paths.add(uri.path);
    return handler(uri);
  },
);

JellyfinHttpResponse _json(Object value) =>
    JellyfinHttpResponse(200, jsonEncode(value));

Map<String, dynamic> _episode(int n) => {
  'Id': 'ep$n',
  'Name': 'Episode $n',
  'Type': 'Episode',
  'SeriesId': 'kp',
  'ParentIndexNumber': 1,
  'IndexNumber': n,
};

void main() {
  test('the plain parent query is used when it finds episodes', () async {
    final paths = <String>[];
    final api = _api((uri) async {
      return _json({
        'TotalRecordCount': 2,
        'Items': [_episode(1), _episode(2)],
      });
    }, paths);
    final found = await api.episodes('u1', 'kp');
    expect(found, hasLength(2));
    expect(paths, ['/Items']);
  });

  test('falls back to the Shows route when the parent query is empty', () async {
    final paths = <String>[];
    final api = _api((uri) async {
      if (uri.path == '/Shows/kp/Episodes') {
        return _json({
          'TotalRecordCount': 2,
          'Items': [_episode(1), _episode(2)],
        });
      }
      return _json({'TotalRecordCount': 0, 'Items': []});
    }, paths);
    final found = await api.episodes('u1', 'kp');
    expect(found.map((e) => e.itemId), ['ep1', 'ep2']);
    expect(paths, contains('/Shows/kp/Episodes'));
  });

  test('falls back to ancestors, then to seasons', () async {
    final paths = <String>[];
    final api = _api((uri) async {
      if (uri.path == '/Shows/kp/Seasons') {
        return _json({
          'Items': [
            {'Id': 's1', 'Type': 'Season'},
          ],
        });
      }
      if (uri.path == '/Items' && uri.queryParameters['ParentId'] == 's1') {
        return _json({
          'TotalRecordCount': 1,
          'Items': [_episode(1)],
        });
      }
      return _json({'TotalRecordCount': 0, 'Items': []});
    }, paths);
    final found = await api.episodes('u1', 'kp');
    expect(found, hasLength(1));
    expect(paths, contains('/Shows/kp/Seasons'));
  });

  test('a real empty show is empty, not an error', () async {
    final api = _api(
      (uri) async => _json({'TotalRecordCount': 0, 'Items': []}),
      <String>[],
    );
    expect(await api.episodes('u1', 'kp'), isEmpty);
  });

  test('an error on one route does not hide episodes found on another', () async {
    final api = _api((uri) async {
      if (uri.path == '/Items') {
        return const JellyfinHttpResponse(500, 'boom');
      }
      return _json({
        'TotalRecordCount': 1,
        'Items': [_episode(1)],
      });
    }, <String>[]);
    expect(await api.episodes('u1', 'kp'), hasLength(1));
  });
}
