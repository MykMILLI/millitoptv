import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show compute;

import 'package:crypto/crypto.dart';

import '../services/adult_content.dart';
import '../services/live_tv_playlist.dart';
import '../services/media_title_parser.dart';

/// Highest rating the shared Kids profile may show. Ordered low to high.
enum KidsRating {
  tvY('TV-Y', 0),
  tvY7('TV-Y7', 1),
  g('G', 2),
  pg('PG', 3);

  const KidsRating(this.label, this.level);
  final String label;
  final int level;
}

/// Where the "Pick for us" button draws from.
enum KidsAutoSource {
  favorites('Favorites'),
  fresh('New'),
  all('All');

  const KidsAutoSource(this.label);
  final String label;
}

/// A title the Kids profile can show, tied to the source it came from.
/// Facts about a catalog item that never change, worked out once: titles are
/// cleaned and matched with regular expressions, which adds up over tens of
/// thousands of items.
class _Derived {
  _Derived(String raw, int? providedYear)
    : title = kidsDisplayTitle(raw),
      year = providedYear ?? _yearIn(raw);

  final String title;
  final int? year;

  static int? _yearIn(String raw) {
    final match = RegExp(r'\(((?:19|20)\d{2})\)').firstMatch(raw);
    return match == null ? null : int.parse(match.group(1)!);
  }
}

final Expando<_Derived> _derivedByItem = Expando<_Derived>('kidsDerived');

_Derived _derive(LiveTvMediaItem item) =>
    _derivedByItem[item] ??= _Derived(item.title, item.year);

class KidsTitle {
  KidsTitle({
    required this.sourceId,
    required this.item,
    this.level,
    this.posterUrl,
    this.checked = false,
  });

  final String sourceId;
  final LiveTvMediaItem item;

  /// Age-rating level (see [KidsRules.ratingLevel]) learned from TMDB.
  final int? level;

  /// Poster found for titles the provider sent none for.
  final String? posterUrl;

  /// True once TMDB was asked about this title (whether or not it knew it).
  final bool checked;

  KidsTitle withMeta({int? level, String? posterUrl, bool checked = false}) =>
      KidsTitle(
        sourceId: sourceId,
        item: item,
        level: level ?? this.level,
        posterUrl: posterUrl ?? this.posterUrl,
        checked: checked || this.checked,
      );

  String get id => item.id;

  /// The title as shown to children: provider prefixes ("4K-D+ - "), years and
  /// quality tags removed.
  String get title => _derive(item).title;
  String get rawTitle => item.title;

  /// The best poster known.
  String? get poster {
    final own = item.posterUrl?.trim() ?? '';
    if (own.isNotEmpty) return own;
    final found = posterUrl?.trim() ?? '';
    return found.isEmpty ? null : found;
  }

  int? get year => _derive(item).year;
  bool get isSeries => item.series;
  String get mediaType => item.series ? 'series' : 'movie';
  String get key => '$sourceId|$mediaType|$id';
}

final RegExp _providerPrefix = RegExp(
  r'^\s*(?=[^\s]*[A-Z])(?=[^\s]*[0-9+])[A-Z0-9+]{1,5}(?:-[A-Z0-9+]{1,5})*\s+[-:|]\s+',
);

/// "4K-D+ - Diary of a Wimpy Kid (2021)" becomes "Diary of a Wimpy Kid".
String kidsDisplayTitle(String raw) {
  final stripped = raw.replaceFirst(_providerPrefix, '');
  final cleaned = normalizeLiveTvMetadataTitle(stripped);
  if (cleaned.isNotEmpty) return cleaned;
  final fallback = stripped.trim();
  return fallback.isEmpty ? raw.trim() : fallback;
}

/// Ratings and kid-friendly tags found in a title's category and genres.
///
/// The catalog (Jellyfin, Xtream, M3U) has no dedicated rating field, so the
/// rating is read from the category / genre labels when a provider writes one
/// there ("Movies | TV-Y7", "G", "PG").
class KidsRules {
  const KidsRules._();

  static final RegExp _ratingToken = RegExp(
    r'(^|[\s|\[(:/,-])'
    r'(TV-?Y7(?:-FV)?|TV-?Y|TV-?G|TV-?PG|TV-?14|TV-?MA|NC-17|PG-13|PG|G|R)'
    r'($|[\s|\])/:,-])',
  );

  static final RegExp _kidsLabel = RegExp(
    r'(^|[^a-z])(kids?|children|childrens|family|animat\w*|cartoons?|'
    r'toddler|preschool|disney|pixar|nick(elodeon)?( jr)?|pbs kids|'
    r'cartoon network)([^a-z]|$)',
    caseSensitive: false,
  );

  static final Expando<_Labels> _labelCache = Expando<_Labels>('kidsLabels');

  static _Labels _labelsOf(LiveTvMediaItem item) =>
      _labelCache[item] ??= _Labels.of(item);

  /// 0 = TV-Y ... 5 = R / TV-MA / NC-17, or null when no rating is written.
  static int? ratingLevel(LiveTvMediaItem item) => _labelsOf(item).level;

  static int? _computeLevel(LiveTvMediaItem item) {
    int? worst;
    for (final label in [item.group, ...item.genres]) {
      final text = label?.trim() ?? '';
      if (text.isEmpty) continue;
      for (final match in _ratingToken.allMatches(text)) {
        final level = _levelOf(match.group(2)!);
        if (level != null && (worst == null || level > worst)) worst = level;
      }
    }
    return worst;
  }

  /// Level for a certification such as "PG", "TV-Y7" or "R"; null when it is
  /// not a rating ("NR", empty).
  static int? levelOfCertification(String value) => _levelOf(value.trim());

  static int? _levelOf(String raw) {
    final token = raw.replaceAll('-', '').toUpperCase();
    if (token == 'TVY') return 0;
    if (token.startsWith('TVY7')) return 1;
    if (token == 'G' || token == 'TVG') return 2;
    if (token == 'PG' || token == 'TVPG') return 3;
    if (token == 'PG13' || token == 'TV14') return 4;
    if (token == 'R' || token == 'TVMA' || token == 'NC17') return 5;
    return null;
  }

  static bool isKidsTagged(LiveTvMediaItem item) => _labelsOf(item).tagged;

  static bool _computeTagged(LiveTvMediaItem item, int? level) {
    if (level != null && level <= 1) return true;
    return [item.group, ...item.genres].any(
      (label) => label != null && _kidsLabel.hasMatch(label),
    );
  }

  /// True when a title may appear in the Kids profile under [config].
  ///
  /// [knownLevel] is a rating learned elsewhere (TMDB). With
  /// [requireVerified], a title whose rating is still unknown is held back.
  static bool allows(
    LiveTvMediaItem item,
    KidsConfig config, {
    int? knownLevel,
    bool requireVerified = false,
  }) {
    final labels = _labelsOf(item);
    if (labels.adult) return false;
    final level = knownLevel ?? labels.level;
    if (level != null && level > config.maxRating.level) return false;
    if (requireVerified && level == null) return false;
    if (config.hideUntagged || config.familyOnly) {
      // A written rating at or under the cap counts as "tagged for kids" for
      // TV-Y / TV-Y7 / G; otherwise a kids / family / animation label is
      // needed.
      final ratedForKids = level != null && level <= 2;
      if (!ratedForKids && !labels.tagged) return false;
    }
    return true;
  }
}

class _Labels {
  _Labels._(this.adult, this.level, this.tagged);

  factory _Labels.of(LiveTvMediaItem item) {
    final level = KidsRules._computeLevel(item);
    return _Labels._(
      AdultContent.isAdult(item),
      level,
      KidsRules._computeTagged(item, level),
    );
  }

  final bool adult;
  final int? level;
  final bool tagged;
}

/// Input for [kidsPrefilter].
class KidsPrefilterJob {
  const KidsPrefilterJob(this.items, this.config);

  final List<LiveTvMediaItem> items;
  final KidsConfig config;
}

/// Indices of the catalog items that pass the label rules (not adult, rating
/// label under the cap, kid tags). A catalog can hold tens of thousands of
/// items, so this runs away from the screen's thread, see [kidsPrefilterAsync].
List<int> kidsPrefilter(KidsPrefilterJob job) => [
  for (var i = 0; i < job.items.length; i++)
    if (KidsRules.allows(job.items[i], job.config)) i,
];

/// Most titles the Kids profile works with at once.
const int kidsMaxTitles = 3000;

/// Most titles a parent can allow as exceptions to the age rules.
const int kidsMaxExceptions = 300;

Future<List<int>> kidsPrefilterAsync(
  List<LiveTvMediaItem> items,
  KidsConfig config,
) async {
  final keep = items.length < 400
      ? kidsPrefilter(KidsPrefilterJob(items, config))
      : await compute(kidsPrefilter, KidsPrefilterJob(items, config));
  return keep.length > kidsMaxTitles ? keep.sublist(0, kidsMaxTitles) : keep;
}

/// Parent-controlled settings of the shared Kids profile.
class KidsConfig {
  const KidsConfig({
    this.names = const ['Avery', 'Harley'],
    this.maxRating = KidsRating.g,
    this.familyOnly = true,
    this.hideUntagged = true,
    this.showMovies = true,
    this.showShows = true,
    this.showLiveTv = false,
    this.showYoutube = false,
    this.showPodcasts = false,
    this.showAccount = false,
    this.alternate = true,
    this.firstPicker = 1,
    this.autoSource = KidsAutoSource.favorites,
    this.askParentAfter = true,
    this.pinToLeave = true,
    this.hideAfterBedtime = false,
    this.pinHash = '',
    this.pinSalt = '',
    this.ownSources = false,
    this.exceptions = const {},
  });

  /// Bedtime window used by [hideAfterBedtime]: 8 PM until 6 AM.
  static const int bedtimeStartHour = 20;
  static const int bedtimeEndHour = 6;

  final List<String> names;
  final KidsRating maxRating;
  final bool familyOnly;
  final bool hideUntagged;
  final bool showMovies;
  final bool showShows;
  final bool showLiveTv;
  final bool showYoutube;
  final bool showPodcasts;
  final bool showAccount;
  final bool alternate;
  final int firstPicker;
  final KidsAutoSource autoSource;
  final bool askParentAfter;
  final bool pinToLeave;
  final bool hideAfterBedtime;
  final String pinHash;
  final String pinSalt;

  /// The Kids profile uses sources a parent added for it, not a copy of a
  /// grown-up profile's (which would share that provider login).
  final bool ownSources;

  /// Titles a parent allowed although the age rules block them: key -> name.
  final Map<String, String> exceptions;

  bool get hasPin => pinHash.isNotEmpty;

  String get title => names.join(' & ');

  KidsConfig copyWith({
    List<String>? names,
    KidsRating? maxRating,
    bool? familyOnly,
    bool? hideUntagged,
    bool? showMovies,
    bool? showShows,
    bool? showLiveTv,
    bool? showYoutube,
    bool? showPodcasts,
    bool? showAccount,
    bool? alternate,
    int? firstPicker,
    KidsAutoSource? autoSource,
    bool? askParentAfter,
    bool? pinToLeave,
    bool? hideAfterBedtime,
    String? pinHash,
    String? pinSalt,
    bool? ownSources,
    Map<String, String>? exceptions,
  }) {
    return KidsConfig(
      names: names ?? this.names,
      maxRating: maxRating ?? this.maxRating,
      familyOnly: familyOnly ?? this.familyOnly,
      hideUntagged: hideUntagged ?? this.hideUntagged,
      showMovies: showMovies ?? this.showMovies,
      showShows: showShows ?? this.showShows,
      showLiveTv: showLiveTv ?? this.showLiveTv,
      showYoutube: showYoutube ?? this.showYoutube,
      showPodcasts: showPodcasts ?? this.showPodcasts,
      showAccount: showAccount ?? this.showAccount,
      alternate: alternate ?? this.alternate,
      firstPicker: firstPicker ?? this.firstPicker,
      autoSource: autoSource ?? this.autoSource,
      askParentAfter: askParentAfter ?? this.askParentAfter,
      pinToLeave: pinToLeave ?? this.pinToLeave,
      hideAfterBedtime: hideAfterBedtime ?? this.hideAfterBedtime,
      pinHash: pinHash ?? this.pinHash,
      pinSalt: pinSalt ?? this.pinSalt,
      ownSources: ownSources ?? this.ownSources,
      exceptions: exceptions ?? this.exceptions,
    );
  }

  Map<String, dynamic> toJson() => {
    'names': names,
    'maxRating': maxRating.name,
    'familyOnly': familyOnly,
    'hideUntagged': hideUntagged,
    'showMovies': showMovies,
    'showShows': showShows,
    'showLiveTv': showLiveTv,
    'showYoutube': showYoutube,
    'showPodcasts': showPodcasts,
    'showAccount': showAccount,
    'alternate': alternate,
    'firstPicker': firstPicker,
    'autoSource': autoSource.name,
    'askParentAfter': askParentAfter,
    'pinToLeave': pinToLeave,
    'hideAfterBedtime': hideAfterBedtime,
    'pinHash': pinHash,
    'pinSalt': pinSalt,
    'ownSources': ownSources,
    'exceptions': [
      for (final e in exceptions.entries) {'k': e.key, 't': e.value},
    ],
  };

  factory KidsConfig.fromJson(Object? raw) {
    if (raw is! Map) return const KidsConfig();
    const d = KidsConfig();
    bool flag(String key, bool fallback) =>
        raw[key] is bool ? raw[key] as bool : fallback;
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) {
      for (final value in values) {
        if (value.name == name) return value;
      }
      return fallback;
    }

    final rawNames = raw['names'];
    final names = rawNames is List
        ? [for (final n in rawNames) n.toString().trim()]
              .where((n) => n.isNotEmpty)
              .toList()
        : <String>[];
    return KidsConfig(
      names: names.length == 2 ? names : d.names,
      maxRating: pick(KidsRating.values, raw['maxRating'], d.maxRating),
      familyOnly: flag('familyOnly', d.familyOnly),
      hideUntagged: flag('hideUntagged', d.hideUntagged),
      showMovies: flag('showMovies', d.showMovies),
      showShows: flag('showShows', d.showShows),
      showLiveTv: flag('showLiveTv', d.showLiveTv),
      showYoutube: flag('showYoutube', d.showYoutube),
      showPodcasts: flag('showPodcasts', d.showPodcasts),
      showAccount: flag('showAccount', d.showAccount),
      alternate: flag('alternate', d.alternate),
      firstPicker: raw['firstPicker'] == 0 ? 0 : 1,
      autoSource: pick(KidsAutoSource.values, raw['autoSource'], d.autoSource),
      askParentAfter: flag('askParentAfter', d.askParentAfter),
      pinToLeave: flag('pinToLeave', d.pinToLeave),
      hideAfterBedtime: flag('hideAfterBedtime', d.hideAfterBedtime),
      pinHash: raw['pinHash']?.toString() ?? '',
      pinSalt: raw['pinSalt']?.toString() ?? '',
      ownSources: flag('ownSources', d.ownSources),
      exceptions: _exceptionsOf(raw['exceptions']),
    );
  }

  static Map<String, String> _exceptionsOf(Object? raw) {
    final out = <String, String>{};
    if (raw is! List) return out;
    for (final entry in raw) {
      if (entry is! Map) continue;
      final key = entry['k']?.toString() ?? '';
      if (key.isEmpty || out.length >= kidsMaxExceptions) continue;
      out[key] = entry['t']?.toString() ?? key;
    }
    return out;
  }

  /// True from 8 PM until 6 AM.
  static bool isBedtime(DateTime now) =>
      now.hour >= bedtimeStartHour || now.hour < bedtimeEndHour;
}

/// Salted PIN hashing. A PIN is 4 to 8 digits.
class KidsPin {
  const KidsPin._();

  static bool isValid(String pin) => RegExp(r'^\d{4,8}$').hasMatch(pin);

  static String newSalt([Random? random]) {
    final r = random ?? Random.secure();
    return base64Url.encode([for (var i = 0; i < 12; i++) r.nextInt(256)]);
  }

  static String hash(String pin, String salt) =>
      sha256.convert(utf8.encode('$salt:$pin')).toString();

  static KidsConfig set(KidsConfig config, String pin, [Random? random]) {
    final salt = newSalt(random);
    return config.copyWith(pinSalt: salt, pinHash: hash(pin, salt));
  }

  static bool matches(KidsConfig config, String pin) =>
      config.hasPin && hash(pin, config.pinSalt) == config.pinHash;
}

class KidsPick {
  const KidsPick({
    required this.who,
    required this.title,
    required this.mediaType,
    required this.at,
  });

  final String who;
  final String title;
  final String mediaType;
  final DateTime at;

  Map<String, dynamic> toJson() => {
    'who': who,
    'title': title,
    'mediaType': mediaType,
    'at': at.toIso8601String(),
  };

  static KidsPick? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final who = raw['who']?.toString() ?? '';
    final title = raw['title']?.toString() ?? '';
    final at = DateTime.tryParse(raw['at']?.toString() ?? '');
    if (who.isEmpty || title.isEmpty || at == null) return null;
    return KidsPick(
      who: who,
      title: title,
      mediaType: raw['mediaType']?.toString() ?? 'movie',
      at: at,
    );
  }
}

/// Whose turn it is to pick, and the history of picks (newest first).
class KidsTurn {
  const KidsTurn({
    required this.names,
    required this.current,
    this.picks = const [],
  });

  static const int maxPicks = 20;

  final List<String> names;
  final int current;
  final List<KidsPick> picks;

  factory KidsTurn.start(KidsConfig config) =>
      KidsTurn(names: config.names, current: config.firstPicker);

  String get currentName => names[current];
  String get nextName => names[1 - current];

  /// What the other child picked most recently, for "Avery picked last time".
  KidsPick? get lastPickByOther {
    for (final pick in picks) {
      if (pick.who != currentName) return pick;
    }
    return null;
  }

  /// "Avery 2, Harley 2" over the last four picks.
  String get lastFourSummary {
    final recent = picks.take(4).toList();
    if (recent.isEmpty) return 'No picks yet';
    return names
        .map((n) => '$n ${recent.where((p) => p.who == n).length}')
        .join(', ');
  }

  KidsTurn swap() => KidsTurn(names: names, current: 1 - current, picks: picks);

  /// Records what the current child picked. With [alternate] the turn flips to
  /// the other child.
  KidsTurn recordPick(
    KidsTitle title, {
    required bool alternate,
    required DateTime now,
  }) {
    final pick = KidsPick(
      who: currentName,
      title: title.title,
      mediaType: title.mediaType,
      at: now,
    );
    return KidsTurn(
      names: names,
      current: alternate ? 1 - current : current,
      picks: [pick, ...picks].take(maxPicks).toList(),
    );
  }

  /// Re-labels the turn when parents rename the children, keeping position.
  KidsTurn withNames(List<String> next) =>
      KidsTurn(names: next, current: current, picks: picks);

  Map<String, dynamic> toJson() => {
    'names': names,
    'current': current,
    'picks': [for (final p in picks) p.toJson()],
  };

  factory KidsTurn.fromJson(Object? raw, KidsConfig config) {
    if (raw is! Map) return KidsTurn.start(config);
    final picks = [
      for (final entry in (raw['picks'] as List? ?? const []))
        ?KidsPick.fromJson(entry),
    ];
    return KidsTurn(
      names: config.names,
      current: raw['current'] == 0 ? 0 : 1,
      picks: picks,
    );
  }
}

/// Picks titles for the Kids profile.
class KidsPicker {
  const KidsPicker._();

  /// Keeps only titles allowed by [config] and the Movies / Shows toggles.
  static List<KidsTitle> allowed(
    Iterable<KidsTitle> all,
    KidsConfig config, {
    bool requireVerified = false,
  }) {
    return [
      for (final title in all)
        if ((title.isSeries ? config.showShows : config.showMovies) &&
            (excepted(config, title) ||
                KidsRules.allows(
                  title.item,
                  config,
                  knownLevel: title.level,
                  requireVerified: requireVerified && !title.checked,
                )))
          title,
    ];
  }

  /// A title a parent allowed on purpose. Adult material is never allowed,
  /// whatever a parent chose.
  static bool excepted(KidsConfig config, KidsTitle title) =>
      config.exceptions.containsKey(title.key) &&
      !AdultContent.isAdult(title.item);

  /// True for adult material, which the parent search never shows.
  static bool isAdult(KidsTitle title) => AdultContent.isAdult(title.item);

  /// The pool "Pick for us" draws from.
  static List<KidsTitle> pool(
    List<KidsTitle> allowed,
    KidsAutoSource source, {
    Set<String> favoriteKeys = const {},
    int freshCount = 30,
  }) {
    switch (source) {
      case KidsAutoSource.all:
        return allowed;
      case KidsAutoSource.favorites:
        final fav = [
          for (final t in allowed)
            if (favoriteKeys.contains(t.key)) t,
        ];
        // No favorites yet: fall back to everything allowed instead of a
        // button that does nothing.
        return fav.isEmpty ? allowed : fav;
      case KidsAutoSource.fresh:
        final dated = [
          for (final t in allowed)
            if (t.item.addedAt != null) t,
        ]..sort((a, b) => b.item.addedAt!.compareTo(a.item.addedAt!));
        if (dated.isEmpty) return allowed;
        return dated.take(freshCount).toList();
    }
  }

  /// Up to [count] different titles in random order for "Shuffle all",
  /// leaving out what was picked recently when there is enough else.
  static List<KidsTitle> shuffled(
    List<KidsTitle> pool,
    List<KidsPick> recent,
    Random random, {
    int count = 10,
  }) {
    final recentNames = {for (final p in recent.take(6)) p.title};
    final fresh = [
      for (final t in pool)
        if (!recentNames.contains(t.title)) t,
    ];
    final source = List<KidsTitle>.of(fresh.length >= count ? fresh : pool)
      ..shuffle(random);
    final seen = <String>{};
    final out = <KidsTitle>[];
    for (final t in source) {
      if (!seen.add(t.title)) continue;
      out.add(t);
      if (out.length >= count) break;
    }
    return out;
  }

  /// A random title that avoids the last few picks when there is a choice.
  static KidsTitle? choose(
    List<KidsTitle> pool,
    List<KidsPick> recent,
    Random random,
  ) {
    if (pool.isEmpty) return null;
    final avoid = recent.take(4).map((p) => p.title).toSet();
    final fresh = [
      for (final t in pool)
        if (!avoid.contains(t.title)) t,
    ];
    final from = fresh.isEmpty ? pool : fresh;
    return from[random.nextInt(from.length)];
  }
}

/// "Ask a parent after a movie or 2 episodes".
class KidsWatchBreak {
  const KidsWatchBreak({this.episodes = 0});

  static const int episodeLimit = 2;

  final int episodes;

  /// Counts one finished viewing. Returns the new state and whether a parent
  /// should be asked now.
  (KidsWatchBreak, bool) finished({required bool isSeries}) {
    if (!isSeries) return (const KidsWatchBreak(), true);
    final next = episodes + 1;
    if (next >= episodeLimit) return (const KidsWatchBreak(), true);
    return (KidsWatchBreak(episodes: next), false);
  }
}

/// A title waiting in the "Up next" queue, and which child chose it.
class KidsQueueEntry {
  const KidsQueueEntry(this.title, this.who);

  final KidsTitle title;
  final String who;
}

/// What plays after the current movie or episode: both children can add
/// titles and they play one after the other.
class KidsQueue {
  const KidsQueue([this.entries = const []]);

  static const int maxEntries = 30;

  final List<KidsQueueEntry> entries;

  bool get isEmpty => entries.isEmpty;
  int get length => entries.length;

  bool contains(KidsTitle title) =>
      entries.any((e) => e.title.key == title.key);

  /// Adds [title] to the end, or to the front with [next]. A title already in
  /// the queue moves instead of appearing twice.
  KidsQueue add(KidsTitle title, String who, {bool next = false}) {
    final rest = [
      for (final e in entries)
        if (e.title.key != title.key) e,
    ];
    final entry = KidsQueueEntry(title, who);
    final list = next ? [entry, ...rest] : [...rest, entry];
    return KidsQueue(list.take(maxEntries).toList());
  }

  KidsQueue removeAt(int index) {
    if (index < 0 || index >= entries.length) return this;
    return KidsQueue([
      for (var i = 0; i < entries.length; i++)
        if (i != index) entries[i],
    ]);
  }

  KidsQueue clear() => const KidsQueue();

  /// The entry that plays next and the queue without it.
  (KidsQueueEntry?, KidsQueue) takeNext() {
    if (entries.isEmpty) return (null, this);
    return (entries.first, KidsQueue(entries.sublist(1)));
  }
}

String _foldForSearch(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Titles matching [query] (every word, anywhere in the name), names that
/// start with it first. [letter] limits the list to names starting with that
/// letter, or with a digit for '#'.
List<KidsTitle> kidsSearch(
  Iterable<KidsTitle> titles,
  String query, {
  String? letter,
}) {
  final q = _foldForSearch(query);
  final tokens = q.isEmpty ? const <String>[] : q.split(' ');
  final starts = <(String, KidsTitle)>[];
  final others = <(String, KidsTitle)>[];
  for (final t in titles) {
    final name = _foldForSearch(t.title);
    if (letter != null && letter.isNotEmpty) {
      final first = name.isEmpty ? '' : name[0];
      final isDigit = RegExp(r'[0-9]').hasMatch(first);
      if (letter == '#' ? !isDigit : first != letter.toLowerCase()) continue;
    }
    if (!tokens.every(name.contains)) continue;
    (q.isNotEmpty && name.startsWith(q) ? starts : others).add((name, t));
  }
  int byName((String, KidsTitle) a, (String, KidsTitle) b) =>
      a.$1.compareTo(b.$1);
  starts.sort(byName);
  others.sort(byName);
  return [for (final e in starts) e.$2, for (final e in others) e.$2];
}
