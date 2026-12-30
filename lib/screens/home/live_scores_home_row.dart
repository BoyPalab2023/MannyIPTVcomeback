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
            if (m != null && m.state == MatchState.finished) cached[m.id] = m;
          }
        }
      } catch (_) {}
    }

    final today = DateTime.now();
    final schedules = await Future.wait([
      SportsSchedule.day(today, refresh: true),
      SportsSchedule.day(today.add(const Duration(days: 1)), refresh: true),
      SportsSchedule.day(today.add(const Duration(days: 2)), refresh: true),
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
    final fresh = schedules.expand((items) => items).where((m) => enabled.any((key) =>
        key.endsWith('/') ? m.league.path.startsWith(key) : m.league.path == key)).toList();
    for (final m in fresh.where((m) => m.state == MatchState.finished)) {
      cached[m.id] = m;
    }
    // Keep recent final scores locally for offline/reliable Home rendering; bound storage size.
    final finalList = cached.values.toList()
      ..sort((a, b) => b.start.compareTo(a.start));
    await prefs.setString(_finishedCacheKey, jsonEncode(finalList.take(120).map(_encodeMatch).toList()));

    final combined = <String, Match>{for (final m in fresh) m.id: m};
    for (final m in cached.values) { combined.putIfAbsent(m.id, () => m); }
    final mode = AppSettings.homeSportsScoreFilter.value;
    final filtered = combined.values.where((m) {
      switch (mode) {
        case 'live': return m.state == MatchState.live;
        case 'upcoming': return m.state == MatchState.upcoming;
        case 'hideFinished': return m.state != MatchState.finished;
        default: return true;
      }
    }).toList()
      ..sort((a, b) {
        final rank = (Match m) => switch (m.state) { MatchState.live => 0, MatchState.upcoming => 1, MatchState.finished => 2 };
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
            titleWidget: Row(mainAxisSize: MainAxisSize.min, children: [
              const Text('Live Scores'),
              const SizedBox(width: 8),
              PopupMenuButton<String>(
                tooltip: 'Filter scores',
                initialValue: AppSettings.homeSportsScoreFilter.value,
                onSelected: (value) { AppSettings.homeSportsScoreFilter.set(value); setState(() => _refreshVersion++); },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'all', child: Text('Show All')),
                  PopupMenuItem(value: 'live', child: Text('Live Only')),
                  PopupMenuItem(value: 'upcoming', child: Text('Upcoming Only')),
                  PopupMenuItem(value: 'hideFinished', child: Text('Hide Finished Games')),
                ],
                child: const Icon(Icons.filter_list_rounded, size: 20),
              ),
            ]),
            load: _load,
            itemWidth: 260,
            itemHeight: 150,
            maxItems: 24,
            itemBuilder: (context, match, _) => MatchCard(
              match: match,
              onTap: () => Navigator.of(context).push(ShellRoute(child: MatchPage(match: match))),
            ),
          );
        },
      );
}
