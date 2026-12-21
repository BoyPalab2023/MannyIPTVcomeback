import 'dart:async';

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

  Future<List<Match>> _load() async {
    // Bypass SportsSchedule's two-minute cache on each scheduled Home refresh.
    final matches = await SportsSchedule.day(DateTime.now(), refresh: true);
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
    final filtered = matches.where((match) => enabled.any((key) =>
        key.endsWith('/') ? match.league.path.startsWith(key) : match.league.path == key));
    final ordered = [...filtered]..sort((a, b) {
      if (a.state == MatchState.live && b.state != MatchState.live) return -1;
      if (b.state == MatchState.live && a.state != MatchState.live) return 1;
      return a.start.compareTo(b.start);
    });
    return ordered.take(24).toList();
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
              onTap: () => Navigator.of(context).push(ShellRoute(child: MatchPage(match: match))),
            ),
          );
        },
      );
}
