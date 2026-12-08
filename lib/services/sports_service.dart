// Game Day scores for MILLITOP TV: the home-screen scoreboards and Live TV's
// sports schedule. The teams are the ones this profile's person follows in
// Home Hub Fitness (matched by profile name); MILLITOP's server passes the
// request on to Home Hub (server/hub-tv-routes-sports.mjs).

import 'package:flutter/foundation.dart';

import '../profiles/household_store.dart';
import 'device_connection.dart';
import 'live_tv_playlist.dart';

class SportsTeam {
  final String id, abbr, name, logo, score;
  final bool home, winner, mine;
  const SportsTeam({required this.id, required this.abbr, required this.name, required this.logo, required this.score, required this.home, required this.winner, required this.mine});
  factory SportsTeam.fromJson(Map<String, dynamic> j) => SportsTeam(
        id: '${j['id'] ?? ''}', abbr: '${j['abbr'] ?? ''}', name: '${j['name'] ?? ''}', logo: '${j['logo'] ?? ''}',
        score: '${j['score'] ?? ''}', home: j['home'] == true, winner: j['winner'] == true, mine: j['mine'] == true);
}

class SportsGame {
  final String id, league, label, emoji, state, detail;
  final DateTime? start;
  final List<String> tv;
  final List<SportsTeam> teams;
  const SportsGame({required this.id, required this.league, required this.label, required this.emoji, required this.state, required this.detail, required this.start, required this.tv, required this.teams});
  bool get live => state == 'in';
  bool get upcoming => state == 'pre';
  bool get finished => state == 'post';
  factory SportsGame.fromJson(Map<String, dynamic> j) => SportsGame(
        id: '${j['id'] ?? ''}', league: '${j['league'] ?? ''}', label: '${j['label'] ?? ''}', emoji: '${j['emoji'] ?? ''}',
        state: '${j['state'] ?? 'pre'}', detail: '${j['detail'] ?? ''}', start: DateTime.tryParse('${j['start'] ?? ''}')?.toLocal(),
        tv: [for (final t in (j['tv'] as List? ?? const [])) '$t'],
        teams: [for (final t in (j['teams'] as List? ?? const [])) if (t is Map) SportsTeam.fromJson(Map<String, dynamic>.from(t))]);

  /// "7:30 PM" for today's games, "Thu 7:30 PM" otherwise.
  String get startLabel {
    final s = start;
    if (s == null) return detail;
    final h = s.hour % 12 == 0 ? 12 : s.hour % 12;
    final time = '$h:${s.minute.toString().padLeft(2, '0')} ${s.hour < 12 ? 'AM' : 'PM'}';
    final now = DateTime.now();
    if (s.year == now.year && s.month == now.month && s.day == now.day) return time;
    return '${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][s.weekday - 1]} $time';
  }

  String get status => live ? detail : upcoming ? startLabel : (detail.isEmpty ? 'Final' : detail);
}

class SportsFollowItem {
  final String league, leagueLabel, teamId, name, abbr, logo;
  const SportsFollowItem(this.league, this.leagueLabel, this.teamId, this.name, this.abbr, this.logo);
  factory SportsFollowItem.fromJson(Map<String, dynamic> j) => SportsFollowItem('${j['league'] ?? ''}', '${j['league_label'] ?? ''}', '${j['team_id'] ?? ''}', '${j['name'] ?? ''}', '${j['abbr'] ?? ''}', '${j['logo'] ?? ''}');
}

class SportsLeague {
  final String key, label, emoji;
  final bool women, players;   // players: tennis, where you follow people instead of teams
  const SportsLeague(this.key, this.label, this.emoji, this.women, [this.players = false]);
}

class SportsPick {
  final String id, name, abbr, logo;
  final bool following;
  final String rank;   // tennis players: their ranking
  const SportsPick(this.id, this.name, this.abbr, this.logo, this.following, [this.rank = '']);
}

/// One thing the "My teams" search can find: a team in one of Home Hub's
/// leagues (tennis players included, with their ranking).
class SportsResult {
  final String kind, league, leagueLabel, emoji, id, name, abbr, logo, rank;
  final bool following;
  const SportsResult({required this.kind, required this.league, required this.leagueLabel, required this.emoji, required this.id, required this.name, required this.abbr, required this.logo, required this.rank, required this.following});
  factory SportsResult.fromJson(Map<String, dynamic> j) => SportsResult(
        kind: '${j['kind'] ?? 'team'}', league: '${j['league'] ?? ''}', leagueLabel: '${j['leagueLabel'] ?? ''}', emoji: '${j['emoji'] ?? ''}',
        id: '${j['id'] ?? ''}', name: '${j['name'] ?? ''}', abbr: '${j['abbr'] ?? ''}', logo: '${j['logo'] ?? ''}', rank: '${j['rank'] ?? ''}', following: j['following'] == true);
  SportsResult withFollowing(bool value) => SportsResult(kind: kind, league: league, leagueLabel: leagueLabel, emoji: emoji, id: id, name: name, abbr: abbr, logo: logo, rank: rank, following: value);
}

class SportsBoard {
  final bool found, unavailable;
  final List<SportsGame> games;
  final List<SportsFollowItem> follows;
  const SportsBoard({this.found = false, this.unavailable = false, this.games = const [], this.follows = const []});
}

class SportsService {
  SportsService._();
  static final instance = SportsService._();
  static const route = '/api/device/sports';

  Future<Map<String, dynamic>> _post(int profileId, Map<String, dynamic> body) async {
    final connection = DeviceConnection.instance;
    final key = connection.connectionKey;
    final name = (await HouseholdStore.instance.profileById(profileId))?.name ?? '';
    return connection.postDevice(route, {
      'profileId': profileId,
      'profileName': name,
      'tz': -DateTime.now().timeZoneOffset.inMinutes,   // minutes behind UTC, as in the browser
      ...body,
    }, expectedConnection: key);
  }

  Future<SportsBoard> scores(int profileId) async {
    var board = const SportsBoard(unavailable: true);
    try {
      final r = await _post(profileId, {'action': 'scores'});
      board = SportsBoard(
        found: r['found'] == true,
        unavailable: r['unavailable'] == true,
        games: [for (final g in (r['games'] as List? ?? const [])) if (g is Map) SportsGame.fromJson(Map<String, dynamic>.from(g))],
        follows: [for (final f in (r['follows'] as List? ?? const [])) if (f is Map) SportsFollowItem.fromJson(Map<String, dynamic>.from(f))],
      );
    } catch (e) {
      debugPrint('Sports scores: $e');
    }
    return board;
  }

  /// Type-to-search across every league's teams and tennis players.
  Future<List<SportsResult>> search(int profileId, String query) async {
    final r = await _post(profileId, {'action': 'search', 'q': query});
    return [for (final x in (r['results'] as List? ?? const [])) if (x is Map) SportsResult.fromJson(Map<String, dynamic>.from(x))];
  }

  Future<void> followResult(int profileId, SportsResult item, bool follow) =>
      this.follow(profileId, item.league, SportsPick(item.id, item.name, item.abbr, item.logo, !follow), follow);

  Future<List<SportsLeague>> leagues(int profileId) async {
    final r = await _post(profileId, {'action': 'leagues'});
    return [for (final l in (r['leagues'] as List? ?? const [])) if (l is Map) SportsLeague('${l['key']}', '${l['label']}', '${l['emoji'] ?? ''}', l['women'] == true, l['players'] == true)];
  }

  Future<List<SportsPick>> teams(int profileId, String league, {String query = ''}) async {
    final r = await _post(profileId, {'action': 'teams', 'league': league, if (query.isNotEmpty) 'q': query});
    return [for (final t in (r['teams'] as List? ?? const [])) if (t is Map) SportsPick('${t['id']}', '${t['name']}', '${t['abbr'] ?? ''}', '${t['logo'] ?? ''}', t['following'] == true, '${t['rank'] ?? ''}')];
  }

  Future<void> follow(int profileId, String league, SportsPick team, bool follow) => _post(profileId, {
        'action': 'follow', 'league': league, 'team_id': team.id, 'team_name': team.name, 'abbr': team.abbr, 'logo': team.logo, 'follow': follow,
      });
}

/// The channels that carry a game's broadcasters, best first. Same rules as
/// Home Hub's match_broadcasts: over-the-air networks (CBS, ABC, NBC, FOX, CW,
/// PBS) only match the Cleveland, OH station or a plain national feed.
class SportsChannelMatch {
  final LiveTvChannel channel;
  final String network;
  const SportsChannelMatch(this.channel, this.network);
}

const _aliases = <String, List<String>>{
  'espn+': ['espn'], 'prime video': ['primevideo', 'prime'], 'amazon prime video': ['primevideo', 'prime'],
  'paramount+': ['paramount', 'cbssportsnetwork'], 'peacock': ['peacock', 'nbc'], 'max': ['tnt', 'trutv'],
  'abc': ['abc'], 'fs1': ['fs1', 'foxsports1'], 'fs2': ['fs2', 'foxsports2'], 'cbssn': ['cbssportsnetwork', 'cbssn'],
  'nbcsn': ['nbcsports'], 'usa net': ['usanetwork'], 'usa network': ['usanetwork'], 'ion': ['ion', 'iontelevision'],
  'nba tv': ['nbatv'], 'nfl network': ['nflnetwork'], 'mlb network': ['mlbnetwork'], 'nhl network': ['nhlnetwork'],
  'big ten network': ['bigtennetwork', 'btn'], 'btn': ['btn', 'bigtennetwork'], 'secn': ['secnetwork'], 'sec network': ['secnetwork'],
  'acc network': ['accnetwork'], 'accn': ['accnetwork'], 'tsn': ['tsn'], 'cbc': ['cbc'],
};
const localMarket = 'Cleveland';
const _localStations = <String, List<String>>{
  'cbs': ['woio', 'cbs 19', 'cbs19', '19 news'], 'abc': ['wews', 'abc 5', 'news 5'], 'nbc': ['wkyc', 'nbc 3', 'channel 3'],
  'fox': ['wjw', 'fox 8', 'fox8'], 'cw': ['wuab', 'cw 43', 'wbnx', 'cw 55'], 'the cw': ['wuab', 'cw 43', 'wbnx', 'cw 55'],
  'pbs': ['wviz', 'ideastream', 'pbs 25'], 'mytv': ['wuab'], 'telemundo': ['wtcl'],
};
final _cutFront = RegExp(r'^(?:(?:us|usa|uk|ca|en|4k|hd|fhd|uhd|vip|live)[\s:|\-\]\[)(]+)+', caseSensitive: false);
final _cutBack = RegExp(r'(?:[\s\-(\[]+(?:hd|fhd|uhd|sd|4k|hevc|h265|east|west|e|w|backup|\d{3,4}p))+[\s)\]]*$', caseSensitive: false);

String _compact(String text) => text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9+]'), '');

List<String> broadcastKeys(String name) {
  final low = name.trim().toLowerCase();
  final c = _compact(low);
  final keys = _aliases[low] ?? [low.endsWith('+') && low.length > 5 ? c.replaceAll('+', 'plus') : c.replaceAll(RegExp(r'\++$'), '')];
  return keys.where((k) => k.isNotEmpty).toSet().toList();
}

String _re(String s) => RegExp.escape(s);

List<(int, int, int, LiveTvChannel, String)>? _localStation(List<LiveTvChannel> channels, String name, int order) {
  final net = name.trim().toLowerCase();
  final marks = _localStations[net];
  if (marks == null) return null;
  final word = RegExp('(?<![a-z])${_re(net)}(?![a-z])');
  final city = localMarket.toLowerCase();
  final local = <(int, int, int, LiveTvChannel, String)>[], national = <(int, int, int, LiveTvChannel, String)>[];
  for (final ch in channels) {
    final t = ch.title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (marks.any((m) => RegExp('(?<![a-z0-9])${_re(m)}(?![a-z0-9])').hasMatch(t)) || (word.hasMatch(t) && t.contains(city))) {
      local.add((order, 0, t.length, ch, name));
      continue;
    }
    final core = _compact(ch.title.trim().replaceFirst(_cutFront, '').replaceFirst(_cutBack, ''));
    if (core == _compact(net)) national.add((order, 1, t.length, ch, name));
  }
  return local.isNotEmpty ? local : national;
}

List<SportsChannelMatch> matchBroadcasts(List<LiveTvChannel> channels, List<String> names, {int limit = 24}) {
  final scored = <(int, int, int, LiveTvChannel, String)>[];
  final national = <(int, String)>[];
  for (var i = 0; i < names.length; i++) {
    final found = _localStation(channels, names[i], i);
    if (found == null) {
      national.add((i, names[i]));
    } else {
      scored.addAll(found);
    }
  }
  for (final ch in channels) {
    final front = ch.title.trim().replaceFirst(_cutFront, '');
    final core = _compact(front.replaceFirst(_cutBack, ''));
    final spaced = front.toLowerCase().replaceAll(RegExp(r'[^a-z0-9+]+'), ' ').trim();
    final whole = _compact(ch.title);
    outer:
    for (final (order, name) in national) {
      for (final k in broadcastKeys(name)) {
        int rank;
        if (core == k) {
          rank = 0;
        } else if (core.startsWith(k) && (k.length >= 4 || core.length == k.length || !RegExp('[a-z]').hasMatch(core[k.length]))) {
          rank = 1;
        } else if (k.length < 4 && spaced.startsWith('$k ')) {
          rank = 1;
        } else if (k.length >= 5 && whole.contains(k)) {
          rank = 2;
        } else {
          continue;
        }
        scored.add((order, rank, core.length, ch, name));
        break outer;
      }
    }
  }
  scored.sort((a, b) => a.$2 != b.$2 ? a.$2.compareTo(b.$2) : a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$3.compareTo(b.$3));
  final seen = <LiveTvChannel>{};
  return [for (final s in scored) if (seen.add(s.$4)) SportsChannelMatch(s.$4, s.$5)].take(limit).toList();
}
