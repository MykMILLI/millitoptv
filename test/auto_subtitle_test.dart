import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/online_subtitles.dart';

void main() {
  importStatusTests();

  test('an exact match says it was matched to this file', () {
    const found = AutoSubtitle(
      text: 'x',
      exact: true,
      source: 'opensubtitles',
      release: 'The.Body.2023.1080p',
    );
    expect(found.label, 'The.Body.2023.1080p · matched to this file');
  });

  test('a title guess says it is a best guess, with or without a release', () {
    const guess = AutoSubtitle(text: 'x', exact: false, source: 'library');
    expect(guess.label, 'best guess');
    const named = AutoSubtitle(
      text: 'x',
      exact: false,
      source: 'subdl',
      release: 'Rel',
    );
    expect(named.label, 'Rel · best guess');
  });
}

void importStatusTests() {
  test('Jellyfin import status reads the dashboard answer', () {
    final status = JellyfinImportStatus.fromJson({
      'running': false,
      'error': '',
      'total': 10,
      'scanned': 10,
      'imported': 7,
      'skipped': 2,
      'failed': 1,
    });
    expect(status.running, isFalse);
    expect(status.progress, 'Checked 10 of 10 videos · 7 subtitles added');
    expect(
      status.summary,
      'Done: 7 subtitles added from Jellyfin, 2 already in the library or '
      'without text, 1 could not be read.',
    );
  });
}
