import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../services/iptv/hardcoded_channels.dart';
import 'channel_catalog.dart';

/// Fixtures, scores and broadcasters. NBA uses ESPN's dated scoreboard first,
/// with the official NBA season schedule as a backup. ESPN lists mostly US broadcasters,
/// so each league also carries its main international rights holders as Live TV channel ids.

enum SportKind {
  football('Football', Icons.sports_soccer_rounded),
  basketball('Basketball', Icons.sports_basketball_rounded),
  baseball('Baseball', Icons.sports_baseball_rounded),
  americanFootball('NFL', Icons.sports_football_rounded),
  hockey('Hockey', Icons.sports_hockey_rounded),
  mma('MMA', Icons.sports_mma_rounded),
  motorsport('Motorsport', Icons.sports_motorsports_rounded);

  const SportKind(this.label, this.icon);
  final String label;
  final IconData icon;
}

class League {
  const League(this.path, this.name, this.sport, this.channels, {this.eventMode = false});

  /// ESPN path, e.g. soccer/esp.1
  final String path;
  final String name;
  final SportKind sport;

  /// International broadcasters, as Live TV channel ids.
  final List<String> channels;

  /// Races and fight cards: one event, not two teams.
  final bool eventMode;
}

const leagues = [
  League('soccer/uefa.champions', 'Champions League', SportKind.football, ['bein_sports', 'tnt_sports', 'cbs_sports', 'canal_plus_sport']),
  League('soccer/eng.1', 'Premier League', SportKind.football, ['sky_sports', 'tnt_sports', 'bein_sports', 'nbc_sports']),
  League('soccer/esp.1', 'LaLiga', SportKind.football, ['bein_sports', 'movistar_laliga', 'la_liga', 'espn_deportes']),
  League('soccer/ita.1', 'Serie A', SportKind.football, ['sky_sport_italia', 'dazn', 'serie_a']),
  League('soccer/ger.1', 'Bundesliga', SportKind.football, ['sky_sport_de', 'dazn', 'bundesliga']),
  League('soccer/fra.1', 'Ligue 1', SportKind.football, ['bein_sports', 'ligue_1', 'canal_plus_sport']),
  League('soccer/uefa.europa', 'Europa League', SportKind.football, ['bein_sports', 'tnt_sports']),
  League('soccer/ksa.1', 'Saudi Pro League', SportKind.football, ['ssc_sports', 'tnt_sports']),
  League('soccer/usa.1', 'MLS', SportKind.football, ['mls']),
  League('basketball/nba', 'NBA', SportKind.basketball, ['nba', 'nba_league_pass', 'espn']),
  League('baseball/mlb', 'MLB', SportKind.baseball, ['mlb', 'espn', 'fox_sports']),
  League('football/nfl', 'NFL', SportKind.americanFootball, ['nfl', 'nfl_redzone', 'dazn']),
  League('football/college-football', 'College Football', SportKind.americanFootball, ['espn', 'sec_network', 'big_ten_network']),
  League('hockey/nhl', 'NHL', SportKind.hockey, ['nhl', 'espn', 'tnt_sports']),
  League('mma/ufc', 'UFC', SportKind.mma, ['ufc', 'tnt_sports'], eventMode: true),
  League('racing/f1', 'Formula 1', SportKind.motorsport, ['f1', 'sky_sports'], eventMode: true),
];

class Team {
  const Team({required this.name, required this.short, this.logo, this.score});
  final String name;
  final String short;
  final String? logo;
  final String? score;
}

enum MatchState { upcoming, live, finished }

class Match {
  const Match({
    required this.id,
    required this.league,
    required this.leagueLogo,
    required this.name,
    required this.start,
    required this.state,
    required this.status,
    required this.home,
    required this.away,
    required this.broadcasts,
    this.venue,
  });

  final String id;
  final League league;
  final String? leagueLogo;
  final String name;
  final DateTime start;
  final MatchState state;

  /// "67'", "Half Time", "FT", "Q3 4:12"…
  final String status;
  final Team? home;
  final Team? away;

  /// Broadcaster names as ESPN lists them.
  final List<String> broadcasts;
  final String? venue;

  bool get hasTeams => home != null && away != null;

  /// Every place to watch: ESPN's listings first, then the league's international channels.
  List<HardcodedChannel> get channels {
    final seen = <String>{};
    return [
      for (final b in broadcasts) resolveBroadcast(b),
      for (final id in league.channels) ?channelById(id),
    ].where((c) => seen.add(c.id)).toList();
  }
}

class SportsSchedule {
  /// Last provider/transport error, exposed so the UI never labels a failed request as no fixtures.
  static String? lastError;
  static int _successfulLeagueResponses = 0;
  static final _cache = <String, (DateTime, Future<List<Match>>)>{};
  static final _sportsBlazeScheduleCache = <String, (DateTime, Future<Map<String, dynamic>?>)>{};
  static final _sportsBlazeDailyCache = <String, (DateTime, Future<Map<String, dynamic>?>)>{};
  static final _365ScoresCache = <String, (DateTime, Future<List<Match>>)>{};
  static final _sportsDataverseCsvCache = <int, (DateTime, Future<List<Match>>)>{};
  static (DateTime, Future<Map<String, dynamic>>)? _nbaOfficialScheduleCache;

  /// SportsBlaze's public cache endpoints are keyless and cover selected US leagues.
  static String? _sportsBlazeId(League league) => switch (league.path) {
        'basketball/nba' => 'nba',
        'baseball/mlb' => 'mlb',
        'football/nfl' => 'nfl',
        _ => null,
      };

  /// Every league's fixtures on [day] (local), soonest first. Cached for two minutes.
  static Future<List<Match>> day(DateTime day, {bool refresh = false}) {
    final key = _ymd(day);
    final hit = _cache[key];
    if (!refresh && hit != null && DateTime.now().difference(hit.$1) < const Duration(minutes: 2)) return hit.$2;
    final f = _load(day);
    _cache[key] = (DateTime.now(), f);
    f.catchError((Object _) {
      _cache.remove(key);
      return <Match>[];
    });
    return f;
  }

  /// NBA-only scoreboard polling for live alerts; avoids fetching every sport each minute.
  static Future<List<Match>> nbaToday({bool refresh = false}) async {
    final day = DateTime.now();
    final key = 'nba-live-${_ymd(day)}';
    final hit = _cache[key];
    if (!refresh && hit != null && DateTime.now().difference(hit.$1) < const Duration(seconds: 45)) {
      return hit.$2;
    }
    final days = [day.subtract(const Duration(days: 1)), day, day.add(const Duration(days: 1))].map(_ymd).toList();
    final nba = leagues.firstWhere((l) => l.path == 'basketball/nba');
    final future = () async {
      final results = await Future.wait([
        _league(nba, '${days[0]}-${days[2]}', localDay: day),
        _nbaOfficialScheduleMatches(day).catchError((Object error) {
          lastError ??= 'NBA official schedule unavailable: $error';
          return <Match>[];
        }),
        _sports4uLiveNbaMatches(day),
        _sportsDataverseMatches(day).catchError((Object error) {
          lastError ??= 'SportsDataverse NBA schedule unavailable: $error';
          return <Match>[];
        }),
      ]);
      // The official NBA season schedule is the primary fixture source.
      // ESPN and SportsBlaze remain fallbacks/enrichment sources; Sports4U
      // supplies live/final state and scores only.
      final existingSources = _mergeBasketballSchedules(results[1], results[0]);
      return _mergeBasketballSchedules(results[3], existingSources, sports4u: results[2]);
    }();
    _cache[key] = (DateTime.now(), future);
    future.catchError((Object _) {
      _cache.remove(key);
      return <Match>[];
    });
    return future;
  }

  static String _ymd(DateTime d) => '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

  static Future<List<Match>> _load(DateTime day) async {
    lastError = null;
    _successfulLeagueResponses = 0;
    // ESPN days are US-centred; ask for the day either side and keep what falls on the local day.
    final days = [day.subtract(const Duration(days: 1)), day, day.add(const Duration(days: 1))].map(_ymd).toList();
    final results = await Future.wait([
      for (final l in leagues) _league(l, '${days[0]}-${days[2]}', localDay: day),
    ]);
    // NBA source ownership is explicit: SportsBlaze supplies upcoming fixtures,
    // while Sports4U enriches only live/final events with their current scores.
    // Other sports continue using their existing ESPN/SportsBlaze paths.
    final sports4uLive = await _sports4uLiveNbaMatches(day);
    final nbaIndex = leagues.indexWhere((league) => league.path == 'basketball/nba');
    final scheduleResults = [...results];
    if (nbaIndex >= 0) {
      final officialSchedule = await _nbaOfficialScheduleMatches(day).catchError((Object error) {
        lastError ??= 'NBA official schedule unavailable: $error';
        return <Match>[];
      });
      final sportsDataverseSchedule = await _sportsDataverseMatches(day).catchError((Object error) {
        lastError ??= 'SportsDataverse NBA schedule unavailable: $error';
        return <Match>[];
      });
      final existingSources = _mergeBasketballSchedules(officialSchedule, results[nbaIndex]);
      scheduleResults[nbaIndex] = _mergeBasketballSchedules(
        sportsDataverseSchedule, existingSources, sports4u: sports4uLive,
      );
    }
    final start = DateTime(day.year, day.month, day.day), end = start.add(const Duration(days: 1));
    final seen = <String>{};
    final all = [
      for (final r in scheduleResults)
        for (final m in r)
          if (seen.add(m.id) && (m.league.eventMode ? _overlaps(m, start, end) : !m.start.isBefore(start) && m.start.isBefore(end))) m,
    ]..sort((a, b) => a.start.compareTo(b.start));
    if (all.isEmpty && _successfulLeagueResponses == 0 && lastError != null) {
      throw StateError('Sports data is temporarily unavailable: $lastError');
    }
    return all;
  }

  /// A race weekend or fight card counts on any day it's within a few days of.
  static bool _overlaps(Match m, DateTime start, DateTime end) =>
      m.start.isBefore(end) && m.start.add(const Duration(days: 3)).isAfter(start);

  static Future<List<Match>> _league(League l, String dates, {DateTime? localDay}) async {
    Future<Map<String, dynamic>> get(String d) async {
      final uri = Uri.parse('https://site.api.espn.com/apis/site/v2/sports/${l.path}/scoreboard?dates=$d');
      final res = await http.get(uri, headers: const {'Accept': 'application/json'}).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        throw StateError('HTTP ${res.statusCode} for ${l.name}');
      }
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException('Unexpected scoreboard response');
      _successfulLeagueResponses++;
      return decoded;
    }

    try {
      // NBA uses all three schedule sources instead of trusting one provider's
      // non-empty response: ESPN dated scoreboards, the official NBA season feed,
      // and SportsBlaze. Sports4U enriches live/final scores separately.
      // Always query each calendar date separately. ESPN range responses can be
      // partially populated, so a non-empty range must not suppress daily lookups.
      final requestedDates = localDay == null
          ? [dates]
          : [
              localDay.subtract(const Duration(days: 1)),
              localDay,
              localDay.add(const Duration(days: 1)),
            ].map(_ymd).toList();
      final responses = await Future.wait(requestedDates.map((date) async {
        try {
          return await get(date);
        } catch (error) {
          lastError ??= '${l.name}: ESPN request failed for $date: $error';          return null;
        }
      }));
      final bodies = responses.whereType<Map<String, dynamic>>().toList();
      final seenIds = <String>{};
      final parsed = <Match>[
        for (final body in bodies)
          for (final event in (body['events'] as List? ?? const []))
            if (event is Map<String, dynamic> && seenIds.add('${event['id']}'))
              ?_parse(l, event, _leagueLogo(body)),
      ];

      if (localDay == null) return parsed;

      // Preserve every ESPN fixture, then union the official NBA and SportsBlaze
      // schedules below. Final local-day filtering happens in _load().
      final merged = <Match>[...parsed];

      bool containsGame(Match candidate) => merged.any((existing) {
            if (existing.id == candidate.id) return true;
            if (existing.home == null || existing.away == null ||
                candidate.home == null || candidate.away == null) return false;
            final sameTeams =
                (_norm(existing.home!.name) == _norm(candidate.home!.name) &&
                 _norm(existing.away!.name) == _norm(candidate.away!.name)) ||
                (_norm(existing.home!.name) == _norm(candidate.away!.name) &&
                 _norm(existing.away!.name) == _norm(candidate.home!.name));
            return sameTeams &&
                existing.start.difference(candidate.start).abs() < const Duration(hours: 3);
          });

      if (l.path == 'basketball/nba') {
        try {
          final officialBackup = await _nbaOfficialScheduleMatches(localDay);
          for (final candidate in officialBackup) {
            if (!containsGame(candidate)) merged.add(candidate);
          }
        } catch (error) {
          lastError ??= 'NBA official schedule backup unavailable: $error';
        }

        // Always merge SportsBlaze, even when ESPN or the official feed returned
        // some games. A partial response from one provider must never hide the
        // remaining fixtures for the selected local calendar day.
        final sportsBlazeFixtures = await _sportsBlazeMatches(l, localDay);
        for (final candidate in sportsBlazeFixtures) {
          if (!containsGame(candidate)) merged.add(candidate);
        }


      }

      // SportsBlaze also remains a backup for supported non-NBA leagues.
      if (l.path != 'basketball/nba') {
        final fallback = await _sportsBlazeMatches(l, localDay);
        for (final candidate in fallback) {
          final duplicate = merged.any((existing) {
            if (existing.id == candidate.id) return true;
            if (existing.home == null || existing.away == null ||
                candidate.home == null || candidate.away == null) return false;
            final sameTeams =
                (_norm(existing.home!.name) == _norm(candidate.home!.name) &&
                 _norm(existing.away!.name) == _norm(candidate.away!.name)) ||
                (_norm(existing.home!.name) == _norm(candidate.away!.name) &&
                 _norm(existing.away!.name) == _norm(candidate.home!.name));
            return sameTeams &&
                existing.start.difference(candidate.start).abs() < const Duration(hours: 3);
          });
          if (!duplicate) merged.add(candidate);
        }
      }
      return merged;
    } catch (error) {
      lastError ??= '${l.name}: ESPN request failed: $error';
      if (localDay != null) {
        final fallback = await _sportsBlazeMatches(l, localDay);
        if (fallback.isNotEmpty) return fallback;
      }
      return const [];
    }
  }

  /// 365Scores public basketball schedule feed. This is an undocumented web
  /// endpoint (not an official developer API), so failures remain non-fatal.
  /// ESPN is merged afterward for NBA live scores/status; other existing feeds
  /// remain available as fallbacks.
  static Future<List<Match>> _365ScoresBasketballMatches(DateTime day) async {
    final key = _ymd(day);
    final hit = _365ScoresCache[key];
    if (hit != null && DateTime.now().difference(hit.$1) < const Duration(minutes: 2)) return hit.$2;
    final future = () async {
      final date = '${day.day.toString().padLeft(2, '0')}/${day.month.toString().padLeft(2, '0')}/${day.year}';
      final uri = Uri.https('webws.365scores.com', '/web/games/allscores/', {
        'sports': '2', 'startDate': date, 'endDate': date,
        'timezoneName': 'Asia/Manila', 'userCountryId': '-1',
        'appTypeId': '5', 'langId': '1', 'showOdds': 'false',
        'onlyMajorGames': 'false', 'withTop': 'true',
      });
      final response = await http.get(uri, headers: const {
        'Accept': 'application/json', 'Origin': 'https://www.365scores.com',
        'Referer': 'https://www.365scores.com/',
        'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36',
      }).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) throw StateError('365Scores HTTP ${response.statusCode}');
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> || decoded['games'] is! List) throw const FormatException('Invalid 365Scores basketball response');
      Map<String, dynamic>? asMap(Object? value) => value is Map ? Map<String, dynamic>.from(value) : null;
      String valueOf(Object? value, [String fallback = '']) => value == null ? fallback : value.toString();
      final startOfDay = DateTime(day.year, day.month, day.day);
      final endOfDay = startOfDay.add(const Duration(days: 1));
      final matches = <Match>[];
      for (final raw in decoded['games'] as List) {
        final game = asMap(raw);
        if (game == null) continue;
        final competition = asMap(game['competition'] ?? game['league']) ?? <String, dynamic>{};
        final competitionName = valueOf(competition['name'] ?? competition['shortName'] ?? game['competitionName'] ?? game['leagueName'], 'Basketball');
        // 365Scores payloads have varied between ISO strings and Unix epochs.
        // Read several known date fields and normalize seconds/milliseconds.
        DateTime? parseGameStart(Map<String, dynamic> data) {
          for (final key in const ['startTime', 'startTimeUtc', 'startDate', 'date', 'scheduled', 'gameDate']) {
            final rawDate = data[key];
            if (rawDate == null) continue;
            if (rawDate is num) {
              final epoch = rawDate.abs() >= 1000000000000
                  ? rawDate.toInt()
                  : rawDate.toInt() * 1000;
              final parsed = DateTime.fromMillisecondsSinceEpoch(epoch, isUtc: true).toLocal();
              if (parsed.year >= 2000 && parsed.year <= 2100) return parsed;
            }
            final text = rawDate.toString().trim();
            if (text.isEmpty) continue;
            final parsed = DateTime.tryParse(text);
            if (parsed != null && parsed.year >= 2000 && parsed.year <= 2100) return parsed.toLocal();
            // Some payload variants use a numeric epoch encoded as a string.
            final epochText = int.tryParse(text);
            if (epochText != null) {
              final epoch = epochText.abs() >= 1000000000000 ? epochText : epochText * 1000;
              final converted = DateTime.fromMillisecondsSinceEpoch(epoch, isUtc: true).toLocal();
              if (converted.year >= 2000 && converted.year <= 2100) return converted;
            }
          }
          return null;
        }
        final start = parseGameStart(game);
        if (start == null || start.isBefore(startOfDay) || !start.isBefore(endOfDay)) continue;
        final homeData = asMap(game['homeCompetitor'] ?? game['homeTeam'] ?? game['home']);
        final awayData = asMap(game['awayCompetitor'] ?? game['awayTeam'] ?? game['away']);
        if (homeData == null || awayData == null) continue;
        String teamName(Map<String, dynamic> team) => valueOf(team['name'] ?? team['shortName'] ?? team['competitorName'] ?? team['title'], 'TBD');
        String? teamLogo(Map<String, dynamic> team) {
          final image = team['image'] ?? team['logo'] ?? team['imageUrl'];
          return image == null ? null : image.toString();
        }
        final status = valueOf(game['statusText'] ?? game['statusDescription'] ?? game['status'] ?? game['statusGroup'], 'Scheduled');
        final statusLower = status.toLowerCase();
        final statusGroup = valueOf(game['statusGroup'] ?? game['statusCode']);
        final live = statusLower.contains('live') || statusLower.contains('quarter') || statusLower.contains('period') || statusLower.contains('progress') || statusGroup == '1';
        final finished = statusLower.contains('finished') || statusLower.contains('ended') || statusLower.contains('final') || statusGroup == '2';
        final state = live ? MatchState.live : finished ? MatchState.finished : MatchState.upcoming;
        final homeScore = game['homeScore'] ?? game['homeCompetitorScore'] ?? homeData['score'];
        final awayScore = game['awayScore'] ?? game['awayCompetitorScore'] ?? awayData['score'];
        final homeName = teamName(homeData), awayName = teamName(awayData);
        final home = Team(name: homeName, short: valueOf(homeData['shortName'] ?? homeData['symbol'], homeName),
          logo: teamLogo(homeData), score: state == MatchState.upcoming || homeScore == null ? null : homeScore.toString());
        final away = Team(name: awayName, short: valueOf(awayData['shortName'] ?? awayData['symbol'], awayName),
          logo: teamLogo(awayData), score: state == MatchState.upcoming || awayScore == null ? null : awayScore.toString());
        // The 365Scores endpoint returns basketball games across many competitions.
        // Only NBA fixtures belong in MannyPlay's NBA primary feed; other leagues
        // were previously counted as a non-empty primary response but were never
        // displayed by the static league list, causing an empty NBA screen.
        if (!competitionName.toLowerCase().contains('nba')) continue;
        final league = leagues.firstWhere((l) => l.path == 'basketball/nba');
        final id = valueOf(game['id'] ?? game['gameId'], '${start.toIso8601String()}-${_norm(homeName)}-${_norm(awayName)}');
        matches.add(Match(id: '365scores/basketball/$id', league: league,
          leagueLogo: valueOf(competition['image'] ?? competition['logo']).isEmpty ? null : valueOf(competition['image'] ?? competition['logo']),
          name: '$awayName at $homeName', start: start, state: state, status: status,
          home: home, away: away, broadcasts: const []));
      }
      matches.sort((a, b) => a.start.compareTo(b.start));
      _successfulLeagueResponses++;
      return matches;
    }();
    _365ScoresCache[key] = (DateTime.now(), future);
    try { return await future; } catch (error) {
      _365ScoresCache.remove(key);
      lastError ??= '365Scores basketball schedule unavailable: $error';
      return const [];
    }
  }

  /// Union all fixture sources so a partial provider response cannot hide games.
  /// ESPN and sports4u can enrich matching fixtures with current status/scores.
  static List<Match> _mergeBasketballSchedules(
    List<Match> primary,
    List<Match> espn, {
    List<Match> sports4u = const [],
  }) {
    final merged = <Match>[];

    int findMatch(Match update) => merged.indexWhere((candidate) {
      if (candidate.id == update.id) return true;
      if (candidate.home == null || candidate.away == null ||
          update.home == null || update.away == null) return false;
      final sameTeams =
          (_norm(candidate.home!.name) == _norm(update.home!.name) &&
           _norm(candidate.away!.name) == _norm(update.away!.name)) ||
          (_norm(candidate.home!.name) == _norm(update.away!.name) &&
           _norm(candidate.away!.name) == _norm(update.home!.name));
      return sameTeams &&
          candidate.start.difference(update.start).abs() < const Duration(hours: 3);
    });

    void addOrEnrich(Match update, {bool preferLiveProvider = false}) {
      final index = findMatch(update);
      if (index < 0) {
        merged.add(update);
        return;
      }
      final current = merged[index];
      final updateIsMoreUseful = update.state != MatchState.upcoming &&
          (current.state == MatchState.upcoming ||
           (preferLiveProvider && update.state == MatchState.live));
      if (updateIsMoreUseful) {
        merged[index] = Match(
          id: current.id,
          league: current.league,
          leagueLogo: update.leagueLogo ?? current.leagueLogo,
          name: current.name,
          start: current.start,
          state: update.state,
          status: update.status.isNotEmpty ? update.status : current.status,
          home: update.home ?? current.home,
          away: update.away ?? current.away,
          broadcasts: update.broadcasts.isNotEmpty ? update.broadcasts : current.broadcasts,
          venue: update.venue ?? current.venue,
        );
      }
    }

    for (final match in primary) {
      addOrEnrich(match);
    }
    for (final match in espn) {
      addOrEnrich(match);
    }
    for (final match in sports4u) {
      addOrEnrich(match, preferLiveProvider: true);
    }
    merged.sort((a, b) => a.start.compareTo(b.start));
    return merged;  }

  /// sports4u's publicly observed /api/events/live?view=list endpoint is a
  /// live-event feed, not an upcoming schedule. Use it only to enrich games
  /// currently in progress or completed. Never infer future fixtures from it.
  static Future<List<Match>> _sports4uLiveNbaMatches(DateTime day) async {
    try {
      final response = await http.get(
        Uri.https('sports4u.st', '/api/events/live', {'view': 'list'}),
        headers: const {
          'Accept': 'application/json',
          'Referer': 'https://sports4u.st/league/espn:basketball:nba',
          'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/140.0.0.0 Mobile Safari/537.36',
        },
      ).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return const [];
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return const [];
      final rawEvents = decoded['events'] ?? decoded['data'];
      if (rawEvents is! List) return const [];

      Map<String, dynamic>? asMap(Object? value) =>
          value is Map ? Map<String, dynamic>.from(value) : null;
      String str(Object? value, [String fallback = '']) =>
          value == null ? fallback : value.toString();
      DateTime? parseStart(Object? value) {
        if (value is num) {
          final ms = value.abs() >= 1000000000000 ? value.toInt() : value.toInt() * 1000;
          return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toLocal();
        }
        final parsed = DateTime.tryParse(str(value));
        return parsed?.toLocal();
      }

      final localStart = DateTime(day.year, day.month, day.day);
      final localEnd = localStart.add(const Duration(days: 1));
      final nba = leagues.firstWhere((l) => l.path == 'basketball/nba');
      final matches = <Match>[];
      for (final raw in rawEvents) {
        final event = asMap(raw);
        if (event == null) continue;
        final leagueValue = event['league'];
        final leagueMap = asMap(leagueValue);
        final leagueText = str(leagueMap?['name'] ?? leagueMap?['slug'] ?? leagueValue).toLowerCase();
        final sportText = str(event['sport']).toLowerCase();
        if (!leagueText.contains('nba') &&
            !(sportText.contains('basketball') && str(event['name']).toLowerCase().contains('nba'))) {
          continue;
        }
        final start = parseStart(event['start'] ?? event['startTime'] ?? event['date']);
        if (start == null || start.isBefore(localStart) || !start.isBefore(localEnd)) continue;
        final statusMap = asMap(event['status']);
        final stateText = str(statusMap?['state'] ?? event['state'] ?? event['status']).toLowerCase();
        final detail = str(statusMap?['detail'] ?? statusMap?['clock'] ?? event['statusText'] ?? stateText, 'Live');
        final isFinished = stateText.contains('final') || stateText.contains('post') ||
            stateText.contains('finish') || detail.toLowerCase().contains('final');
        final isLive = !isFinished && (stateText.contains('live') || stateText == 'in' ||
            stateText.contains('progress') || statusMap?['clock'] != null);
        if (!isLive && !isFinished) continue;

        final competitors = (event['competitors'] as List? ?? const [])
            .map(asMap).whereType<Map<String, dynamic>>().toList();
        Map<String, dynamic>? homeData, awayData;
        for (final competitor in competitors) {
          final role = str(competitor['homeAway'] ?? competitor['role'] ??
              competitor['qualifier'] ?? competitor['side']).toLowerCase();
          if (role.contains('home')) homeData = competitor;
          if (role.contains('away') || role.contains('visitor')) awayData = competitor;
        }
        if (homeData == null || awayData == null) continue;
        Team makeTeam(Map<String, dynamic> data) {
          final name = str(data['name'] ?? data['displayName'] ?? data['shortName'], 'TBD');
          final team = asMap(data['team']);
          final logo = data['logo'] ?? data['image'] ?? team?['logo'];
          final score = data['score'] ?? data['value'];
          return Team(
            name: name,
            short: str(data['shortName'] ?? data['abbreviation'], name),
            logo: logo?.toString(),
            score: score?.toString(),
          );
        }
        final home = makeTeam(homeData), away = makeTeam(awayData);
        final id = str(event['id'] ?? event['slug'], '${start.toIso8601String()}-${_norm(away.name)}-${_norm(home.name)}');
        matches.add(Match(
          id: 'sports4u/nba/$id',
          league: nba,
          leagueLogo: null,
          name: str(event['name'], '${away.name} at ${home.name}'),
          start: start,
          state: isLive ? MatchState.live : MatchState.finished,
          status: detail,
          home: home,
          away: away,
          broadcasts: const [],
        ));
      }
      matches.sort((a, b) => a.start.compareTo(b.start));
      return matches;
    } catch (_) {
      // The app's other NBA sources remain available if sports4u is unreachable.
      return const [];
    }
  }

  /// SportsDataverse's ESPN-derived NBA season CSV is the primary upcoming-fixture
  /// source. The CSV is downloaded once per season and cached for eight hours;
  /// ESPN/NBA CDN and Sports4U remain separate score/status enrichment sources.
  static Future<List<Match>> _sportsDataverseMatches(DateTime day) async {
    final season = day.month >= 7 ? day.year + 1 : day.year;
    final hit = _sportsDataverseCsvCache[season];
    Future<List<Match>> load() async {
      final uri = Uri.parse(
        'https://github.com/sportsdataverse/sportsdataverse-data/releases/download/espn_nba_schedules/nba_schedule_$season.csv',
      );
      final response = await http.get(uri, headers: const {
        'Accept': 'text/csv, text/plain, */*',
        'User-Agent': 'MannyPlay/2.0 NBA schedule data',
      }).timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw StateError('SportsDataverse CSV HTTP ${response.statusCode} (season $season)');
      }
      final rows = _parseSportsDataverseCsv(response.body);
      if (rows.length < 2) throw const FormatException('SportsDataverse CSV has no game rows');
      final headers = rows.first.map((v) => v.trim().toLowerCase()).toList();
      if (!headers.contains('game_id') || !headers.contains('home_display_name') ||
          !headers.contains('away_display_name')) {
        throw const FormatException('SportsDataverse CSV schema is unexpected');
      }
      String value(List<String> row, String key, [String fallback = '']) {
        final index = headers.indexOf(key.toLowerCase());
        if (index < 0 || index >= row.length) return fallback;
        return row[index].trim().isEmpty ? fallback : row[index].trim();
      }
      DateTime? parseDate(List<String> row) {
        for (final key in const ['game_date_time', 'start_date', 'date', 'game_date']) {
          final raw = value(row, key);
          if (raw.isEmpty) continue;
          final parsed = DateTime.tryParse(raw);
          if (parsed != null && parsed.year >= 2000 && parsed.year <= 2100) {
            return parsed.toLocal();
          }
        }
        return null;
      }
      String teamFullName(List<String> row, String side) {
        final display = value(row, '${side}_display_name');
        if (display.isNotEmpty) return display;
        final location = value(row, '${side}_location');
        final name = value(row, '${side}_name');
        final combined = '$location $name'.trim();
        return combined.isNotEmpty ? combined : value(row, '${side}_abbreviation', 'TBD');
      }
      String? optional(List<String> row, String key) {
        final result = value(row, key);
        return result.isEmpty ? null : result;
      }
      bool truthy(String raw) => const ['true', '1', 'yes'].contains(raw.toLowerCase());
      final nba = leagues.firstWhere((l) => l.path == 'basketball/nba');
      final matches = <Match>[];
      for (final row in rows.skip(1)) {
        final start = parseDate(row);
        if (start == null) continue;
        final homeName = teamFullName(row, 'home');
        final awayName = teamFullName(row, 'away');
        if (homeName == 'TBD' || awayName == 'TBD') continue;
        final stateText = value(row, 'status_type_state').toLowerCase();
        final statusName = value(row, 'status_type_name');
        final statusDetail = value(row, 'status_type_detail',
            value(row, 'status_type_short_detail', statusName.isNotEmpty ? statusName : 'Scheduled'));
        final completed = truthy(value(row, 'status_type_completed'));
        final live = stateText == 'in' || stateText.contains('live') ||
            stateText.contains('progress') || statusName.toLowerCase().contains('live');
        final finished = completed || stateText == 'post' || stateText.contains('finish') ||
            statusName.toLowerCase().contains('final');
        final state = live ? MatchState.live : finished ? MatchState.finished : MatchState.upcoming;
        final homeScore = value(row, 'home_score');
        final awayScore = value(row, 'away_score');
        final home = Team(
          name: homeName,
          short: value(row, 'home_abbreviation', homeName),
          logo: optional(row, 'home_logo'),
          score: state == MatchState.upcoming || homeScore.isEmpty ? null : homeScore,
        );
        final away = Team(
          name: awayName,
          short: value(row, 'away_abbreviation', awayName),
          logo: optional(row, 'away_logo'),
          score: state == MatchState.upcoming || awayScore.isEmpty ? null : awayScore,
        );
        final id = value(row, 'game_id', value(row, 'id', '${start.toIso8601String()}-${_norm(awayName)}-${_norm(homeName)}'));
        final broadcast = value(row, 'broadcast_name', value(row, 'broadcast'));
        final broadcasts = broadcast.isEmpty
            ? const <String>[]
            : broadcast.split(RegExp(r'[|;]')).map((v) => v.trim()).where((v) => v.isNotEmpty).toList();
        matches.add(Match(
          id: 'sportsdataverse/nba/$id',
          league: nba,
          leagueLogo: null,
          name: '$awayName at $homeName',
          start: start,
          state: state,
          status: statusDetail,
          home: home,
          away: away,
          broadcasts: broadcasts,
          venue: optional(row, 'venue_full_name'),
        ));
      }
      matches.sort((a, b) => a.start.compareTo(b.start));
      _successfulLeagueResponses++;
      return matches;
    }
    if (hit != null && DateTime.now().difference(hit.$1) < const Duration(hours: 8)) {
      return hit.$2.then((all) => _filterSportsDataverseDay(all, day));
    }
    final future = load();
    _sportsDataverseCsvCache[season] = (DateTime.now(), future);
    try {
      final all = await future;
      return _filterSportsDataverseDay(all, day);
    } catch (_) {
      _sportsDataverseCsvCache.remove(season);
      rethrow;
    }
  }

  static List<Match> _filterSportsDataverseDay(List<Match> all, DateTime day) {
    final start = DateTime(day.year, day.month, day.day);
    final end = start.add(const Duration(days: 1));
    return all.where((m) => !m.start.isBefore(start) && m.start.isBefore(end)).toList();
  }

  /// CSV reader supporting quoted cells, commas, escaped quotes and CRLF rows.
  static List<List<String>> _parseSportsDataverseCsv(String input) {
    final rows = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var quoted = false;
    for (var i = 0; i < input.length; i++) {
      final char = input[i];
      if (quoted) {
        if (char == '"' && i + 1 < input.length && input[i + 1] == '"') {
          cell.write('"');
          i++;
        } else if (char == '"') {
          quoted = false;
        } else {
          cell.write(char);
        }
      } else if (char == '"' && cell.isEmpty) {
        quoted = true;
      } else if (char == ',') {
        row.add(cell.toString().trim());
        cell.clear();
      } else if (char == '\n') {
        row.add(cell.toString().trim().replaceAll(RegExp(r'\\r  static Future<Map<String, dynamic>> _nbaOfficialSchedule() async {
    final hit = _nbaOfficialScheduleCache;
    if (hit != null && DateTime.now().difference(hit.$1) < const Duration(minutes: 30)) {
      return hit.$2;
    }
    final future = () async {
      final uri = Uri.parse(
        'https://cdn.nba.com/static/json/staticData/scheduleLeagueV2.json',
      );
      final response = await http.get(uri, headers: const {
        'Accept': 'application/json, text/plain, */*',
        'Accept-Language': 'en-US,en;q=0.9',
        'User-Agent': 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36',
        'sec-ch-ua': '"Chromium";v="140", "Google Chrome";v="140", "Not=A?Brand";v="24"',
        'sec-ch-ua-mobile': '?1',
        'sec-ch-ua-platform': '"Android"',
        'Sec-Fetch-Site': 'same-site',
        'Sec-Fetch-Mode': 'cors',
        'Sec-Fetch-Dest': 'empty',
        'Origin': 'https://www.nba.com',
        'Referer': 'https://www.nba.com/',
      }).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw StateError('NBA schedule HTTP ${response.statusCode}');
      }
      // Akamai may return an HTML access-denied page with HTTP 200. Reject it
      // explicitly so the fallback path is used instead of treating it as JSON.
      final contentType = response.headers['content-type']?.toLowerCase() ?? '';
      if (contentType.contains('text/html') ||
          !response.body.trimLeft().startsWith('{')) {
        throw const FormatException('NBA schedule returned non-JSON content');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> ||
          decoded['leagueSchedule'] is! Map<String, dynamic> ||
          (decoded['leagueSchedule'] as Map<String, dynamic>)['gameDates'] is! List) {
        throw const FormatException('Unexpected NBA schedule response');
      }
      return decoded;
    }();
    _nbaOfficialScheduleCache = (DateTime.now(), future);
    try {
      return await future;
    } catch (_) {
      _nbaOfficialScheduleCache = null;
      rethrow;
    }
  }

  /// Parse the official NBA season feed and return games falling on the phone's local day.
  static Future<List<Match>> _nbaOfficialScheduleMatches(DateTime day) async {
    final nba = leagues.firstWhere((l) => l.path == 'basketball/nba');
    final body = await _nbaOfficialSchedule();
    _successfulLeagueResponses++;
    final leagueSchedule = body['leagueSchedule'] as Map<String, dynamic>;
    final dateBlocks = leagueSchedule['gameDates'] as List? ?? const [];
    final start = DateTime(day.year, day.month, day.day);
    final end = start.add(const Duration(days: 1));
    final matches = <Match>[];

    Map<String, dynamic>? asMap(Object? value) =>
        value is Map ? Map<String, dynamic>.from(value) : null;

    for (final blockValue in dateBlocks) {
      final block = asMap(blockValue);
      if (block == null) continue;
      final games = block['games'] as List? ?? const [];
      for (final gameValue in games) {
        final game = asMap(gameValue);
        if (game == null) continue;
        final dateValue = (game['gameDateTimeUTC'] ??
                game['gameDateTimeEst'] ??
                game['gameDate'])
            ?.toString();
        if (dateValue == null || dateValue.isEmpty) continue;
        final parsedDate = DateTime.tryParse(dateValue);
        if (parsedDate == null) continue;
        final gameStart = parsedDate.toLocal();
        if (gameStart.isBefore(start) || !gameStart.isBefore(end)) continue;

        final homeData = asMap(game['homeTeam']);
        final awayData = asMap(game['awayTeam']);
        if (homeData == null || awayData == null) continue;

        String teamName(Map<String, dynamic> team) {
          final city = (team['teamCity'] ?? '').toString().trim();
          final name = (team['teamName'] ?? team['teamNickname'] ?? '').toString().trim();
          final combined = '$city $name'.trim();
          return combined.isEmpty
              ? (team['teamTricode'] ?? 'TBD').toString()
              : combined;
        }

        Team makeTeam(Map<String, dynamic> team) {
          final name = teamName(team);
          final rawScore = team['score'];
          final status = int.tryParse(game['gameStatus']?.toString() ?? '') ?? 1;
          return Team(
            name: name,
            short: (team['teamTricode'] ?? name).toString(),
            logo: team['teamLogo']?.toString(),
            score: status == 1 || rawScore == null || rawScore.toString().isEmpty
                ? null
                : rawScore.toString(),
          );
        }

        final statusCode = int.tryParse(game['gameStatus']?.toString() ?? '') ?? 1;
        final statusText = (game['gameStatusText'] ?? 'Scheduled').toString();
        final state = statusCode == 2
            ? MatchState.live
            : statusCode >= 3
                ? MatchState.finished
                : MatchState.upcoming;
        final id = (game['gameId'] ?? game['gameCode'] ??
                '${gameStart.toIso8601String()}-${game['gameSequence'] ?? ''}')
            .toString();
        final home = makeTeam(homeData);
        final away = makeTeam(awayData);
        matches.add(Match(
          id: 'nba/$id',
          league: nba,
          leagueLogo: null,
          name: '${away.name} at ${home.name}',
          start: gameStart,
          state: state,
          status: statusText,
          home: home,
          away: away,
          broadcasts: const [],
          venue: (asMap(game['arena'])?['arenaName'] ??
                  asMap(game['venue'])?['name'])
              ?.toString(),
        ));
      }
    }
    matches.sort((a, b) => a.start.compareTo(b.start));
    return matches;
  }

  static Future<Map<String, dynamic>?> _sportsBlazeGet(
    String url,
    Map<String, (DateTime, Future<Map<String, dynamic>?>)> cache,
    String key,    Duration ttl,
  ) async {
    final hit = cache[key];
    if (hit != null && DateTime.now().difference(hit.$1) < ttl) return hit.$2;
    final future = () async {
      final response = await http.get(Uri.parse(url), headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) throw StateError('SportsBlaze HTTP ${response.statusCode}');
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException('Invalid SportsBlaze response');
      return decoded;
    }();
    cache[key] = (DateTime.now(), future);
    try {
      return await future;
    } catch (_) {
      cache.remove(key);
      rethrow;
    }
  }

  static int _sportsBlazeSeasonYear(String leagueId, DateTime day) {
    if (leagueId == 'mlb') return day.month <= 2 ? day.year - 1 : day.year;
    final seasonStartsByNow = leagueId == 'nfl' ? day.month >= 8 : day.month >= 9;
    return seasonStartsByNow ? day.year : day.year - 1;
  }

  static Future<List<Match>> _sportsBlazeMatches(League league, DateTime day) async {
    final id = _sportsBlazeId(league);
    if (id == null) return const [];
    try {
      final season = _sportsBlazeSeasonYear(id, day);
      Map<String, dynamic>? schedule;
      try {
        schedule = await _sportsBlazeGet(
          'https://cache.sportsblaze.com/schedule/$id/$season',
          _sportsBlazeScheduleCache,
          '$id-$season',
          const Duration(hours: 8),
        );
      } catch (error) {
        // Still try the daily feed: it can contain the active game's score even
        // when the season schedule endpoint is temporarily unavailable.
        lastError ??= '${league.name}: SportsBlaze schedule unavailable: $error';
      }
      final localStart = DateTime(day.year, day.month, day.day);
      final dateKeys = [
        localStart.subtract(const Duration(days: 1)),
        localStart,
        localStart.add(const Duration(days: 1)),
      ].map((d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}').toList();
      final dailyBodies = await Future.wait([
        for (final date in dateKeys)
          _sportsBlazeGet(
            'https://cache.sportsblaze.com/boxscores/$id/$date',
            _sportsBlazeDailyCache,
            '$id-$date',
            dateKeys[1] == date ? const Duration(seconds: 40) : const Duration(minutes: 3),
          ).catchError((_) => null),
      ]);

      final byId = <String, Map<String, dynamic>>{};
      void collect(Map<String, dynamic>? body) {
        if (body == null) return;
        _successfulLeagueResponses++;
        final events = body['events'] ?? body['games'];
        if (events is! List) return;
        for (final item in events) {
          if (item is! Map) continue;
          final event = Map<String, dynamic>.from(item);
          final eventId = event['id']?.toString();
          if (eventId == null || eventId.isEmpty) continue;
          byId[eventId] = {...?byId[eventId], ...event};
        }
      }
      collect(schedule);
      for (final body in dailyBodies) {
        collect(body);
      }

      final start = DateTime(day.year, day.month, day.day);
      final end = start.add(const Duration(days: 1));
      final matches = <Match>[];
      for (final event in byId.values) {
        final match = _parseSportsBlaze(league, event);
        if (match != null && !match.start.isBefore(start) && match.start.isBefore(end)) matches.add(match);
      }
      matches.sort((a, b) => a.start.compareTo(b.start));
      return matches;
    } catch (error) {
      lastError ??= '${league.name}: SportsBlaze fallback failed: $error';
      return const [];
    }
  }

  static Match? _parseSportsBlaze(League league, Map<String, dynamic> event) {
    try {
      final teams = event['teams'] as Map?;
      if (teams == null) return null;
      final awayData = teams['away'] as Map?;
      final homeData = teams['home'] as Map?;
      if (awayData == null || homeData == null) return null;
      Map<String, dynamic> mapOf(Object? value) =>
          value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
      Team buildTeam(Map data, String side) {
        final name = (data['name'] ?? data['displayName'] ?? data['abbreviation'] ?? 'TBD').toString();
        final total = mapOf(mapOf(event['scores'])['total']);
        return Team(
          name: name,
          short: (data['abbreviation'] ?? name).toString(),
          logo: data['logo']?.toString(),
          score: total[side]?.toString(),
        );
      }
      final dateValue = event['date']?.toString();
      if (dateValue == null || dateValue.isEmpty) return null;
      final start = DateTime.parse(dateValue).toLocal();
      final status = (event['status'] ?? (event['live'] == true ? 'In Progress' : 'Scheduled')).toString();
      final normalized = status.toLowerCase();
      final isLive = event['live'] == true || normalized.contains('progress') ||
          normalized.contains('live') || normalized.contains('quarter') || normalized.contains('period');
      final isFinished = normalized.contains('final') || normalized.contains('finished') ||
          normalized == 'ft' || normalized.contains('complete');
      final state = isLive ? MatchState.live : isFinished ? MatchState.finished : MatchState.upcoming;
      final away = buildTeam(awayData, 'away');
      final home = buildTeam(homeData, 'home');
      final id = event['id']?.toString() ?? '${start.toIso8601String()}-${away.name}-${home.name}';
      return Match(
        id: 'sportsblaze/${league.path}/$id',
        league: league,
        leagueLogo: null,
        name: '${away.name} at ${home.name}',
        start: start,
        state: state,
        status: status,
        home: home,
        away: away,
        broadcasts: const [],
      );
    } catch (_) {
      return null;
    }
  }

  static String? _leagueLogo(Map<String, dynamic> body) {
    final ls = body['leagues'] as List?;
    final logos = (ls == null || ls.isEmpty) ? null : (ls.first as Map)['logos'] as List?;
    return (logos == null || logos.isEmpty) ? null : (logos.first as Map)['href'] as String?;
  }

  static Match? _parse(League l, Map<String, dynamic> e, String? leagueLogo) {
    try {
      final comp = (e['competitions'] as List).first as Map<String, dynamic>;
      final status = (e['status'] ?? comp['status']) as Map<String, dynamic>;
      final type = status['type'] as Map<String, dynamic>;
      final state = switch (type['state']) { 'in' => MatchState.live, 'post' => MatchState.finished, _ => MatchState.upcoming };
      Team? team(Map<String, dynamic> c) {
        final t = (c['team'] ?? c['athlete']) as Map<String, dynamic>?;
        if (t == null) return null;
        return Team(
          name: (t['shortDisplayName'] ?? t['displayName'] ?? t['name'] ?? '') as String,
          short: (t['abbreviation'] ?? t['shortDisplayName'] ?? '') as String,
          logo: (t['logo'] ?? ((t['logos'] as List?)?.firstOrNull as Map?)?['href'] ?? (t['flag'] as Map?)?['href']) as String?,
          score: state == MatchState.upcoming ? null : c['score']?.toString(),
        );
      }

      final cs = (comp['competitors'] as List? ?? const []).cast<Map<String, dynamic>>();
      final home = l.eventMode ? null : cs.where((c) => c['homeAway'] == 'home').firstOrNull;
      final away = l.eventMode ? null : cs.where((c) => c['homeAway'] == 'away').firstOrNull;
      final broadcasts = <String>{
        for (final b in (comp['broadcasts'] as List? ?? const [])) ...((b as Map)['names'] as List? ?? const []).cast<String>(),
        for (final g in (comp['geoBroadcasts'] as List? ?? const []))
          if (((g as Map)['media'] as Map?)?['shortName'] is String) (g['media'] as Map)['shortName'] as String,
      }.toList();
      final venue = (comp['venue'] as Map?)?['fullName'] as String?;
      return Match(
        id: '${l.path}/${e['id']}',
        league: l,
        leagueLogo: leagueLogo,
        name: (e['name'] ?? e['shortName'] ?? '') as String,
        start: DateTime.parse(e['date'] as String).toLocal(),
        state: state,
        status: (type['shortDetail'] ?? type['detail'] ?? '') as String,
        home: home == null ? null : team(home),
        away: away == null ? null : team(away),
        broadcasts: broadcasts,
        venue: venue,
      );
    } catch (_) {
      return null;
    }
  }
}

// ───────── broadcaster name → Live TV channel ─────────

/// ESPN's short names that don't read like the channel they are.
const _aliases = {
  'nbcsn': 'nbc_sports', 'peacock': 'nbc_sports', 'nbc': 'nbc_sports', 'usa net': 'nbc_sports',
  'nhl net': 'nhl', 'nhl network': 'nhl', 'nfl net': 'nfl', 'nfl network': 'nfl', 'nba tv': 'nba',
  'espn+': 'espn_plus', 'espn plus': 'espn_plus', 'espn deportes': 'espn_deportes', 'espn2': 'espn2', 'espnu': 'espnu',
  'abc': 'espn', 'espn': 'espn', 'cbs': 'cbs_sports', 'cbssn': 'cbs_sports', 'paramount+': 'cbs_sports',
  'fox': 'fox_sports', 'fs1': 'fox_sports', 'fs2': 'fox_sports', 'fox deportes': 'fox_deportes',
  'tnt': 'tnt_sports', 'trutv': 'tnt_sports', 'tele': 'telemundo', 'telemundo': 'telemundo', 'univision': 'univision',
  'tudn': 'tudn', 'apple tv': 'mls', 'mls season pass': 'mls', 'nba league pass': 'nba_league_pass', 'dazn': 'dazn',
  'f1 tv': 'f1', 'ufc fight pass': 'ufc', 'sec network': 'sec_network', 'acc network': 'acc_network', 'btn': 'big_ten_network',
};

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9+ ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

HardcodedChannel? channelById(String id) {
  for (final c in liveChannels) {
    if (c.id == id) return c;
  }
  return null;
}

/// The Live TV channel for a broadcaster name. Unknown broadcasters become a one-off channel
/// that searches portals for that exact name, so tapping still finds a stream.
HardcodedChannel resolveBroadcast(String name) {
  final n = _norm(name);
  final alias = _aliases[n];
  if (alias != null) {
    final c = channelById(alias);
    if (c != null) return c;
  }
  HardcodedChannel? best;
  var bestLen = 0;
  for (final c in liveChannels) {
    if (_norm(c.name) == n || c.keywords.any((k) => _norm(k) == n)) return c;
    for (final k in c.keywords) {
      final nk = _norm(k);
      if (nk.length >= 4 && nk.length > bestLen && (n.contains(nk) || nk.contains(n))) {
        best = c;
        bestLen = nk.length;
      }
    }
  }
  return best ??
      HardcodedChannel(
        id: 'bc_$n',
        name: name,
        short: name.length <= 4 ? name : name.substring(0, 3).toUpperCase(),
        category: 'Broadcast',
        keywords: [n],
        gradient: const [Color(0xFF171A2E), Color(0xFF151515)],
      );
}), ''));
        cell.clear();
        if (row.any((v) => v.isNotEmpty)) rows.add(row);
        row = <String>[];
      } else {
        cell.write(char);
      }
    }
    if (cell.isNotEmpty || row.isNotEmpty) {
      row.add(cell.toString().trim().replaceAll(RegExp(r'\\r  static Future<Map<String, dynamic>> _nbaOfficialSchedule() async {
    final hit = _nbaOfficialScheduleCache;
    if (hit != null && DateTime.now().difference(hit.$1) < const Duration(minutes: 30)) {
      return hit.$2;
    }
    final future = () async {
      final uri = Uri.parse(
        'https://cdn.nba.com/static/json/staticData/scheduleLeagueV2.json',
      );
      final response = await http.get(uri, headers: const {
        'Accept': 'application/json, text/plain, */*',
        'Accept-Language': 'en-US,en;q=0.9',
        'User-Agent': 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36',
        'sec-ch-ua': '"Chromium";v="140", "Google Chrome";v="140", "Not=A?Brand";v="24"',
        'sec-ch-ua-mobile': '?1',
        'sec-ch-ua-platform': '"Android"',
        'Sec-Fetch-Site': 'same-site',
        'Sec-Fetch-Mode': 'cors',
        'Sec-Fetch-Dest': 'empty',
        'Origin': 'https://www.nba.com',
        'Referer': 'https://www.nba.com/',
      }).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw StateError('NBA schedule HTTP ${response.statusCode}');
      }
      // Akamai may return an HTML access-denied page with HTTP 200. Reject it
      // explicitly so the fallback path is used instead of treating it as JSON.
      final contentType = response.headers['content-type']?.toLowerCase() ?? '';
      if (contentType.contains('text/html') ||
          !response.body.trimLeft().startsWith('{')) {
        throw const FormatException('NBA schedule returned non-JSON content');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> ||
          decoded['leagueSchedule'] is! Map<String, dynamic> ||
          (decoded['leagueSchedule'] as Map<String, dynamic>)['gameDates'] is! List) {
        throw const FormatException('Unexpected NBA schedule response');
      }
      return decoded;
    }();
    _nbaOfficialScheduleCache = (DateTime.now(), future);
    try {
      return await future;
    } catch (_) {
      _nbaOfficialScheduleCache = null;
      rethrow;
    }
  }

  /// Parse the official NBA season feed and return games falling on the phone's local day.
  static Future<List<Match>> _nbaOfficialScheduleMatches(DateTime day) async {
    final nba = leagues.firstWhere((l) => l.path == 'basketball/nba');
    final body = await _nbaOfficialSchedule();
    _successfulLeagueResponses++;
    final leagueSchedule = body['leagueSchedule'] as Map<String, dynamic>;
    final dateBlocks = leagueSchedule['gameDates'] as List? ?? const [];
    final start = DateTime(day.year, day.month, day.day);
    final end = start.add(const Duration(days: 1));
    final matches = <Match>[];

    Map<String, dynamic>? asMap(Object? value) =>
        value is Map ? Map<String, dynamic>.from(value) : null;

    for (final blockValue in dateBlocks) {
      final block = asMap(blockValue);
      if (block == null) continue;
      final games = block['games'] as List? ?? const [];
      for (final gameValue in games) {
        final game = asMap(gameValue);
        if (game == null) continue;
        final dateValue = (game['gameDateTimeUTC'] ??
                game['gameDateTimeEst'] ??
                game['gameDate'])
            ?.toString();
        if (dateValue == null || dateValue.isEmpty) continue;
        final parsedDate = DateTime.tryParse(dateValue);
        if (parsedDate == null) continue;
        final gameStart = parsedDate.toLocal();
        if (gameStart.isBefore(start) || !gameStart.isBefore(end)) continue;

        final homeData = asMap(game['homeTeam']);
        final awayData = asMap(game['awayTeam']);
        if (homeData == null || awayData == null) continue;

        String teamName(Map<String, dynamic> team) {
          final city = (team['teamCity'] ?? '').toString().trim();
          final name = (team['teamName'] ?? team['teamNickname'] ?? '').toString().trim();
          final combined = '$city $name'.trim();
          return combined.isEmpty
              ? (team['teamTricode'] ?? 'TBD').toString()
              : combined;
        }

        Team makeTeam(Map<String, dynamic> team) {
          final name = teamName(team);
          final rawScore = team['score'];
          final status = int.tryParse(game['gameStatus']?.toString() ?? '') ?? 1;
          return Team(
            name: name,
            short: (team['teamTricode'] ?? name).toString(),
            logo: team['teamLogo']?.toString(),
            score: status == 1 || rawScore == null || rawScore.toString().isEmpty
                ? null
                : rawScore.toString(),
          );
        }

        final statusCode = int.tryParse(game['gameStatus']?.toString() ?? '') ?? 1;
        final statusText = (game['gameStatusText'] ?? 'Scheduled').toString();
        final state = statusCode == 2
            ? MatchState.live
            : statusCode >= 3
                ? MatchState.finished
                : MatchState.upcoming;
        final id = (game['gameId'] ?? game['gameCode'] ??
                '${gameStart.toIso8601String()}-${game['gameSequence'] ?? ''}')
            .toString();
        final home = makeTeam(homeData);
        final away = makeTeam(awayData);
        matches.add(Match(
          id: 'nba/$id',
          league: nba,
          leagueLogo: null,
          name: '${away.name} at ${home.name}',
          start: gameStart,
          state: state,
          status: statusText,
          home: home,
          away: away,
          broadcasts: const [],
          venue: (asMap(game['arena'])?['arenaName'] ??
                  asMap(game['venue'])?['name'])
              ?.toString(),
        ));
      }
    }
    matches.sort((a, b) => a.start.compareTo(b.start));
    return matches;
  }

  static Future<Map<String, dynamic>?> _sportsBlazeGet(
    String url,
    Map<String, (DateTime, Future<Map<String, dynamic>?>)> cache,
    String key,    Duration ttl,
  ) async {
    final hit = cache[key];
    if (hit != null && DateTime.now().difference(hit.$1) < ttl) return hit.$2;
    final future = () async {
      final response = await http.get(Uri.parse(url), headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) throw StateError('SportsBlaze HTTP ${response.statusCode}');
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException('Invalid SportsBlaze response');
      return decoded;
    }();
    cache[key] = (DateTime.now(), future);
    try {
      return await future;
    } catch (_) {
      cache.remove(key);
      rethrow;
    }
  }

  static int _sportsBlazeSeasonYear(String leagueId, DateTime day) {
    if (leagueId == 'mlb') return day.month <= 2 ? day.year - 1 : day.year;
    final seasonStartsByNow = leagueId == 'nfl' ? day.month >= 8 : day.month >= 9;
    return seasonStartsByNow ? day.year : day.year - 1;
  }

  static Future<List<Match>> _sportsBlazeMatches(League league, DateTime day) async {
    final id = _sportsBlazeId(league);
    if (id == null) return const [];
    try {
      final season = _sportsBlazeSeasonYear(id, day);
      Map<String, dynamic>? schedule;
      try {
        schedule = await _sportsBlazeGet(
          'https://cache.sportsblaze.com/schedule/$id/$season',
          _sportsBlazeScheduleCache,
          '$id-$season',
          const Duration(hours: 8),
        );
      } catch (error) {
        // Still try the daily feed: it can contain the active game's score even
        // when the season schedule endpoint is temporarily unavailable.
        lastError ??= '${league.name}: SportsBlaze schedule unavailable: $error';
      }
      final localStart = DateTime(day.year, day.month, day.day);
      final dateKeys = [
        localStart.subtract(const Duration(days: 1)),
        localStart,
        localStart.add(const Duration(days: 1)),
      ].map((d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}').toList();
      final dailyBodies = await Future.wait([
        for (final date in dateKeys)
          _sportsBlazeGet(
            'https://cache.sportsblaze.com/boxscores/$id/$date',
            _sportsBlazeDailyCache,
            '$id-$date',
            dateKeys[1] == date ? const Duration(seconds: 40) : const Duration(minutes: 3),
          ).catchError((_) => null),
      ]);

      final byId = <String, Map<String, dynamic>>{};
      void collect(Map<String, dynamic>? body) {
        if (body == null) return;
        _successfulLeagueResponses++;
        final events = body['events'] ?? body['games'];
        if (events is! List) return;
        for (final item in events) {
          if (item is! Map) continue;
          final event = Map<String, dynamic>.from(item);
          final eventId = event['id']?.toString();
          if (eventId == null || eventId.isEmpty) continue;
          byId[eventId] = {...?byId[eventId], ...event};
        }
      }
      collect(schedule);
      for (final body in dailyBodies) {
        collect(body);
      }

      final start = DateTime(day.year, day.month, day.day);
      final end = start.add(const Duration(days: 1));
      final matches = <Match>[];
      for (final event in byId.values) {
        final match = _parseSportsBlaze(league, event);
        if (match != null && !match.start.isBefore(start) && match.start.isBefore(end)) matches.add(match);
      }
      matches.sort((a, b) => a.start.compareTo(b.start));
      return matches;
    } catch (error) {
      lastError ??= '${league.name}: SportsBlaze fallback failed: $error';
      return const [];
    }
  }

  static Match? _parseSportsBlaze(League league, Map<String, dynamic> event) {
    try {
      final teams = event['teams'] as Map?;
      if (teams == null) return null;
      final awayData = teams['away'] as Map?;
      final homeData = teams['home'] as Map?;
      if (awayData == null || homeData == null) return null;
      Map<String, dynamic> mapOf(Object? value) =>
          value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
      Team buildTeam(Map data, String side) {
        final name = (data['name'] ?? data['displayName'] ?? data['abbreviation'] ?? 'TBD').toString();
        final total = mapOf(mapOf(event['scores'])['total']);
        return Team(
          name: name,
          short: (data['abbreviation'] ?? name).toString(),
          logo: data['logo']?.toString(),
          score: total[side]?.toString(),
        );
      }
      final dateValue = event['date']?.toString();
      if (dateValue == null || dateValue.isEmpty) return null;
      final start = DateTime.parse(dateValue).toLocal();
      final status = (event['status'] ?? (event['live'] == true ? 'In Progress' : 'Scheduled')).toString();
      final normalized = status.toLowerCase();
      final isLive = event['live'] == true || normalized.contains('progress') ||
          normalized.contains('live') || normalized.contains('quarter') || normalized.contains('period');
      final isFinished = normalized.contains('final') || normalized.contains('finished') ||
          normalized == 'ft' || normalized.contains('complete');
      final state = isLive ? MatchState.live : isFinished ? MatchState.finished : MatchState.upcoming;
      final away = buildTeam(awayData, 'away');
      final home = buildTeam(homeData, 'home');
      final id = event['id']?.toString() ?? '${start.toIso8601String()}-${away.name}-${home.name}';
      return Match(
        id: 'sportsblaze/${league.path}/$id',
        league: league,
        leagueLogo: null,
        name: '${away.name} at ${home.name}',
        start: start,
        state: state,
        status: status,
        home: home,
        away: away,
        broadcasts: const [],
      );
    } catch (_) {
      return null;
    }
  }

  static String? _leagueLogo(Map<String, dynamic> body) {
    final ls = body['leagues'] as List?;
    final logos = (ls == null || ls.isEmpty) ? null : (ls.first as Map)['logos'] as List?;
    return (logos == null || logos.isEmpty) ? null : (logos.first as Map)['href'] as String?;
  }

  static Match? _parse(League l, Map<String, dynamic> e, String? leagueLogo) {
    try {
      final comp = (e['competitions'] as List).first as Map<String, dynamic>;
      final status = (e['status'] ?? comp['status']) as Map<String, dynamic>;
      final type = status['type'] as Map<String, dynamic>;
      final state = switch (type['state']) { 'in' => MatchState.live, 'post' => MatchState.finished, _ => MatchState.upcoming };
      Team? team(Map<String, dynamic> c) {
        final t = (c['team'] ?? c['athlete']) as Map<String, dynamic>?;
        if (t == null) return null;
        return Team(
          name: (t['shortDisplayName'] ?? t['displayName'] ?? t['name'] ?? '') as String,
          short: (t['abbreviation'] ?? t['shortDisplayName'] ?? '') as String,
          logo: (t['logo'] ?? ((t['logos'] as List?)?.firstOrNull as Map?)?['href'] ?? (t['flag'] as Map?)?['href']) as String?,
          score: state == MatchState.upcoming ? null : c['score']?.toString(),
        );
      }

      final cs = (comp['competitors'] as List? ?? const []).cast<Map<String, dynamic>>();
      final home = l.eventMode ? null : cs.where((c) => c['homeAway'] == 'home').firstOrNull;
      final away = l.eventMode ? null : cs.where((c) => c['homeAway'] == 'away').firstOrNull;
      final broadcasts = <String>{
        for (final b in (comp['broadcasts'] as List? ?? const [])) ...((b as Map)['names'] as List? ?? const []).cast<String>(),
        for (final g in (comp['geoBroadcasts'] as List? ?? const []))
          if (((g as Map)['media'] as Map?)?['shortName'] is String) (g['media'] as Map)['shortName'] as String,
      }.toList();
      final venue = (comp['venue'] as Map?)?['fullName'] as String?;
      return Match(
        id: '${l.path}/${e['id']}',
        league: l,
        leagueLogo: leagueLogo,
        name: (e['name'] ?? e['shortName'] ?? '') as String,
        start: DateTime.parse(e['date'] as String).toLocal(),
        state: state,
        status: (type['shortDetail'] ?? type['detail'] ?? '') as String,
        home: home == null ? null : team(home),
        away: away == null ? null : team(away),
        broadcasts: broadcasts,
        venue: venue,
      );
    } catch (_) {
      return null;
    }
  }
}

// ───────── broadcaster name → Live TV channel ─────────

/// ESPN's short names that don't read like the channel they are.
const _aliases = {
  'nbcsn': 'nbc_sports', 'peacock': 'nbc_sports', 'nbc': 'nbc_sports', 'usa net': 'nbc_sports',
  'nhl net': 'nhl', 'nhl network': 'nhl', 'nfl net': 'nfl', 'nfl network': 'nfl', 'nba tv': 'nba',
  'espn+': 'espn_plus', 'espn plus': 'espn_plus', 'espn deportes': 'espn_deportes', 'espn2': 'espn2', 'espnu': 'espnu',
  'abc': 'espn', 'espn': 'espn', 'cbs': 'cbs_sports', 'cbssn': 'cbs_sports', 'paramount+': 'cbs_sports',
  'fox': 'fox_sports', 'fs1': 'fox_sports', 'fs2': 'fox_sports', 'fox deportes': 'fox_deportes',
  'tnt': 'tnt_sports', 'trutv': 'tnt_sports', 'tele': 'telemundo', 'telemundo': 'telemundo', 'univision': 'univision',
  'tudn': 'tudn', 'apple tv': 'mls', 'mls season pass': 'mls', 'nba league pass': 'nba_league_pass', 'dazn': 'dazn',
  'f1 tv': 'f1', 'ufc fight pass': 'ufc', 'sec network': 'sec_network', 'acc network': 'acc_network', 'btn': 'big_ten_network',
};

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9+ ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

HardcodedChannel? channelById(String id) {
  for (final c in liveChannels) {
    if (c.id == id) return c;
  }
  return null;
}

/// The Live TV channel for a broadcaster name. Unknown broadcasters become a one-off channel
/// that searches portals for that exact name, so tapping still finds a stream.
HardcodedChannel resolveBroadcast(String name) {
  final n = _norm(name);
  final alias = _aliases[n];
  if (alias != null) {
    final c = channelById(alias);
    if (c != null) return c;
  }
  HardcodedChannel? best;
  var bestLen = 0;
  for (final c in liveChannels) {
    if (_norm(c.name) == n || c.keywords.any((k) => _norm(k) == n)) return c;
    for (final k in c.keywords) {
      final nk = _norm(k);
      if (nk.length >= 4 && nk.length > bestLen && (n.contains(nk) || nk.contains(n))) {
        best = c;
        bestLen = nk.length;
      }
    }
  }
  return best ??
      HardcodedChannel(
        id: 'bc_$n',
        name: name,
        short: name.length <= 4 ? name : name.substring(0, 3).toUpperCase(),
        category: 'Broadcast',
        keywords: [n],
        gradient: const [Color(0xFF171A2E), Color(0xFF151515)],
      );
}), ''));
      rows.add(row);
    }
    return rows;
  }

  /// Official NBA season schedule. Cached because the CDN publishes the full season.
  static Future<Map<String, dynamic>> _nbaOfficialSchedule() async {
    final hit = _nbaOfficialScheduleCache;
    if (hit != null && DateTime.now().difference(hit.$1) < const Duration(minutes: 30)) {
      return hit.$2;
    }
    final future = () async {
      final uri = Uri.parse(
        'https://cdn.nba.com/static/json/staticData/scheduleLeagueV2.json',
      );
      final response = await http.get(uri, headers: const {
        'Accept': 'application/json, text/plain, */*',
        'Accept-Language': 'en-US,en;q=0.9',
        'User-Agent': 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36',
        'sec-ch-ua': '"Chromium";v="140", "Google Chrome";v="140", "Not=A?Brand";v="24"',
        'sec-ch-ua-mobile': '?1',
        'sec-ch-ua-platform': '"Android"',
        'Sec-Fetch-Site': 'same-site',
        'Sec-Fetch-Mode': 'cors',
        'Sec-Fetch-Dest': 'empty',
        'Origin': 'https://www.nba.com',
        'Referer': 'https://www.nba.com/',
      }).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw StateError('NBA schedule HTTP ${response.statusCode}');
      }
      // Akamai may return an HTML access-denied page with HTTP 200. Reject it
      // explicitly so the fallback path is used instead of treating it as JSON.
      final contentType = response.headers['content-type']?.toLowerCase() ?? '';
      if (contentType.contains('text/html') ||
          !response.body.trimLeft().startsWith('{')) {
        throw const FormatException('NBA schedule returned non-JSON content');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic> ||
          decoded['leagueSchedule'] is! Map<String, dynamic> ||
          (decoded['leagueSchedule'] as Map<String, dynamic>)['gameDates'] is! List) {
        throw const FormatException('Unexpected NBA schedule response');
      }
      return decoded;
    }();
    _nbaOfficialScheduleCache = (DateTime.now(), future);
    try {
      return await future;
    } catch (_) {
      _nbaOfficialScheduleCache = null;
      rethrow;
    }
  }

  /// Parse the official NBA season feed and return games falling on the phone's local day.
  static Future<List<Match>> _nbaOfficialScheduleMatches(DateTime day) async {
    final nba = leagues.firstWhere((l) => l.path == 'basketball/nba');
    final body = await _nbaOfficialSchedule();
    _successfulLeagueResponses++;
    final leagueSchedule = body['leagueSchedule'] as Map<String, dynamic>;
    final dateBlocks = leagueSchedule['gameDates'] as List? ?? const [];
    final start = DateTime(day.year, day.month, day.day);
    final end = start.add(const Duration(days: 1));
    final matches = <Match>[];

    Map<String, dynamic>? asMap(Object? value) =>
        value is Map ? Map<String, dynamic>.from(value) : null;

    for (final blockValue in dateBlocks) {
      final block = asMap(blockValue);
      if (block == null) continue;
      final games = block['games'] as List? ?? const [];
      for (final gameValue in games) {
        final game = asMap(gameValue);
        if (game == null) continue;
        final dateValue = (game['gameDateTimeUTC'] ??
                game['gameDateTimeEst'] ??
                game['gameDate'])
            ?.toString();
        if (dateValue == null || dateValue.isEmpty) continue;
        final parsedDate = DateTime.tryParse(dateValue);
        if (parsedDate == null) continue;
        final gameStart = parsedDate.toLocal();
        if (gameStart.isBefore(start) || !gameStart.isBefore(end)) continue;

        final homeData = asMap(game['homeTeam']);
        final awayData = asMap(game['awayTeam']);
        if (homeData == null || awayData == null) continue;

        String teamName(Map<String, dynamic> team) {
          final city = (team['teamCity'] ?? '').toString().trim();
          final name = (team['teamName'] ?? team['teamNickname'] ?? '').toString().trim();
          final combined = '$city $name'.trim();
          return combined.isEmpty
              ? (team['teamTricode'] ?? 'TBD').toString()
              : combined;
        }

        Team makeTeam(Map<String, dynamic> team) {
          final name = teamName(team);
          final rawScore = team['score'];
          final status = int.tryParse(game['gameStatus']?.toString() ?? '') ?? 1;
          return Team(
            name: name,
            short: (team['teamTricode'] ?? name).toString(),
            logo: team['teamLogo']?.toString(),
            score: status == 1 || rawScore == null || rawScore.toString().isEmpty
                ? null
                : rawScore.toString(),
          );
        }

        final statusCode = int.tryParse(game['gameStatus']?.toString() ?? '') ?? 1;
        final statusText = (game['gameStatusText'] ?? 'Scheduled').toString();
        final state = statusCode == 2
            ? MatchState.live
            : statusCode >= 3
                ? MatchState.finished
                : MatchState.upcoming;
        final id = (game['gameId'] ?? game['gameCode'] ??
                '${gameStart.toIso8601String()}-${game['gameSequence'] ?? ''}')
            .toString();
        final home = makeTeam(homeData);
        final away = makeTeam(awayData);
        matches.add(Match(
          id: 'nba/$id',
          league: nba,
          leagueLogo: null,
          name: '${away.name} at ${home.name}',
          start: gameStart,
          state: state,
          status: statusText,
          home: home,
          away: away,
          broadcasts: const [],
          venue: (asMap(game['arena'])?['arenaName'] ??
                  asMap(game['venue'])?['name'])
              ?.toString(),
        ));
      }
    }
    matches.sort((a, b) => a.start.compareTo(b.start));
    return matches;
  }

  static Future<Map<String, dynamic>?> _sportsBlazeGet(
    String url,
    Map<String, (DateTime, Future<Map<String, dynamic>?>)> cache,
    String key,    Duration ttl,
  ) async {
    final hit = cache[key];
    if (hit != null && DateTime.now().difference(hit.$1) < ttl) return hit.$2;
    final future = () async {
      final response = await http.get(Uri.parse(url), headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) throw StateError('SportsBlaze HTTP ${response.statusCode}');
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) throw const FormatException('Invalid SportsBlaze response');
      return decoded;
    }();
    cache[key] = (DateTime.now(), future);
    try {
      return await future;
    } catch (_) {
      cache.remove(key);
      rethrow;
    }
  }

  static int _sportsBlazeSeasonYear(String leagueId, DateTime day) {
    if (leagueId == 'mlb') return day.month <= 2 ? day.year - 1 : day.year;
    final seasonStartsByNow = leagueId == 'nfl' ? day.month >= 8 : day.month >= 9;
    return seasonStartsByNow ? day.year : day.year - 1;
  }

  static Future<List<Match>> _sportsBlazeMatches(League league, DateTime day) async {
    final id = _sportsBlazeId(league);
    if (id == null) return const [];
    try {
      final season = _sportsBlazeSeasonYear(id, day);
      Map<String, dynamic>? schedule;
      try {
        schedule = await _sportsBlazeGet(
          'https://cache.sportsblaze.com/schedule/$id/$season',
          _sportsBlazeScheduleCache,
          '$id-$season',
          const Duration(hours: 8),
        );
      } catch (error) {
        // Still try the daily feed: it can contain the active game's score even
        // when the season schedule endpoint is temporarily unavailable.
        lastError ??= '${league.name}: SportsBlaze schedule unavailable: $error';
      }
      final localStart = DateTime(day.year, day.month, day.day);
      final dateKeys = [
        localStart.subtract(const Duration(days: 1)),
        localStart,
        localStart.add(const Duration(days: 1)),
      ].map((d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}').toList();
      final dailyBodies = await Future.wait([
        for (final date in dateKeys)
          _sportsBlazeGet(
            'https://cache.sportsblaze.com/boxscores/$id/$date',
            _sportsBlazeDailyCache,
            '$id-$date',
            dateKeys[1] == date ? const Duration(seconds: 40) : const Duration(minutes: 3),
          ).catchError((_) => null),
      ]);

      final byId = <String, Map<String, dynamic>>{};
      void collect(Map<String, dynamic>? body) {
        if (body == null) return;
        _successfulLeagueResponses++;
        final events = body['events'] ?? body['games'];
        if (events is! List) return;
        for (final item in events) {
          if (item is! Map) continue;
          final event = Map<String, dynamic>.from(item);
          final eventId = event['id']?.toString();
          if (eventId == null || eventId.isEmpty) continue;
          byId[eventId] = {...?byId[eventId], ...event};
        }
      }
      collect(schedule);
      for (final body in dailyBodies) {
        collect(body);
      }

      final start = DateTime(day.year, day.month, day.day);
      final end = start.add(const Duration(days: 1));
      final matches = <Match>[];
      for (final event in byId.values) {
        final match = _parseSportsBlaze(league, event);
        if (match != null && !match.start.isBefore(start) && match.start.isBefore(end)) matches.add(match);
      }
      matches.sort((a, b) => a.start.compareTo(b.start));
      return matches;
    } catch (error) {
      lastError ??= '${league.name}: SportsBlaze fallback failed: $error';
      return const [];
    }
  }

  static Match? _parseSportsBlaze(League league, Map<String, dynamic> event) {
    try {
      final teams = event['teams'] as Map?;
      if (teams == null) return null;
      final awayData = teams['away'] as Map?;
      final homeData = teams['home'] as Map?;
      if (awayData == null || homeData == null) return null;
      Map<String, dynamic> mapOf(Object? value) =>
          value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
      Team buildTeam(Map data, String side) {
        final name = (data['name'] ?? data['displayName'] ?? data['abbreviation'] ?? 'TBD').toString();
        final total = mapOf(mapOf(event['scores'])['total']);
        return Team(
          name: name,
          short: (data['abbreviation'] ?? name).toString(),
          logo: data['logo']?.toString(),
          score: total[side]?.toString(),
        );
      }
      final dateValue = event['date']?.toString();
      if (dateValue == null || dateValue.isEmpty) return null;
      final start = DateTime.parse(dateValue).toLocal();
      final status = (event['status'] ?? (event['live'] == true ? 'In Progress' : 'Scheduled')).toString();
      final normalized = status.toLowerCase();
      final isLive = event['live'] == true || normalized.contains('progress') ||
          normalized.contains('live') || normalized.contains('quarter') || normalized.contains('period');
      final isFinished = normalized.contains('final') || normalized.contains('finished') ||
          normalized == 'ft' || normalized.contains('complete');
      final state = isLive ? MatchState.live : isFinished ? MatchState.finished : MatchState.upcoming;
      final away = buildTeam(awayData, 'away');
      final home = buildTeam(homeData, 'home');
      final id = event['id']?.toString() ?? '${start.toIso8601String()}-${away.name}-${home.name}';
      return Match(
        id: 'sportsblaze/${league.path}/$id',
        league: league,
        leagueLogo: null,
        name: '${away.name} at ${home.name}',
        start: start,
        state: state,
        status: status,
        home: home,
        away: away,
        broadcasts: const [],
      );
    } catch (_) {
      return null;
    }
  }

  static String? _leagueLogo(Map<String, dynamic> body) {
    final ls = body['leagues'] as List?;
    final logos = (ls == null || ls.isEmpty) ? null : (ls.first as Map)['logos'] as List?;
    return (logos == null || logos.isEmpty) ? null : (logos.first as Map)['href'] as String?;
  }

  static Match? _parse(League l, Map<String, dynamic> e, String? leagueLogo) {
    try {
      final comp = (e['competitions'] as List).first as Map<String, dynamic>;
      final status = (e['status'] ?? comp['status']) as Map<String, dynamic>;
      final type = status['type'] as Map<String, dynamic>;
      final state = switch (type['state']) { 'in' => MatchState.live, 'post' => MatchState.finished, _ => MatchState.upcoming };
      Team? team(Map<String, dynamic> c) {
        final t = (c['team'] ?? c['athlete']) as Map<String, dynamic>?;
        if (t == null) return null;
        return Team(
          name: (t['shortDisplayName'] ?? t['displayName'] ?? t['name'] ?? '') as String,
          short: (t['abbreviation'] ?? t['shortDisplayName'] ?? '') as String,
          logo: (t['logo'] ?? ((t['logos'] as List?)?.firstOrNull as Map?)?['href'] ?? (t['flag'] as Map?)?['href']) as String?,
          score: state == MatchState.upcoming ? null : c['score']?.toString(),
        );
      }

      final cs = (comp['competitors'] as List? ?? const []).cast<Map<String, dynamic>>();
      final home = l.eventMode ? null : cs.where((c) => c['homeAway'] == 'home').firstOrNull;
      final away = l.eventMode ? null : cs.where((c) => c['homeAway'] == 'away').firstOrNull;
      final broadcasts = <String>{
        for (final b in (comp['broadcasts'] as List? ?? const [])) ...((b as Map)['names'] as List? ?? const []).cast<String>(),
        for (final g in (comp['geoBroadcasts'] as List? ?? const []))
          if (((g as Map)['media'] as Map?)?['shortName'] is String) (g['media'] as Map)['shortName'] as String,
      }.toList();
      final venue = (comp['venue'] as Map?)?['fullName'] as String?;
      return Match(
        id: '${l.path}/${e['id']}',
        league: l,
        leagueLogo: leagueLogo,
        name: (e['name'] ?? e['shortName'] ?? '') as String,
        start: DateTime.parse(e['date'] as String).toLocal(),
        state: state,
        status: (type['shortDetail'] ?? type['detail'] ?? '') as String,
        home: home == null ? null : team(home),
        away: away == null ? null : team(away),
        broadcasts: broadcasts,
        venue: venue,
      );
    } catch (_) {
      return null;
    }
  }
}

// ───────── broadcaster name → Live TV channel ─────────

/// ESPN's short names that don't read like the channel they are.
const _aliases = {
  'nbcsn': 'nbc_sports', 'peacock': 'nbc_sports', 'nbc': 'nbc_sports', 'usa net': 'nbc_sports',
  'nhl net': 'nhl', 'nhl network': 'nhl', 'nfl net': 'nfl', 'nfl network': 'nfl', 'nba tv': 'nba',
  'espn+': 'espn_plus', 'espn plus': 'espn_plus', 'espn deportes': 'espn_deportes', 'espn2': 'espn2', 'espnu': 'espnu',
  'abc': 'espn', 'espn': 'espn', 'cbs': 'cbs_sports', 'cbssn': 'cbs_sports', 'paramount+': 'cbs_sports',
  'fox': 'fox_sports', 'fs1': 'fox_sports', 'fs2': 'fox_sports', 'fox deportes': 'fox_deportes',
  'tnt': 'tnt_sports', 'trutv': 'tnt_sports', 'tele': 'telemundo', 'telemundo': 'telemundo', 'univision': 'univision',
  'tudn': 'tudn', 'apple tv': 'mls', 'mls season pass': 'mls', 'nba league pass': 'nba_league_pass', 'dazn': 'dazn',
  'f1 tv': 'f1', 'ufc fight pass': 'ufc', 'sec network': 'sec_network', 'acc network': 'acc_network', 'btn': 'big_ten_network',
};

String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9+ ]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

HardcodedChannel? channelById(String id) {
  for (final c in liveChannels) {
    if (c.id == id) return c;
  }
  return null;
}

/// The Live TV channel for a broadcaster name. Unknown broadcasters become a one-off channel
/// that searches portals for that exact name, so tapping still finds a stream.
HardcodedChannel resolveBroadcast(String name) {
  final n = _norm(name);
  final alias = _aliases[n];
  if (alias != null) {
    final c = channelById(alias);
    if (c != null) return c;
  }
  HardcodedChannel? best;
  var bestLen = 0;
  for (final c in liveChannels) {
    if (_norm(c.name) == n || c.keywords.any((k) => _norm(k) == n)) return c;
    for (final k in c.keywords) {
      final nk = _norm(k);
      if (nk.length >= 4 && nk.length > bestLen && (n.contains(nk) || nk.contains(n))) {
        best = c;
        bestLen = nk.length;
      }
    }
  }
  return best ??
      HardcodedChannel(
        id: 'bc_$n',
        name: name,
        short: name.length <= 4 ? name : name.substring(0, 3).toUpperCase(),
        category: 'Broadcast',
        keywords: [n],
        gradient: const [Color(0xFF171A2E), Color(0xFF151515)],
      );
}