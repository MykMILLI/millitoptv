import 'music_service.dart';

/// Instant keyword search over the music library that is already on the
/// device. It forgives how people actually type song names: "I Bet you
/// won't" finds "I bet U won't", "nothing" finds "Nothin'", "and" finds "&",
/// and small typos still match.
class MusicSearch {
  MusicSearch._();

  /// Spellings treated as the same word. The first entry is the stored form.
  static const List<List<String>> _wordGroups = [
    ['u', 'you', 'ya', 'yu'],
    ['ur', 'your', 'youre', 'yo'],
    ['r', 'are'],
    ['2', 'to', 'too', 'two', 'tu'],
    ['4', 'for', 'four', 'fo'],
    ['and', 'n', 'nd'],
    ['the', 'da', 'tha'],
    ['luv', 'love'],
    ['b', 'be'],
    ['c', 'see'],
    ['y', 'why'],
    ['1', 'one'],
    ['ok', 'okay'],
    ['cuz', 'because', 'cause', 'coz', 'cos'],
    ['wit', 'with'],
    ['wat', 'what', 'wut'],
    ['dis', 'this'],
    ['dat', 'that'],
    ['dem', 'them'],
    ['dey', 'they'],
    ['gonna', 'gunna'],
    ['wanna', 'wana'],
    ['thru', 'through'],
    ['tho', 'though'],
    ['nite', 'night'],
    ['lite', 'light'],
    ['boyz', 'boys'],
    ['girlz', 'girls'],
    ['ft', 'feat', 'featuring'],
    ['pt', 'part'],
    ['vs', 'versus'],
  ];

  static final Map<String, String> _canonical = {
    for (final group in _wordGroups)
      for (final word in group) word: group.first,
  };

  static final Map<String, List<String>> _variants = {
    for (final group in _wordGroups) group.first: group,
  };

  static const Map<String, String> _plainLetters = {
    'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ā': 'a',
    'ç': 'c', 'ć': 'c', 'č': 'c',
    'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ē': 'e', 'ę': 'e',
    'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ī': 'i',
    'ñ': 'n', 'ń': 'n',
    'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o', 'ō': 'o',
    'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ū': 'u',
    'ý': 'y', 'ÿ': 'y',
    'ß': 'ss', 'æ': 'ae', 'œ': 'oe', 'ł': 'l', 'š': 's', 'ž': 'z',
  };

  static final RegExp _apostrophes = RegExp("['’‘`´]");
  static final RegExp _bangInWord = RegExp(r'(?<=[a-z])!(?=[a-z])');
  static final RegExp _notWord = RegExp(r'[^a-z0-9]+');

  /// Lowercase words with accents, apostrophes and punctuation removed.
  static List<String> words(String text) {
    final buffer = StringBuffer();
    for (final rune in text.toLowerCase().runes) {
      final char = String.fromCharCode(rune);
      buffer.write(_plainLetters[char] ?? char);
    }
    final plain = buffer
        .toString()
        .replaceAll(_apostrophes, '')
        .replaceAll('&', ' and ')
        .replaceAll('+', ' and ')
        .replaceAll(r'$', 's')
        .replaceAll(_bangInWord, 'i')
        .replaceAll(_notWord, ' ')
        .trim();
    if (plain.isEmpty) {
      return const [];
    }
    return plain.split(' ');
  }

  /// The stored form of one word: shared spellings collapse to one, and a
  /// dropped "g" ("nothin") matches the full word ("nothing").
  static String canonicalWord(String word) {
    final known = _canonical[word];
    if (known != null) {
      return known;
    }
    if (word.length > 4 && word.endsWith('ing')) {
      return word.substring(0, word.length - 1);
    }
    return word;
  }

  /// Canonical words of [text], in order.
  static List<String> tokens(String text) =>
      words(text).map(canonicalWord).toList();

  /// Whether a word still being typed could become [token].
  static bool _couldBecome(String typed, String token) {
    if (token.startsWith(typed)) {
      return true;
    }
    final variants = _variants[token];
    if (variants == null) {
      return false;
    }
    for (final variant in variants) {
      if (variant.startsWith(typed)) {
        return true;
      }
    }
    return false;
  }

  static int _allowedTypos(int length) => length >= 8 ? 2 : (length >= 4 ? 1 : 0);

  /// Edit distance (a swap of neighbours counts as one), or [limit] + 1 when
  /// it is greater than [limit].
  static int editDistance(String a, String b, int limit) {
    if ((a.length - b.length).abs() > limit) {
      return limit + 1;
    }
    var previous2 = List<int>.filled(b.length + 1, 0);
    var previous = List<int>.generate(b.length + 1, (i) => i);
    var current = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      current[0] = i;
      var rowBest = current[0];
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        var value = previous[j] + 1;
        if (current[j - 1] + 1 < value) value = current[j - 1] + 1;
        if (previous[j - 1] + cost < value) value = previous[j - 1] + cost;
        if (i > 1 &&
            j > 1 &&
            a.codeUnitAt(i - 1) == b.codeUnitAt(j - 2) &&
            a.codeUnitAt(i - 2) == b.codeUnitAt(j - 1) &&
            previous2[j - 2] + 1 < value) {
          value = previous2[j - 2] + 1;
        }
        current[j] = value;
        if (value < rowBest) rowBest = value;
      }
      if (rowBest > limit) {
        return limit + 1;
      }
      final spare = previous2;
      previous2 = previous;
      previous = current;
      current = spare;
    }
    return previous[b.length];
  }

  /// How well one typed word fits one stored word: 3 exact, 2 the start of
  /// it, 1 a near miss, 0 no match.
  static int _wordFit(String typed, String canonicalTyped, String token) {
    if (token == canonicalTyped) {
      return 3;
    }
    if (_couldBecome(typed, token) || token.startsWith(canonicalTyped)) {
      return 2;
    }
    final typos = _allowedTypos(canonicalTyped.length);
    if (typos > 0 &&
        token.isNotEmpty &&
        token.codeUnitAt(0) == canonicalTyped.codeUnitAt(0) &&
        editDistance(canonicalTyped, token, typos) <= typos) {
      return 1;
    }
    return 0;
  }
}

class _IndexedTrack {
  _IndexedTrack(this.track, this.order)
    : title = MusicSearch.tokens(track.title),
      artist = MusicSearch.tokens(track.artist),
      album = MusicSearch.tokens(track.album) {
    titleText = title.join(' ');
    squashed = '${artist.join()}${title.join()}';
    squashedTitle = title.join();
  }

  final MusicTrack track;
  final int order;
  final List<String> title;
  final List<String> artist;
  final List<String> album;
  late final String titleText;
  late final String squashed;
  late final String squashedTitle;
}

/// A searchable copy of a track list. Building it is the only costly step, so
/// build once per library load and reuse it for every keystroke.
class MusicSearchIndex {
  MusicSearchIndex(List<MusicTrack> tracks)
    : _entries = [
        for (var i = 0; i < tracks.length; i++) _IndexedTrack(tracks[i], i),
      ];

  static final MusicSearchIndex empty = MusicSearchIndex(const []);

  final List<_IndexedTrack> _entries;

  int get length => _entries.length;

  /// Best matches first. Every typed word must match the title, artist or
  /// album; run-together names ("acdc", "blink182") match too.
  List<MusicTrack> search(String query, {int limit = 40}) {
    final typed = MusicSearch.words(query);
    if (typed.isEmpty || limit <= 0) {
      return const [];
    }
    final canonical = typed.map(MusicSearch.canonicalWord).toList();
    final phrase = canonical.join(' ');
    final squashedQuery = canonical.join();
    final scored = <(int, _IndexedTrack)>[];
    for (final entry in _entries) {
      final score = _score(entry, typed, canonical, phrase, squashedQuery);
      if (score > 0) {
        scored.add((score, entry));
      }
    }
    scored.sort((a, b) {
      final byScore = b.$1.compareTo(a.$1);
      if (byScore != 0) return byScore;
      final byLength = a.$2.title.length.compareTo(b.$2.title.length);
      if (byLength != 0) return byLength;
      return a.$2.order.compareTo(b.$2.order);
    });
    return [for (final item in scored.take(limit)) item.$2.track];
  }

  static int _score(
    _IndexedTrack entry,
    List<String> typed,
    List<String> canonical,
    String phrase,
    String squashedQuery,
  ) {
    var total = 0;
    var inTitle = 0;
    var matchedAll = true;
    for (var i = 0; i < typed.length; i++) {
      var best = 0;
      var bestInTitle = false;
      for (final token in entry.title) {
        final fit = MusicSearch._wordFit(typed[i], canonical[i], token) * 3;
        if (fit > best) {
          best = fit;
          bestInTitle = true;
        }
      }
      for (final token in entry.artist) {
        final fit = MusicSearch._wordFit(typed[i], canonical[i], token) * 2;
        if (fit > best) {
          best = fit;
          bestInTitle = false;
        }
      }
      for (final token in entry.album) {
        final fit = MusicSearch._wordFit(typed[i], canonical[i], token);
        if (fit > best) {
          best = fit;
          bestInTitle = false;
        }
      }
      if (best == 0) {
        matchedAll = false;
        break;
      }
      total += best;
      if (bestInTitle) inTitle++;
    }
    if (!matchedAll) {
      // "acdc" for "AC/DC", "blink182" for "blink-182".
      if (squashedQuery.length >= 3 &&
          entry.squashedTitle.contains(squashedQuery)) {
        return 6;
      }
      if (squashedQuery.length >= 3 && entry.squashed.contains(squashedQuery)) {
        return 4;
      }
      return 0;
    }
    if (entry.titleText == phrase) {
      total += 100;
    } else if (entry.titleText.startsWith(phrase)) {
      total += 40;
    } else if (entry.titleText.contains(phrase)) {
      total += 20;
    }
    if (inTitle == typed.length) {
      total += 10;
    }
    return total;
  }
}
