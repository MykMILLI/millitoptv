import 'package:flutter_test/flutter_test.dart';
import 'package:millitop_tv/services/music_search.dart';
import 'package:millitop_tv/services/music_service.dart';

MusicTrack _track(String title, String artist, [String album = 'Album']) =>
    MusicTrack(
      id: '$artist-$title',
      title: title,
      artist: artist,
      album: album,
      durationSeconds: 200,
    );

void main() {
  final index = MusicSearchIndex([
    _track('I bet U won\'t', 'Level'),
    _track('Bet', 'Tinashe'),
    _track('You Won\'t Be Alone', 'Someone'),
    _track('Nothin\' on You', 'B.o.B'),
    _track('Me & U', 'Cassie'),
    _track('Back in Black', 'AC/DC'),
    _track('All the Small Things', 'blink-182'),
    _track('Déjà Vu', 'Beyoncé'),
    _track('Separate Ways', 'Journey'),
    _track('Love Yourz', 'J. Cole', '2014 Forest Hills Drive'),
    _track('Woo', 'Rihanna', 'ANTI'),
    _track('Can\'t Stop', 'Red Hot Chili Peppers'),
    _track('What\'s Going On', 'Marvin Gaye'),
  ]);

  List<String> titles(String query) =>
      index.search(query).map((t) => t.title).toList();

  test('finds a title typed with ordinary spelling', () {
    expect(titles('I Bet you won\'t').first, 'I bet U won\'t');
    expect(titles('i bet you wont').first, 'I bet U won\'t');
    expect(titles('I BET U WONT').first, 'I bet U won\'t');
  });

  test('matches while the title is still being typed', () {
    expect(titles('i bet yo').first, 'I bet U won\'t');
    expect(titles('sep wa'), ['Separate Ways']);
    expect(titles('wo'), contains('Woo'));
  });

  test('treats and/&, dropped g and accents as the same', () {
    expect(titles('me and you').first, 'Me & U');
    expect(titles('nothing on you').first, 'Nothin\' on You');
    expect(titles('deja vu beyonce'), ['Déjà Vu']);
  });

  test('matches run-together and punctuated artist names', () {
    expect(titles('acdc'), ['Back in Black']);
    expect(titles('ac dc back'), ['Back in Black']);
    expect(titles('blink182'), ['All the Small Things']);
    expect(titles('j cole'), ['Love Yourz']);
  });

  test('forgives one typo in a longer word', () {
    expect(titles('seperate ways'), ['Separate Ways']);
    expect(titles('rihana'), ['Woo']);
  });

  test('titles that read like questions are still plain searches', () {
    expect(titles('cant stop'), ['Can\'t Stop']);
    expect(titles('whats going on'), ['What\'s Going On']);
  });

  test('ranks the exact title above longer titles containing the word', () {
    expect(titles('bet').first, 'Bet');
    expect(titles('bet'), contains('I bet U won\'t'));
  });

  test('requires every typed word and returns nothing for no match', () {
    expect(titles('bet journey'), isEmpty);
    expect(titles('zzzz'), isEmpty);
    expect(titles('   '), isEmpty);
  });

  test('stays fast on a large library', () {
    final big = MusicSearchIndex([
      for (var i = 0; i < 20000; i++)
        _track('Song number $i about things', 'Artist ${i % 500}', 'Album $i'),
      _track('I bet U won\'t', 'Level'),
    ]);
    final watch = Stopwatch()..start();
    final found = big.search('i bet you wont');
    watch.stop();
    expect(found.first.title, 'I bet U won\'t');
    expect(watch.elapsedMilliseconds, lessThan(400));
  });
}
