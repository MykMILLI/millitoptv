import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/live_tv_playlist.dart';
import 'package:millitop_tv/services/m3u_series_grouping.dart';
import 'package:millitop_tv/services/media_title_parser.dart';
import 'package:millitop_tv/services/media_catalog_cache.dart';
import 'package:millitop_tv/services/live_tv_source.dart';

LiveTvMediaItem episode(String id, String title, {String group = 'TV Shows'}) =>
    LiveTvMediaItem(
      id: id,
      title: title,
      streamUrl: 'https://fixture.invalid/$id',
      series: true,
      group: group,
    );

void main() {
  test('recognizes screenshot labels and alternate season syntax', () {
    final label = parseM3uEpisodeLabel('#1 Happy Family USA (2025) S01 E02');
    expect(label, isNotNull);
    expect(label!.showTitle, '#1 Happy Family USA (2025)');
    expect(label.season, 1);
    expect(label.episode, 2);
    expect(parseM3uEpisodeLabel('Fixture 2x03 - Episode title')!.season, 2);
    expect(parseM3uEpisodeLabel('Fixture S00E01')!.season, 0);
    expect(parseM3uEpisodeLabel('A movie without episode numbering'), isNull);
  });

  test('metadata query uses show title not episode label', () {
    expect(
      normalizeLiveTvMetadataTitle('#1 Happy Family USA (2025) S01 E02'),
      '#1 Happy Family USA',
    );
    expect(normalizeLiveTvMetadataTitle('Show.Name.S02E03.1080p'), 'Show Name');
    expect(
      normalizeLiveTvMetadataTitle('2001: A Space Odyssey (1968)'),
      '2001: A Space Odyssey',
    );
  });

  test('episodes become one show with sorted seasons and original streams', () {
    final rows = [
      episode('s2e1', '#1 Happy Family USA (2025) S02 E01'),
      episode('s1e2', '#1 Happy Family USA (2025) S01 E02'),
      episode('s1e1', '#1 Happy Family USA (2025) S01 E01'),
    ];
    final grouped = groupM3uSeries('source-a', rows);
    expect(grouped.items.length, 1);
    expect(grouped.items.single.title, '#1 Happy Family USA (2025)');
    final details = grouped.details[grouped.items.single.id]!;
    expect(details.episodes.map((e) => e.id), ['s1e1', 's1e2', 's2e1']);
    expect(
      details.episodes.map((e) => e.streamUrl).toSet(),
      rows.map((e) => e.streamUrl).toSet(),
    );
    expect(grouped.legacyParents['s1e1'], grouped.items.single.id);
  });

  test('group IDs are stable across playlist order', () {
    final rows = [
      episode('a', 'Fixture (2025) S01E01'),
      episode('b', 'Fixture (2025) S01E02'),
    ];
    expect(
      groupM3uSeries('a', rows).items.single.id,
      groupM3uSeries('a', rows.reversed.toList()).items.single.id,
    );
  });

  test('sources years and provider categories stay isolated', () {
    final row = episode('a', 'Fixture (2025) S01E01');
    expect(
      groupM3uSeries('source-a', [row]).items.single.id,
      isNot(groupM3uSeries('source-b', [row]).items.single.id),
    );
    final groups = groupM3uSeries('source-a', [
      row,
      episode('b', 'Fixture (2020) S01E01'),
      episode('c', 'Fixture (2025) S01E02', group: 'Different language'),
    ]);
    expect(groups.items.length, 3);
  });

  test('unrecognized labels and native series remain intact', () {
    final unknown = episode('unknown', 'Unnumbered special');
    const native = LiveTvMediaItem(
      id: 'native',
      title: 'Native show',
      streamUrl: '',
      series: true,
      seriesId: 'server-id',
    );
    final result = groupM3uSeries('source', [unknown, native]);
    expect(result.items, containsAll([unknown, native]));
    expect(result.details, isEmpty);
  });

  test('different playable variants are retained', () {
    final result = groupM3uSeries('source', [
      episode('first-copy', 'Fixture S01E01'),
      episode('second-copy', 'Fixture S01E01'),
    ]);
    expect(result.details.values.single.episodes.length, 2);
  });

  test('cached raw episodes regroup without a provider download', () async {
    final cache = MediaCatalogCache(memory: {}, persist: false);
    const source = LiveTvSource(
      id: 'cached-source',
      name: 'Cached',
      type: 'm3u',
      m3uUrl: 'https://fixture.invalid/list',
    );
    await cache.saveSource(
      1,
      source,
      movies: const [],
      series: [
        episode('one', 'Cached Fixture S01E01'),
        episode('two', 'Cached Fixture S01E02'),
      ],
    );
    final cached = await cache.source(1, source);
    final result = groupM3uSeries(source.id, cached!.series);
    expect(result.items.length, 1);
    expect(result.details.values.single.episodes.length, 2);
    expect(cached.series.length, 2);
  });

  test('Key & Peele spellings stay one show', () {
    final result = groupM3uSeries('s', [
      episode('1', 'Key & Peele S01E01 Pilot'),
      episode('2', 'Key &amp; Peele S01E02 Two'),
      episode('3', 'Key and Peele S01E03 Three'),
      episode('4', 'Other Show S01E01'),
    ]);
    expect(result.items.length, 2);
    final key = result.items.firstWhere((i) => i.title.startsWith('Key'));
    expect(key.title, 'Key & Peele');
    expect(result.details[key.id]!.episodes.length, 3);
  });
}
