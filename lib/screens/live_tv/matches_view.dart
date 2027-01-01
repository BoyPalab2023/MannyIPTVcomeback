import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/layout.dart';
import '../../core/platform/platform_detector.dart' show PlatformDetector;
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../data/live_tv/match_finder.dart';
import '../../data/live_tv/sports_schedule.dart';
import '../../data/sources/sports_live_source.dart';
import '../../data/catalog/tmdb.dart' show Media;
import '../player/player_page.dart';
import '../../widgets/common.dart';
import 'live_tv_widgets.dart';
import 'match_widgets.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'live_tv_pages.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// Live TV → Matches: pick a day and a sport, see every fixture by league with where it's on.
class MatchesView extends StatefulWidget {
  const MatchesView({super.key});

  @override
  State<MatchesView> createState() => _MatchesViewState();
}

class _MatchesViewState extends State<MatchesView> {
  static int _lastOffset = 0;
  static SportKind? _lastSport;

  // Always open the Matches screen on Today. Notifications check today's fixtures,
  // while a stale static offset could leave this screen looking empty on a prior date.
  late int _offset = 0;
  late SportKind? _sport = _lastSport;
  late Future<List<Match>> _future = SportsSchedule.day(_day);
  int _revision = 0;
  Timer? _tick;

  DateTime get _day {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day).add(Duration(days: _offset));
  }

  @override
  void initState() {
    super.initState();
    // Poll today's fixtures even before a game is marked live. Otherwise an
    // Upcoming card can remain stuck at its tip-off time indefinitely.
    _tick = Timer.periodic(const Duration(seconds: 45), (_) {
      if (!mounted || _offset != 0) return;
      setState(() {
        _future = SportsSchedule.day(_day, refresh: true);
        _revision++;
      });
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _pickDay(int o) => setState(() {
        _offset = _lastOffset = o;
        // A day selection must bypass a previously cached empty/partial response.
        // This is especially important when moving to tomorrow's fixtures.
        _future = SportsSchedule.day(_day, refresh: true);
        _revision++;
      });

  String _weekday(DateTime d) => _weekdays[d.weekday - 1];

  Widget _dayChip(int offset) {
    final date = DateTime.now().add(Duration(days: offset));
    final selected = _offset == offset;
    final top = offset == -1 ? 'Yday' : offset == 0 ? 'Today' : _weekday(date);
    return Padding(
      padding: const EdgeInsets.only(right: 7),
      child: InkWell(
        borderRadius: BorderRadius.circular(13),
        onTap: () => _pickDay(offset),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: offset == -1 ? 52 : 48,
          height: 52,
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: selected ? Colors.white : VyseColors.surface,
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: selected ? Colors.white : VyseColors.textFaint.withValues(alpha: .25)),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(top, maxLines: 1, overflow: TextOverflow.clip,
                style: TextStyle(fontSize: offset == -1 ? 8 : offset == 0 ? 9 : 10, fontWeight: FontWeight.w700,
                    color: selected ? const Color(0xFF10141D) : VyseColors.textDim)),
            const SizedBox(height: 2),
            Text('${date.day}', style: TextStyle(fontSize: 16, height: 1,
                fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()],
                color: selected ? const Color(0xFF10141D) : VyseColors.text)),
          ]),
        ),
      ),
    );
  }

  Widget _leagueHeading(String title, {bool live = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 10, top: 17),
        child: Row(children: [
          Container(width: 3, height: 19, decoration: BoxDecoration(
            color: live ? const Color(0xFFFF555D) : const Color(0xFF3D8BFF),
            borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 10),
          Expanded(child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800))),
        ]),
      );

  Widget _matchList(String title, List<Match> matches, {bool live = false}) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _leagueHeading(title, live: live),
          for (final m in matches)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: MatchCard(
                match: m,
                onTap: () => _openMatchFromScoreboard(context, m),
              ),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final inset = Layout.inset(context);
    final right = pageRight(context);

    return FutureBuilder<List<Match>>(
      future: _future,
      builder: (context, snap) {
        final all = snap.data ?? const <Match>[];
        final sports = {for (final m in all) m.league.sport};
        final list = [for (final m in all) if (_sport == null || m.league.sport == _sport) m];
        final live = [for (final m in list) if (m.state == MatchState.live) m];
        final byLeague = <League, List<Match>>{};
        for (final l in leagues) {
          // Live fixtures already appear in the dedicated Live now section.
          // Exclude them here so a game is never rendered twice.
          final ms = [for (final m in list) if (m.league == l && m.state != MatchState.live) m];
          if (ms.isNotEmpty) byLeague[l] = ms;
        }

        final primarySports = [
          SportKind.football,
          SportKind.basketball,
          SportKind.americanFootball,
          SportKind.hockey,
        ];
        final extraSports = SportKind.values.where((s) => !primarySports.contains(s) && sports.contains(s));

        return Padding(
          padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(3, 2, 3, 7),
              child: Text(
                '${_monthNames[_day.month - 1]} ${_day.year}',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: -.2),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 54,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      children: [for (var o = -1; o <= 14; o++) _dayChip(o)],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh scores',
                  onPressed: () => setState(() {
                    _future = SportsSchedule.day(_day, refresh: true);
                    _revision++;
                  }),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 38,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 3),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 7),
                    child: FilterChipPill(label: 'All', selected: _sport == null,
                        icon: Icons.sports_rounded, onTap: () => setState(() => _sport = _lastSport = null)),
                  ),
                  for (final s in primarySports)
                    Padding(
                      padding: const EdgeInsets.only(right: 7),
                      child: FilterChipPill(label: s.label, icon: s.icon, selected: _sport == s,
                          onTap: () => setState(() => _sport = _lastSport = s)),
                    ),
                  for (final s in extraSports)
                    Padding(
                      padding: const EdgeInsets.only(right: 7),
                      child: FilterChipPill(label: s.label, icon: s.icon, selected: _sport == s,
                          onTap: () => setState(() => _sport = _lastSport = s)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            if (snap.connectionState == ConnectionState.waiting && all.isEmpty)
              for (var i = 0; i < 3; i++)
                Container(
                  height: 116,
                  margin: const EdgeInsets.only(top: 10),
                  decoration: BoxDecoration(color: VyseColors.surface, borderRadius: BorderRadius.circular(13)),
                )
            else if (list.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: EmptyState(
                  icon: Icons.event_busy_rounded,
                  title: snap.hasError ? "Couldn't load fixtures" : 'No matches ${_offset == -1 ? 'yesterday' : _offset == 0 ? 'today' : _offset == 1 ? 'tomorrow' : 'on this day'}',
                  body: snap.hasError ? 'Check your connection and try again.' : 'Try another day or sport.',
                  action: snap.hasError ? ('Retry', () => setState(() { _future = SportsSchedule.day(_day, refresh: true); _revision++; })) : null,
                ),
              )
            else ...[
              if (live.isNotEmpty) _matchList('Live now', live, live: true),
              for (final e in byLeague.entries) _matchList(e.key.name, e.value),
              Padding(
                padding: const EdgeInsets.fromLTRB(0, 14, 0, 18),
                child: Text('NBA fixtures: SportsBlaze · NBA live scores and game status: Sports4U. Other leagues use their available sports feeds.',
                    style: TextStyle(fontSize: 11, color: VyseColors.textFaint)),
              ),
            ],
          ]),
        );
      },
    );
  }
}

/// Android Phone presents this source as MannyPlay Server; the underlying add-on remains unchanged.
/// Scoreboard cards (including either team crest) open SportsStreamX directly for live/upcoming fixtures.
/// If SportsStreamX has no playable event feed, fall back to the match details and IPTV channels.
Future<void> _openMatchFromScoreboard(BuildContext context, Match match) async {
  if (match.state == MatchState.finished) {
    Navigator.of(context).push(ShellRoute(child: MatchPage(match: match)));
    return;
  }
  try {
    final pick = await SportsLiveSource.findLivePick(match);
    if (!context.mounted) return;
    if (pick != null) {
      final media = Media(id: 0, title: match.name, isTv: false);
      Navigator.of(context).push(ShellRoute(child: PlayerPage(media: media, pick: pick)));
      showToast(context, Text('${Layout.isPhone(context) ? 'MannyPlay Server' : 'SportsStreamX'} found ${pick.rest.length + 1} playable feed(s). Alternate feeds will be tried automatically if playback fails.'), icon: Icons.sports_rounded);
      return;
    }
    Navigator.of(context).push(ShellRoute(child: MatchPage(match: match)));
    showToast(context, Text(Layout.isPhone(context) ? 'MannyPlay Server has no feed for this match. You can try an alternative stream below.' : 'No SportsStream feed found. You can choose an IPTV channel from the match details.'), icon: Icons.info_outline_rounded);
  } catch (e) {
    if (!context.mounted) return;
    Navigator.of(context).push(ShellRoute(child: MatchPage(match: match)));
    showToast(context, Text('${Layout.isPhone(context) ? 'MannyPlay Server' : 'SportsStream'} could not load this match: $e'), icon: Icons.info_outline_rounded);
  }
}

/// One fixture: crests and score up top, then every channel it's on. Tapping a channel searches
/// your portals for it, same as picking it from Channels.
class MatchPage extends StatefulWidget {
  const MatchPage({super.key, required this.match});
  final Match match;

  @override
  State<MatchPage> createState() => _MatchPageState();
}

class _MatchPageState extends State<MatchPage> {
  final _scroll = ScrollController();
  bool _sportsBusy = false;

  Future<void> _watchSportsStream() async {
    if (_sportsBusy) return;
    setState(() => _sportsBusy = true);
    try {
      final pick = await SportsLiveSource.findLivePick(widget.match);
      if (!mounted) return;
      setState(() => _sportsBusy = false);
      if (pick == null) {
        showToast(context, Text(Layout.isPhone(context) ? 'MannyPlay Server has no feed for this match. Try an alternative stream below.' : 'No SportsStream feed found for this match. Choose a channel below to search your IPTV portals.'), icon: Icons.info_outline_rounded);
        return;
      }
      final media = Media(id: 0, title: widget.match.name, isTv: false);
      Navigator.of(context).push(ShellRoute(child: PlayerPage(media: media, pick: pick)));
    } catch (e) {
      if (!mounted) return;
      setState(() => _sportsBusy = false);
      showToast(context, Text('${Layout.isPhone(context) ? 'MannyPlay Server' : 'SportsStream'} could not load this match: $e'), icon: Icons.error_outline_rounded);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.match;
    final phone = Layout.isPhone(context);
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 30);
    final channels = m.channels;
    final tileW = phone ? 230.0 : (MediaQuery.sizeOf(context).width * .2).clamp(250.0, 340.0);
    final when = '${_weekdays[m.start.weekday - 1]} ${m.start.day} ${_months[m.start.month - 1]}  ·  ${hhmm(m.start)}';

    return DefaultTextStyle.merge(
      // Keep this page independent of any inherited link/underline decoration.
      style: const TextStyle(
        decoration: TextDecoration.none,
        decorationColor: Colors.transparent,
      ),
      child: ColoredBox(
        color: VyseColors.bg,
        child: Stack(children: [
        const Positioned(top: -220, right: -160, child: PageGlow()),
        PageScrollbar(
          controller: _scroll,
          child: CustomScrollView(controller: _scroll, slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset - 8, top, right, 18),
              sliver: SliverToBoxAdapter(
                child: Align(alignment: Alignment.centerLeft, child: BackLink(onTap: () => Navigator.of(context).maybePop())),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, 0, right, 34),
              sliver: SliverToBoxAdapter(
                child: FadeSlideIn(
                  offset: 12,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      if (m.leagueLogo != null) ...[TeamBadge(url: m.leagueLogo, size: 20), const SizedBox(width: 8)],
                      Text(m.league.name, style: TextStyle(fontSize: 13, color: VyseColors.textDim, fontWeight: FontWeight.w600)),
                      const SizedBox(width: 10),
                      if (m.state == MatchState.live) LivePill(m.status),
                    ]),
                    const SizedBox(height: 22),
                    if (m.hasTeams)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: Row(children: [
                          Expanded(child: _BigSide(team: m.home!)),
                          Column(children: [
                            Text(
                              m.state == MatchState.upcoming ? hhmm(m.start) : '${m.home!.score ?? '-'} – ${m.away!.score ?? '-'}',
                              style: TextStyle(
                                fontSize: phone ? 30 : 44,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -1,
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(m.state == MatchState.upcoming ? 'Kick-off' : m.status.trim().replaceAll(RegExp(r'[-–—]+$'), ''),
                                style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
                          ]),
                          Expanded(child: _BigSide(team: m.away!)),
                        ]),
                      )
                    else
                      Text(m.name, style: TextStyle(fontSize: phone ? 26 : 38, fontWeight: FontWeight.w800, letterSpacing: -1.1, height: 1.05)),
                    const SizedBox(height: 18),
                    Text([when, ?m.venue].join('  ·  '), style: TextStyle(fontSize: 13, color: VyseColors.textSoft)),
                  ]),
                ),
              ),
            ),
            if (phone) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(inset, 8, right, 10),
                  child: const Text('Recommended Streams',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              ),
              if (m.state == MatchState.live || m.state == MatchState.upcoming)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 0, right, 16),
                  sliver: SliverToBoxAdapter(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: 230,
                        height: 130,
                        child: Material(
                          color: VyseColors.surface,
                          borderRadius: BorderRadius.circular(13),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: _sportsBusy ? null : _watchSportsStream,
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(13),
                                border: Border.all(color: Colors.white.withValues(alpha: .08)),
                              ),
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (_sportsBusy)
                                    const SizedBox(width: 34, height: 34, child: CircularProgressIndicator(strokeWidth: 2.5))
                                  else
                                    Icon(Icons.dns_rounded, size: 38, color: VyseColors.accent),
                                  const SizedBox(height: 8),
                                  const Text('MannyPlay Server', maxLines: 1, overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                                  const SizedBox(height: 3),
                                  Text('Primary source', style: TextStyle(fontSize: 10, color: VyseColors.textFaint)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 0, right, 12),
                  sliver: SliverToBoxAdapter(
                    child: Text('MannyPlay Server is available for live and upcoming matches.',
                      style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
                  ),
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(inset, 2, right, 10),
                  child: const Text('Alternative Streams',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              ),
              if (channels.isEmpty)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
                  sliver: SliverToBoxAdapter(
                    child: Text('No alternative broadcast channels are listed for this match.',
                      style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
                  sliver: SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: tileW,
                      mainAxisSpacing: 14,
                      crossAxisSpacing: 10,
                      childAspectRatio: 16 / 9,
                    ),
                    itemCount: channels.length,
                    itemBuilder: (context, i) {
                      final channel = channels[i];
                      return FadeSlideIn(
                        delay: Duration(milliseconds: 30 * i),
                        offset: 8,
                        child: Stack(children: [
                          Positioned.fill(
                            child: Container(
                              decoration: BoxDecoration(
                                color: VyseColors.surface,
                                borderRadius: BorderRadius.circular(13),
                                border: Border.all(color: Colors.white.withValues(alpha: .08)),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: ChannelTile(
                                channel: channel,
                                onTap: () => Navigator.of(context).push(ShellRoute(child: LiveChannelPage(channel: channel, match: m))),
                              ),
                            ),
                          ),
                          ValueListenableBuilder(
                            valueListenable: MatchFinder.found,
                            builder: (context, found, _) {
                              final exact = found[m.id]?[channel.id];
                              if (exact == null || exact.isEmpty) return const SizedBox.shrink();
                              return Positioned(
                                left: 8,
                                bottom: 8,
                                right: 8,
                                child: IgnorePointer(
                                  child: Wrap(spacing: 4, runSpacing: 4, children: [
                                    for (final l in exact.take(3))
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .78), borderRadius: BorderRadius.circular(5)),
                                        child: Text(l, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white)),
                                      ),
                                  ]),
                                ),
                              );
                            },
                          ),
                        ]),
                      );
                    },
                  ),
                ),
            ] else if (PlatformDetector.isTV()) ...[
              const SliverToBoxAdapter(child: ShelfHeader(title: 'Recommended Streams')),
              if (m.state == MatchState.live || m.state == MatchState.upcoming)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 4, right, 14),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: tileW,
                      mainAxisSpacing: 14,
                      crossAxisSpacing: 10,
                      childAspectRatio: 16 / 9,
                    ),
                    delegate: SliverChildListDelegate([
                      FadeSlideIn(
                        offset: 8,
                        child: Material(
                          color: VyseColors.surface,
                          borderRadius: BorderRadius.circular(13),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: _sportsBusy ? null : _watchSportsStream,
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(13),
                                border: Border.all(color: Colors.white.withValues(alpha: .08)),
                              ),
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (_sportsBusy)
                                    const SizedBox(width: 34, height: 34, child: CircularProgressIndicator(strokeWidth: 2.5))
                                  else
                                    Icon(Icons.dns_rounded, size: 38, color: VyseColors.accent),
                                  const SizedBox(height: 8),
                                  const Text('MannyPlay Server', maxLines: 1, overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                                  const SizedBox(height: 3),
                                  Text('Primary source', style: TextStyle(fontSize: 10, color: VyseColors.textFaint)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 0, right, 12),
                  sliver: SliverToBoxAdapter(
                    child: Text('MannyPlay Server is available for live and upcoming matches.',
                      style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
                  ),
                ),
              const SliverToBoxAdapter(child: ShelfHeader(title: 'Alternative Streams')),
              if (channels.isEmpty)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 4, right, 0),
                  sliver: SliverToBoxAdapter(
                    child: Text('No alternative broadcast channels are listed for this match.',
                      style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 4, right, 0),
                  sliver: SliverGrid.builder(
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: tileW,
                      mainAxisSpacing: 14,
                      crossAxisSpacing: 10,
                      childAspectRatio: 16 / 9,
                    ),
                    itemCount: channels.length,
                    itemBuilder: (context, i) {
                      final channel = channels[i];
                      return FadeSlideIn(
                        delay: Duration(milliseconds: 30 * i),
                        offset: 8,
                        child: Stack(children: [
                          Positioned.fill(
                            child: Container(
                              decoration: BoxDecoration(
                                color: VyseColors.surface,
                                borderRadius: BorderRadius.circular(13),
                                border: Border.all(color: Colors.white.withValues(alpha: .08)),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: ChannelTile(
                                channel: channel,
                                onTap: () => Navigator.of(context).push(ShellRoute(child: LiveChannelPage(channel: channel, match: m))),
                              ),
                            ),
                          ),
                          ValueListenableBuilder(
                            valueListenable: MatchFinder.found,
                            builder: (context, found, _) {
                              final exact = found[m.id]?[channel.id];
                              if (exact == null || exact.isEmpty) return const SizedBox.shrink();
                              return Positioned(
                                left: 8,
                                bottom: 8,
                                right: 8,
                                child: IgnorePointer(
                                  child: Wrap(spacing: 4, runSpacing: 4, children: [
                                    for (final l in exact.take(3))
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .78), borderRadius: BorderRadius.circular(5)),
                                        child: Text(l, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white)),
                                      ),
                                  ]),
                                ),
                              );
                            },
                          ),
                        ]),
                      );
                    },
                  ),
                ),
            ] else ...[
            const SliverToBoxAdapter(child: ShelfHeader(title: 'Where to watch')),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, 4, right, 0),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: tileW,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 10,
                  childAspectRatio: 16 / 9,
                ),
                itemCount: channels.length + ((m.state == MatchState.live || m.state == MatchState.upcoming) ? 1 : 0),
                itemBuilder: (context, i) {
                  final hasSportsStream = m.state == MatchState.live || m.state == MatchState.upcoming;
                  if (hasSportsStream && i == 0) {
                    return FadeSlideIn(
                      offset: 8,
                      child: Material(
                        color: VyseColors.surface,
                        borderRadius: BorderRadius.circular(13),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: _sportsBusy ? null : _watchSportsStream,
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(13),
                              border: Border.all(color: Colors.white.withValues(alpha: .08)),
                            ),
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (_sportsBusy)
                                  const SizedBox(width: 34, height: 34, child: CircularProgressIndicator(strokeWidth: 2.5))
                                else
                                  Image.asset('assets/images/sportsstream.webp', width: 38, height: 38, fit: BoxFit.contain),
                                const SizedBox(height: 8),
                                const Text('SportsStreamX', maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }
                  final channel = channels[hasSportsStream ? i - 1 : i];
                  return FadeSlideIn(
                    delay: Duration(milliseconds: 30 * (hasSportsStream ? i - 1 : i)),
                    offset: 8,
                    child: Stack(children: [
                      Positioned.fill(
                        child: Container(
                          decoration: BoxDecoration(
                            color: VyseColors.surface,
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(color: Colors.white.withValues(alpha: .08)),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: ChannelTile(
                            channel: channel,
                            onTap: () => Navigator.of(context).push(ShellRoute(child: LiveChannelPage(channel: channel, match: m))),
                          ),
                        ),
                      ),
                      // Once a channel's TV guides have been read, name the exact feed.
                      ValueListenableBuilder(
                        valueListenable: MatchFinder.found,
                        builder: (context, found, _) {
                          final exact = found[m.id]?[channel.id];
                          if (exact == null || exact.isEmpty) return const SizedBox.shrink();
                          return Positioned(
                            left: 8,
                            bottom: 8,
                            right: 8,
                            child: IgnorePointer(
                              child: Wrap(spacing: 4, runSpacing: 4, children: [
                                for (final l in exact.take(3))
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                                    decoration: BoxDecoration(color: Colors.black.withValues(alpha: .78), borderRadius: BorderRadius.circular(5)),
                                    child: Text(l, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white)),
                                  ),
                              ]),
                            ),
                          );
                        },
                      ),
                    ]),
                  );
                },
              ),
            ),
            ],
            SliverPadding(
              padding: EdgeInsets.fromLTRB(inset, 16, right, 0),
              sliver: SliverToBoxAdapter(
                child: Text('Pick a channel and VyseTV searches your portals, then reads their TV guides to find the exact feed (beIN Sports 2, AR…).',
                    style: TextStyle(fontSize: 12, color: VyseColors.textFaint)),
              ),
            ),
            SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
          ]),
        ),
      ]),
      ),
    );
  }
}

class _BigSide extends StatelessWidget {
  const _BigSide({required this.team});
  final Team team;

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    return Column(children: [
      TeamBadge(url: team.logo, size: phone ? 64 : 96),
      const SizedBox(height: 12),
      Text(team.name,
          maxLines: 2,
          textAlign: TextAlign.center,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: phone ? 14 : 17, fontWeight: FontWeight.w800)),
    ]);
  }
}


