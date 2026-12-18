import 'package:flutter/material.dart';

import '../../core/nav.dart';
import '../../data/live_tv/sports_schedule.dart';
import '../live_tv/match_widgets.dart';
import '../live_tv/matches_view.dart' show MatchPage;
import '../../widgets/media_rows.dart';

/// A compact scoreboard shelf on Home, with the same score cards as Live TV → Matches.
class LiveScoresHomeRow extends StatelessWidget {
  const LiveScoresHomeRow({super.key});

  Future<List<Match>> _load() async {
    final matches = await SportsSchedule.day(DateTime.now());
    final ordered = [...matches]..sort((a, b) {
      if (a.state == MatchState.live && b.state != MatchState.live) return -1;
      if (b.state == MatchState.live && a.state != MatchState.live) return 1;
      return a.start.compareTo(b.start);
    });
    return ordered.take(24).toList();
  }

  @override
  Widget build(BuildContext context) => Shelf<Match>(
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
}
