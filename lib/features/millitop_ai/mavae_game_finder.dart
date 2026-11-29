import 'dart:async';

import '../../services/adult_content.dart';
import '../../services/live_tv_epg.dart';
import '../../services/live_tv_playlist.dart';
import '../../services/live_tv_source.dart';
import 'ai_models.dart';

typedef GameFinderSourcesLoader =
    Future<List<LiveTvSource>> Function(int profileId);
typedef GameFinderChannelsLoader =
    Future<List<LiveTvChannel>> Function(LiveTvSource source);
typedef GameFinderGuideLoader =
    Future<List<LiveTvProgram>> Function(
      LiveTvSource source,
      LiveTvChannel channel,
    );

/// A channel that is (or soon will be) showing the game the user asked about.
class GameHit {
  const GameHit({
    required this.source,
    required this.channel,
    this.program,
    this.eventStart,
    this.eventDated = false,
    this.matchup,
  });

  final LiveTvSource source;
  final LiveTvChannel channel;

  /// The guide entry that mentions the team; null when the team is in the
  /// channel's own name (typical of ESPN+ and other event channels).
  final LiveTvProgram? program;

  /// When the game starts, from the guide or the event channel's name.
  final DateTime? eventStart;

  /// True when [eventStart] includes a real date (guide entry, or a channel
  /// name like "2026-11-29 19:00"); false when only a clock time was named.
  final bool eventDated;

  /// "Raiders at Browns", when it can be read from the title.
  final String? matchup;

  bool liveAt(DateTime at) {
    if (program != null) return program!.contains(at);
    final start = eventStart;
    if (start == null || !eventDated) return false;
    return !at.isBefore(start) &&
        at.isBefore(start.add(const Duration(hours: 3, minutes: 30)));
  }

  AiMediaMatch toMatch(DateTime now) {
    final tvg = channel.tvgId?.trim() ?? '';
    final when = program == null
        ? ''
        : program!.contains(now)
        ? 'On now: '
        : '${MavaeGameFinder.whenLabel(program!.start, now)}: ';
    final eventLabel = program == null && eventStart != null
        ? liveAt(now.toUtc())
              ? 'On now'
              : eventDated
              ? MavaeGameFinder.whenLabel(eventStart!, now)
              : MavaeGameFinder.clockLabel(eventStart!)
        : null;
    return AiMediaMatch(
      sourceId: source.id,
      sourceName: source.name,
      mediaId: tvg.isNotEmpty
          ? 'tvg:$tvg'
          : 'name:${channel.title.toLowerCase()}',
      title: channel.title,
      mediaType: 'channel',
      cachedAt: now,
      posterUrl: channel.logo,
      overview: program != null
          ? '$when${program!.title}'
          : eventLabel != null
          ? '$eventLabel: ${matchup ?? channel.group ?? ''}'
          : channel.group,
    );
  }
}

/// Finds games on the user's own channels by team name: in channel names
/// (ESPN+ style event channels) and in guide titles of sports channels.
class MavaeGameFinder {
  MavaeGameFinder({
    required GameFinderSourcesLoader sources,
    required GameFinderChannelsLoader channels,
    required GameFinderGuideLoader guide,
    DateTime Function()? clock,
  }) : _sources = sources,
       _channels = channels,
       _guide = guide,
       _clock = clock ?? DateTime.now;

  final GameFinderSourcesLoader _sources;
  final GameFinderChannelsLoader _channels;
  final GameFinderGuideLoader _guide;
  final DateTime Function() _clock;

  static const _stopWords = {
    'a', 'an', 'and', 'any', 'are', 'at', 'be', 'can', 'channel', 'channels',
    'could', 'did', 'do', 'does', 'find', 'for', 'from', 'game', 'games',
    'get', 'going', 'how', 'i', 'in', 'is', 'it', 'its', 'live', 'match',
    'matches', 'me', 'my', 'next', 'night', 'now', 'of', 'on', 'play',
    'playing', 'plays', 'please', 'put', 'score', 'show', 'start', 'starts',
    'stream', 'the', 'there', 'this', 'time', 'to', 'today', 'tomorrow',
    'tonight', 'turn', 'up', 'versus', 'vs', 'watch', 'what', 'whats',
    'when', 'where', 'which', 'who', 'will', 'with', 'week', 'weekend',
    'morning', 'afternoon', 'evening', 'monday', 'tuesday', 'wednesday',
    'thursday', 'friday', 'saturday', 'sunday', 'team', 'kickoff', 'tipoff',
    'against', 'than', 'you', 'your', 'was', 'were', 'has', 'have', 'got',
    // Too generic on their own to pick out a channel.
    'state', 'city', 'united', 'university', 'college', 'club', 'sports',
  };

  /// Channels worth checking in the guide when looking for a game.
  static final sportsChannel = RegExp(
    r'sport|espn|\bfox\b|\bfs[12]\b|\bcbs\b|\bnbc\b|\babc\b|\bnfl\b|\bnba\b|'
    r'\bmlb\b|\bnhl\b|\bmls\b|\btnt\b|\btbs\b|\btru ?tv\b|big ten|\bbtn\b|'
    r'\bacc\b|\bsec\b|pac.?12|peacock|paramount|prime|dazn|bein|\btsn\b|'
    r'sky sports|redzone|ppv|bally|\bfanduel\b|marquee|\byes\b|\bmsg\b|nesn|'
    r'golf|tennis|ufc|wwe|ncaa|college',
    caseSensitive: false,
  );

  /// Words that identify the game: team names from the question, plus full
  /// names and nicknames from the online schedule (e.g. "Cleveland Browns"
  /// gives "cleveland browns" and "browns").
  static List<String> termsFrom(
    String query, {
    Iterable<String> teams = const [],
  }) {
    final terms = <String>[];
    void add(String term) {
      final clean = term.trim().toLowerCase();
      if (clean.length >= 3 && !terms.contains(clean)) terms.add(clean);
    }

    for (final team in teams) {
      final name = team.trim();
      if (name.isEmpty) continue;
      add(name);
      final words = name.split(RegExp(r'\s+'));
      final nickname = words.last.toLowerCase();
      if (words.length > 1 &&
          nickname.length >= 4 &&
          !_stopWords.contains(nickname)) {
        add(nickname);
      }
    }
    for (final word in query.toLowerCase().split(RegExp(r"[^a-z0-9&']+"))) {
      final clean = word.replaceAll("'s", '').replaceAll("'", '');
      if (!_stopWords.contains(clean)) add(clean);
    }
    return terms;
  }

  static bool mentions(String text, String term) => RegExp(
    '(^|[^a-z0-9])${RegExp.escape(term)}(\$|[^a-z0-9])',
    caseSensitive: false,
  ).hasMatch(text);

  /// Words that name a sport rather than a team; a keyword search needs the
  /// other words (e.g. "duke") and only prefers these.
  static const sportWords = {
    'basketball', 'football', 'baseball', 'hockey', 'soccer', 'softball',
    'volleyball', 'wrestling', 'ncaa', 'ncaab', 'ncaaf', 'ncaaw', 'nfl', 'nba',
    'wnba', 'mlb', 'nhl', 'mls', 'womens', 'mens', 'women', 'men', 'game',
    'college', 'live',
  };

  static final _matchupPattern = RegExp(
    r"([A-Z][A-Za-z0-9.'&]*(?:\s+[A-Z0-9][A-Za-z0-9.'&]*)*)\s+(?:at|vs\.?|v\.?|@)\s+([A-Z][A-Za-z0-9.'&]*(?:\s+[A-Z0-9][A-Za-z0-9.'&]*)*)",
  );

  /// "Raiders at Browns" from titles like "NFL | SNF 8:20pm Raiders at Browns".
  static String? matchupFrom(String title) {
    final match = _matchupPattern.firstMatch(title);
    if (match == null) return null;
    String clean(String side) => side
        .replaceAll(RegExp(r'^(SNF|MNF|TNF|NFL|NBA|NHL|MLB|NCAA[A-Z]*|ESPN\+?|\d{1,2}(:\d{2})?\s*[AaPp][Mm])\s+'), '')
        .trim();
    final away = clean(match.group(1)!);
    final home = clean(match.group(2)!);
    if (away.isEmpty || home.isEmpty) return null;
    final separator = RegExp(r'\s@\s|\sat\s').hasMatch(match.group(0)!)
        ? 'at'
        : 'vs.';
    return '$away $separator $home';
  }

  /// When an event channel says its game starts: a full date and time
  /// ("2026-11-29 19:00:00", "11/29 7:00pm") or just a clock time ("8:20pm").
  static ({DateTime start, bool dated})? whenFromTitle(
    String title,
    DateTime now,
  ) {
    final local = now.toLocal();
    final iso = RegExp(
      r'(\d{4})-(\d{2})-(\d{2})[ T](\d{1,2}):(\d{2})',
    ).firstMatch(title);
    if (iso != null) {
      return (
        start: DateTime(
          int.parse(iso.group(1)!),
          int.parse(iso.group(2)!),
          int.parse(iso.group(3)!),
          int.parse(iso.group(4)!),
          int.parse(iso.group(5)!),
        ),
        dated: true,
      );
    }
    final clock = RegExp(
      r'\b(\d{1,2})(?::(\d{2}))?\s*([ap])\.?\s?m\b',
      caseSensitive: false,
    ).firstMatch(title);
    final hour12 = clock == null ? null : int.parse(clock.group(1)!);
    final minute = clock?.group(2) == null ? 0 : int.parse(clock!.group(2)!);
    int? hour;
    if (clock != null && hour12! >= 1 && hour12 <= 12) {
      final pm = clock.group(3)!.toLowerCase() == 'p';
      hour = (hour12 % 12) + (pm ? 12 : 0);
    }
    final monthDay = RegExp(r'\b(\d{1,2})/(\d{1,2})\b').firstMatch(title);
    if (monthDay != null && hour != null) {
      final month = int.parse(monthDay.group(1)!);
      final day = int.parse(monthDay.group(2)!);
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
        var year = local.year;
        if (month < local.month - 6) year++;
        return (start: DateTime(year, month, day, hour, minute), dated: true);
      }
    }
    if (hour != null) {
      return (
        start: DateTime(local.year, local.month, local.day, hour, minute),
        dated: false,
      );
    }
    return null;
  }

  /// Major networks first, so a capped guide check still covers them.
  static final _majorNetwork = RegExp(
    r'\b(fox|cbs|nbc|abc|espn2?|espnu|fs1|fs2|tnt|tbs|tru ?tv|btn|big ten|'
    r'acc network|sec network|nfl network|nba tv|nhl network|mlb network|'
    r'peacock|prime)\b',
    caseSensitive: false,
  );

  /// Channel names that look like a sports event, not a show that happens to
  /// share a team's name (e.g. "Meet the Browns").
  static bool looksLikeSport(LiveTvChannel channel) =>
      sportsChannel.hasMatch('${channel.title} ${channel.group ?? ''}') ||
      matchupFrom(channel.title) != null;

  /// "8:15 PM" today, otherwise "Sun 7:00 PM".
  static String whenLabel(DateTime when, DateTime now) {
    final local = when.toLocal();
    final today = now.toLocal();
    final sameDay = local.year == today.year &&
        local.month == today.month &&
        local.day == today.day;
    if (sameDay) return clockLabel(when);
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return '${days[local.weekday - 1]} ${clockLabel(when)}';
  }

  static String clockLabel(DateTime utc) {
    final local = utc.toLocal();
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    return '$hour:$minute ${local.hour < 12 ? 'AM' : 'PM'}';
  }

  /// Finds channels showing the game. With [requireAll] (keyword search),
  /// every non-sport word must appear, e.g. "duke" for "Duke Basketball";
  /// otherwise any team name is enough.
  Future<List<GameHit>> find(
    int profileId,
    String query, {
    Iterable<String> teams = const [],
    int limit = 8,
    int guideChecks = 120,
    bool requireAll = false,
  }) async {
    final terms = termsFrom(query, teams: teams);
    if (terms.isEmpty) return const [];
    final core = terms.where((t) => !sportWords.contains(t)).toList();
    final required = core.isEmpty ? terms : core;
    bool matches(String text) => requireAll
        ? required.every((term) => mentions(text, term))
        : terms.any((term) => mentions(text, term));

    final now = _clock().toUtc();
    final windowStart = now.subtract(const Duration(hours: 4));
    final windowEnd = now.add(const Duration(hours: 18));
    final hits = <GameHit>[];
    final seen = <String>{};
    final guideCandidates = <(LiveTvSource, LiveTvChannel)>[];

    List<LiveTvSource> sources;
    try {
      sources = await _sources(profileId);
    } catch (_) {
      return const [];
    }
    for (final source in sources) {
      if (AdultContent.isAdultLabel(source.name)) continue;
      List<LiveTvChannel> channels;
      try {
        channels = await _channels(source).timeout(const Duration(seconds: 20));
      } catch (_) {
        continue;
      }
      for (final channel in channels) {
        if (AdultContent.isAdultLabel(channel.group) ||
            AdultContent.isAdultTitle(channel.title)) {
          continue;
        }
        if (matches(channel.title) && looksLikeSport(channel)) {
          if (seen.add('${source.id}|${channel.title}')) {
            final when = whenFromTitle(channel.title, now);
            hits.add(
              GameHit(
                source: source,
                channel: channel,
                eventStart: when?.start,
                eventDated: when?.dated ?? false,
                matchup: matchupFrom(channel.title),
              ),
            );
          }
        } else if (source.isXtream &&
            (channel.streamId ?? '').trim().isNotEmpty &&
            sportsChannel.hasMatch('${channel.title} ${channel.group ?? ''}')) {
          guideCandidates.add((source, channel));
        }
      }
    }

    // Major networks (FOX, CBS, ESPN, ...) first so the cap never hides them.
    guideCandidates.sort((a, b) {
      final aMajor = _majorNetwork.hasMatch(a.$2.title) ? 0 : 1;
      final bMajor = _majorNetwork.hasMatch(b.$2.title) ? 0 : 1;
      return aMajor - bMajor;
    });
    final toCheck = guideCandidates.take(guideChecks).toList();
    for (var i = 0; i < toCheck.length; i += 8) {
      final batch = toCheck.skip(i).take(8);
      final results = await Future.wait(
        batch.map((pair) async {
          try {
            final programs = await _guide(
              pair.$1,
              pair.$2,
            ).timeout(const Duration(seconds: 8));
            for (final program in programs) {
              if (program.end.isBefore(windowStart) ||
                  program.start.isAfter(windowEnd) ||
                  program.end.isBefore(now)) {
                continue;
              }
              if (matches(program.title)) {
                return GameHit(
                  source: pair.$1,
                  channel: pair.$2,
                  program: program,
                  eventStart: program.start,
                  eventDated: true,
                  matchup: matchupFrom(program.title),
                );
              }
            }
          } catch (_) {}
          return null;
        }),
      );
      for (final hit in results.whereType<GameHit>()) {
        if (seen.add('${hit.source.id}|${hit.channel.title}')) hits.add(hit);
      }
    }

    hits.sort((a, b) {
      final aLive = a.liveAt(now) ? 0 : 1;
      final bLive = b.liveAt(now) ? 0 : 1;
      if (aLive != bLive) return aLive - bLive;
      final aStart = a.eventStart ?? a.program?.start ?? now;
      final bStart = b.eventStart ?? b.program?.start ?? now;
      return aStart.compareTo(bStart);
    });
    return hits.take(limit).toList();
  }
}
