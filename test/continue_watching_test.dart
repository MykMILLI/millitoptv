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

  test('under 3% is not in progress, over 97% counts as finished', () {
    final items = ContinueWatching.build(
      [
        _m('barely', 'movie', 1, url: 'u1'),
        _m('almost', 'movie', 2, url: 'u2'),
        _m('half', 'movie', 3, url: 'u3'),
        _m('ep', 'series', 4, url: 'u4'),
        _m('ep2', 'series', 5, url: 'u5'),
      ],
      {
        'u1': {'positionMs': 2000, 'durationMs': 100000},
        'u2': {'positionMs': 98000, 'durationMs': 100000},
        'u3': {'positionMs': 50000, 'durationMs': 100000},
        'u4': {'positionMs': 98000, 'durationMs': 100000},
        'u5': {'positionMs': 1000, 'durationMs': 100000},
      },
    );
    final byId = {for (final e in items) e.recent.mediaId: e};
    expect(byId.containsKey('barely'), isFalse);
    expect(byId.containsKey('almost'), isFalse);
    expect(byId['half']!.percent, 50);
    expect(byId['ep']!.completed, isTrue);
    expect(byId['ep']!.progress, isNull);
    // A show keeps its place even at the very start of an episode, no bar.
    expect(byId['ep2']!.progress, isNull);
    expect(byId['ep2']!.completed, isFalse);
  });
}
