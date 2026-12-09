import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/continue_watching.dart';
import 'package:millitop_tv/services/home_preferences.dart';

LiveTvRecentMedia _m(String id, String type, int minutesAgo, {String? url}) =>
    LiveTvRecentMedia(
      sourceId: 'xt1',
      mediaType: type,
      mediaId: id,
      title: id,
      streamUrl: url,
      watchedAtUtc: DateTime.utc(
        2026,
        12,
        8,
        12,
      ).subtract(Duration(minutes: minutesAgo)),
    );

void main() {
  test('drops finished movies, keeps series as next episode', () {
    final items = ContinueWatching.build(
      [
        _m('a', 'movie', 1, url: 'u1'),
        _m('b', 'series', 2, url: 'u2'),
        _m('c', 'movie', 3, url: 'u3'),
      ],
      {
        'u1': {'positionMs': 99000, 'durationMs': 100000, 'complete': true},
        'u2': {'positionMs': 99000, 'durationMs': 100000, 'complete': true},
        'u3': {'positionMs': 30000, 'durationMs': 120000, 'complete': false},
      },
    );
    expect(items.map((e) => e.recent.mediaId), ['b', 'c']);
    expect(items[0].upNext, isTrue);
    expect(items[1].progress, closeTo(0.25, 0.001));
    expect(items[1].remaining, const Duration(milliseconds: 90000));
  });

  test('entries without progress stay, duplicates collapse, newest first', () {
    final items = ContinueWatching.build([
      _m('x', 'movie', 10),
      _m('y', 'movie', 1),
      _m('x', 'movie', 5),
    ], const {});
    expect(items.map((e) => e.recent.mediaId), ['y', 'x']);
    expect(items.last.progress, isNull);
  });
}
