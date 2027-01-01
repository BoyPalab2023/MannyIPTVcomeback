import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter/material.dart';

import '../../data/app_settings.dart';
import '../../core/nav.dart';
import '../../data/live_tv/sports_schedule.dart';
import '../live_tv/match_widgets.dart';
import '../live_tv/matches_view.dart' show MatchPage;
import '../../widgets/media_rows.dart';

/// A compact scoreboard shelf on Home, with the same score cards as Live TV → Matches.
class LiveScoresHomeRow extends StatefulWidget {
  const LiveScoresHomeRow({super.key});

  @override
  State<LiveScoresHomeRow> createState() => _LiveScoresHomeRowState();
}

class _LiveScoresHomeRowState extends State<LiveScoresHomeRow> {
  static const _refreshInterval = Duration(minutes: 2);
  Timer? _refreshTimer;
  int _refreshVersion = 0;
  static const _finishedCacheKey = 'mannyplay.home.sports.finished.v1';

  @override
  void initState() {
    super.initState();
    _refreshTimer = Timer.periodic(_refreshInterval, (_) {
      if (!mounted || !AppSettings.homeSportsScoresEnabled.value) return;
      setState(() => _refreshVersion++);
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Map<String, dynamic> _encodeMatch(Match m) => {
        'id': m.id, 'league': m.league.path, 'leagueLogo': m.leagueLogo, 'name': m.name,
        'start': m.start.toIso8601String(), 'state': m.state.index, 'status': m.status,
        'home': m.home == null ? null : {'name': m.home!.name, 'short': m.home!.short, 'logo': m.home!.logo, 'score': m.home!.score},
        'away': m.away == null ? null : {'name': m.away!.name, 'short': m.away!.short, 'logo': m.away!.logo, 'score': m.away!.score},
        'broadcasts': m.broadcasts, 'venue': m.venue,
      };

  Match? _decodeMatch(Map<String, dynamic> data) {
    final league = leagues.where((l) => l.path == data['league']).firstOrNull;
    if (league == null) return null;
    Team? team(dynamic raw) => raw is Map ? Team(
      name: '${raw['name'] ?? ''}', short: '${raw['short'] ?? ''}',
      logo: raw['logo'] as String?, score: raw['score'] as String?,
    ) : null;
    try {
      return Match(
        id: '${data['id']}', league: league, leagueLogo: data['leagueLogo'] as String?,
        name: '${data['name'] ?? league.name}', start: DateTime.parse('${data['start']}'),
        state: MatchState.values[(data['state'] as num).toInt().clamp(0, MatchState.values.length - 1).toInt()],
        status: '${data['status'] ?? 'FINAL'}', home: team(data['home']), away: team(data['away']),
        broadcasts: (data['broadcasts'] as List? ?? const []).map((e) => '$e').toList(),
        venue: data['venue'] as String?,
      );
    } catch (_) { return null; }
  }

  String _nbaTeamKey(Team team) {
    String clean(String value) => value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final short = clean(team.short);
    // Prefer standard NBA abbreviations such as LAL, BOS and NYK.
    return short.length >= 2 && short.length <= 4 ? short : clean(team.name);
  }

  String _fixtureKey(Match match) {
    if (match.league.path != 'basketball/nba' ||
        match.home == null || match.away == null) {
      return '${match.league.path}|id:${match.id}';
    }
    final start = match.start.toLocal();
    final day = '${start.year.toString().padLeft(4, '0')}-'
        '${start.month.toString().padLeft(2, '0')}-'
        '${start.day.toString().padLeft(2, '0')}';
    final teams = [_nbaTeamKey(match.home!), _nbaTeamKey(match.away!)]..sort();
    return 'basketball/nba|$day|${teams[0]}|${teams[1]}';
  }

  int _statePriority(MatchState state) => switch (state) {
        MatchState.upcoming => 0,
        MatchState.live => 1,
        MatchState.finished => 2,
      };

  Match _mergeFixture(Match current, Match update) {
    final useUpdate = _statePriority(update.state) >= _statePriority(current.state);
    final preferred = useUpdate ? update : current;
    final secondary = useUpdate ? current : update;
    Team? mergeTeam(Team? first, Team? second) {
      if (first == null) return second;
      if (second == null) return first;
      return Team(
        name: first.name.isNotEmpty ? first.name : second.name,
        short: first.short.isNotEmpty ? first.short : second.short,
        logo: first.logo ?? second.logo,
        score: first.score ?? second.score,
      );
    }

    return Match(
      id: preferred.id,
      league: preferred.league,
      leagueLogo: preferred.leagueLogo ?? secondary.leagueLogo,
      name: preferred.name.isNotEmpty ? preferred.name : secondary.name,
      start: preferred.start,
      state: preferred.state,
      status: preferred.status.isNotEmpty ? preferred.status : secondary.status,
      home: mergeTeam(preferred.home, secondary.home),
      away: mergeTeam(preferred.away, secondary.away),
      broadcasts: preferred.broadcasts.isNotEmpty
          ? preferred.broadcasts : secondary.broadcasts,
      venue: preferred.venue ?? secondary.venue,
    );
  }

  Future<List<Match>> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final rawCache = prefs.getString(_finishedCacheKey);
    final cached = <String, Match>{};
    if (rawCache != null) {
      try {
        final decoded = jsonDecode(rawCache);
        if (decoded is List) {
          for (final item in decoded.whereType<Map>()) {
            final m = _decodeMatch(Map<String, dynamic>.from(item));
            if (m != null && m.state == MatchState.finished) {
              final key = _fixtureKey(m);
              cached[key] = cached.containsKey(key)
                  ? _mergeFixture(cached[key]!, m)
                  : m;
            }
          }
        }
      } catch (_) {}
    }

    final today = DateTime.now();
    final tomorrow = DateTime(today.year, today.month, today.day).add(const Duration(days: 1));
    final schedules = await Future.wait([
      SportsSchedule.day(today, refresh: true),
      SportsSchedule.day(tomorrow, refresh: true),
    ]);
    final enabled = <String>{
      if (AppSettings.homeSportsNBA.value) 'basketball/nba',
      if (AppSettings.homeSportsMLB.value) 'baseball/mlb',
      if (AppSettings.homeSportsSoccer.value) 'soccer/',
      if (AppSettings.homeSportsNFL.value) 'football/nfl',
      if (AppSettings.homeSportsNFL.value) 'football/college-football',
      if (AppSettings.homeSportsNHL.value) 'hockey/nhl',
      if (AppSettings.homeSportsMMA.value) 'mma/',
      if (AppSettings.homeSportsMotorsport.value) 'racing/',
    };
    final todayStart = DateTime(today.year, today.month, today.day);
    bool sameDay(DateTime a, DateTime b) =>
        a.year == b.year && a.month == b.month && a.day == b.day;
    final fresh = schedules.expand((items) => items).where((m) {
      final selectedLeague = enabled.any((key) =>
          key.endsWith('/') ? m.league.path.startsWith(key) : m.league.path == key);
      if (!selectedLeague) return false;
      // Keep every NBA fixture scheduled for today visible on Home, even before tip-off.
      // Other leagues retain the existing rule: today's live/final plus tomorrow's fixtures.
      if (m.state != MatchState.upcoming) return true;
      if (m.league.path == 'basketball/nba') {
        return sameDay(m.start, todayStart) || sameDay(m.start, tomorrow);
      }
      return sameDay(m.start, tomorrow);
    }).toList();
    for (final m in fresh.where((m) => m.state == MatchState.finished)) {
      final key = _fixtureKey(m);
      cached[key] = cached.containsKey(key)
          ? _mergeFixture(cached[key]!, m)
          : m;
    }
    // Keep recent final scores locally for offline/reliable Home rendering; bound storage size.
    final finalList = cached.values.toList()
      ..sort((a, b) => b.start.compareTo(a.start));
    await prefs.setString(_finishedCacheKey, jsonEncode(finalList.take(120).map(_encodeMatch).toList()));

    // Merge provider records and persisted finals by fixture identity. NBA
    // providers may assign different IDs to one game; team pairing + local
    // game date prevents an upcoming copy surviving beside its final result.
    final combined = <String, Match>{};
    // Seed with persisted finals, then let the current refresh replace equal-state
    // records so newer score/details win while a Final still outranks Upcoming.
    for (final m in cached.values) {
      final key = _fixtureKey(m);
      combined[key] = combined.containsKey(key)
          ? _mergeFixture(combined[key]!, m)
          : m;
    }
    for (final m in fresh) {
      final key = _fixtureKey(m);
      combined[key] = combined.containsKey(key)
          ? _mergeFixture(combined[key]!, m)
          : m;
    }
    final mode = AppSettings.homeSportsScoreFilter.value;
    final filtered = combined.values.where((m) {
      switch (mode) {
        case 'live':
          return m.state == MatchState.live ||
              (m.league.path == 'basketball/nba' &&
               m.state == MatchState.upcoming &&
               sameDay(m.start, todayStart));
        case 'upcoming':
          return m.state == MatchState.upcoming && sameDay(m.start, tomorrow);
        case 'hideFinished': return m.state != MatchState.finished;
        default: return true;
      }
    }).toList()
      ..sort((a, b) {
        int rank(Match match) => switch (match.state) { MatchState.live => 0, MatchState.upcoming => 1, MatchState.finished => 2 };
        final compare = rank(a).compareTo(rank(b));
        return compare != 0 ? compare : a.start.compareTo(b.start);
      });
    return filtered.take(48).toList();
  }
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([
          AppSettings.homeSportsScoresEnabled,
          AppSettings.homeSportsNBA,
          AppSettings.homeSportsMLB,
          AppSettings.homeSportsSoccer,
          AppSettings.homeSportsNFL,
          AppSettings.homeSportsNHL,
          AppSettings.homeSportsMMA,
          AppSettings.homeSportsMotorsport,
          AppSettings.homeSportsScoreFilter,
        ]),
        builder: (context, _) {
          if (!AppSettings.homeSportsScoresEnabled.value) return const SizedBox.shrink();
          final anyEnabled = AppSettings.homeSportsNBA.value ||
              AppSettings.homeSportsMLB.value ||
              AppSettings.homeSportsSoccer.value ||
              AppSettings.homeSportsNFL.value ||
              AppSettings.homeSportsNHL.value ||
              AppSettings.homeSportsMMA.value ||
              AppSettings.homeSportsMotorsport.value;
          if (!anyEnabled) return const SizedBox.shrink();
          final selectionKey = [
            AppSettings.homeSportsScoresEnabled.value,
            AppSettings.homeSportsNBA.value,
            AppSettings.homeSportsMLB.value,
            AppSettings.homeSportsSoccer.value,
            AppSettings.homeSportsNFL.value,
            AppSettings.homeSportsNHL.value,
            AppSettings.homeSportsMMA.value,
            AppSettings.homeSportsMotorsport.value,
            AppSettings.homeSportsScoreFilter.value,
          ].join('-');
          return Shelf<Match>(
            key: ValueKey('live-scores-$selectionKey-$_refreshVersion'),
            title: 'Live Scores',
            load: _load,
            itemWidth: 260,
            itemHeight: 150,
            maxItems: 24,
            itemBuilder: (context, match, _) => MatchCard(
              match: match,
              showDate: true,
              onTap: () => Navigator.of(context).push(ShellRoute(child: MatchPage(match: match))),
            ),
          );
        },
      );
}
