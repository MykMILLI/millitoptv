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

  Map<String, dynamic> rec(int pos, int dur, {String? at, bool complete = false}) =>
      {
        'positionMs': pos,
        'durationMs': dur,
        'complete': complete,
        if (at != null) 'updatedAtUtc': at,
      };

  test('movies under 3% are hidden, 3% to 96% show a bar, 97% is finished', () {
    final items = ContinueWatching.build(
      [
        _m('low', 'movie', 1, url: 'low'),
        _m('edge', 'movie', 2, url: 'edge'),
        _m('mid', 'movie', 3, url: 'mid'),
        _m('late', 'movie', 4, url: 'late'),
        _m('done', 'movie', 5, url: 'done'),
      ],
      {
        'low': rec(2900, 100000),
        'edge': rec(3000, 100000),
        'mid': rec(50000, 100000),
        'late': rec(96000, 100000),
        // Not flagged complete: the 97% rule alone must finish it.
        'done': rec(97000, 100000),
      },
    );
    expect(items.map((e) => e.recent.mediaId), ['edge', 'mid', 'late']);
    expect(items.every((e) => e.progress != null), isTrue);
  });

  test('a series at 97% becomes next-episode; a barely started one has no bar', () {
    final items = ContinueWatching.build(
      [
        _m('finished', 'series', 1, url: 's1'),
        _m('fresh', 'series', 2, url: 's2'),
      ],
      {'s1': rec(97500, 100000), 's2': rec(1000, 100000)},
    );
    expect(items.map((e) => e.recent.mediaId), ['finished', 'fresh']);
    expect(items[0].upNext, isTrue);
    expect(items[0].progress, isNull);
    expect(items[1].upNext, isFalse);
    expect(items[1].progress, isNull);
  });

  test('the title played most recently comes first, even if opened earlier', () {
    // "old" was opened 60 minutes ago but its position was saved just now
    // (for example by another device); "new" was opened 5 minutes ago.
    final items = ContinueWatching.build(
      [
        _m('old', 'movie', 60, url: 'o'),
        _m('new', 'movie', 5, url: 'n'),
      ],
      {
        'o': rec(40000, 100000, at: '2026-12-08T11:59:00Z'),
        'n': rec(40000, 100000, at: '2026-12-08T11:30:00Z'),
      },
    );
    expect(items.map((e) => e.recent.mediaId), ['old', 'new']);
  });
}
