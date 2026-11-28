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
  });

  final LiveTvSource source;
  final LiveTvChannel channel;

  /// The guide entry that mentions the team; null when the team is in the
  /// channel's own name (typical of ESPN+ and other event channels).
  final LiveTvProgram? program;

  bool liveAt(DateTime at) => program == null || program!.contains(at);

  AiMediaMatch toMatch(DateTime now) {
    final tvg = channel.tvgId?.trim() ?? '';
    final when = program == null
        ? ''
        : program!.contains(now)
        ? 'On now: '
        : '${MavaeGameFinder.clockLabel(program!.start)}: ';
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
      overview: program == null ? channel.group : '$when${program!.title}',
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

  static String clockLabel(DateTime utc) {
    final local = utc.toLocal();
    final hour = local.hour % 12 == 0 ? 12 : local.hour % 12;
    final minute = local.minute.toString().padLeft(2, '0');
    return '$hour:$minute ${local.hour < 12 ? 'AM' : 'PM'}';
  }

  Future<List<GameHit>> find(
    int profileId,
    String query, {
    Iterable<String> teams = const [],
    int limit = 8,
    int guideChecks = 60,
  }) async {
    final terms = termsFrom(query, teams: teams);
    if (terms.isEmpty) return const [];
    bool matches(String text) => terms.any((term) => mentions(text, term));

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
        if (matches(channel.title)) {
          if (seen.add('${source.id}|${channel.title}')) {
            hits.add(GameHit(source: source, channel: channel));
          }
        } else if (source.isXtream &&
            (channel.streamId ?? '').trim().isNotEmpty &&
            sportsChannel.hasMatch('${channel.title} ${channel.group ?? ''}')) {
          guideCandidates.add((source, channel));
        }
      }
    }

    final toCheck = guideCandidates.take(guideChecks).toList();
    for (var i = 0; i < toCheck.length; i += 6) {
      final batch = toCheck.skip(i).take(6);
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
      final aStart = a.program?.start ?? now;
      final bStart = b.program?.start ?? now;
      return aStart.compareTo(bStart);
    });
    return hits.take(limit).toList();
  }
}
