import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../data/live_tv/match_finder.dart';
import '../../data/live_tv/sports_schedule.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/section_chrome.dart' show NetImage;

Color get _tileBg => VyseColors.bg;

String hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// Red LIVE pill with the clock, as on the player.
class LivePill extends StatelessWidget {
  const LivePill(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(color: const Color(0xFFE5383B), borderRadius: BorderRadius.circular(4)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.circle, size: 6, color: Colors.white),
          const SizedBox(width: 4),
          Text(text.isEmpty ? 'LIVE' : 'LIVE  $text',
              style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, letterSpacing: .4, color: Colors.white)),
        ]),
      );
}

class _FinalPill extends StatelessWidget {
  const _FinalPill();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(color: const Color(0xFFE5383B), borderRadius: BorderRadius.circular(999)),
        child: const Text('FINAL', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, letterSpacing: .5, color: Colors.white)),
      );
}

class TeamBadge extends StatelessWidget {
  const TeamBadge({super.key, required this.url, this.size = 40});
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * .13),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .08),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: .06)),
        ),
        child: url == null
            ? Icon(Icons.shield_outlined, size: size * .62, color: VyseColors.textFaint)
            : CachedNetworkImage(
                imageUrl: url!,
                fit: BoxFit.contain,
                memCacheWidth: NetImage.decodeWidthFor(context, size),
                fadeInDuration: const Duration(milliseconds: 250),
                errorWidget: (_, _, _) => Icon(Icons.shield_outlined, size: size * .62, color: VyseColors.textFaint),
              ),
      );
}
class MatchCard extends StatelessWidget {
  const MatchCard({super.key, required this.match, required this.onTap, this.showDate = false});
  final Match match;
  final VoidCallback onTap;
  final bool showDate;

  static const _monthNames = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _dateLabel(DateTime date) =>
      '${_monthNames[date.month - 1]} ${date.day}';

  Widget _teamLine(BuildContext context, Team team) => Row(
        children: [
          TeamBadge(url: team.logo, size: 30),
          const SizedBox(width: 10),
          Expanded(
            child: Text(team.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                softWrap: true,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, height: 1.18)),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final m = match;
    final live = m.state == MatchState.live;
    final rightLabel = m.state == MatchState.upcoming
        ? (showDate ? '${_dateLabel(m.start)}\\n${hhmm(m.start)}' : hhmm(m.start))
        : m.status.trim().replaceAll(RegExp(r'[-–—]+
    return OutlineCard(
      label: m.name,
      radius: 13,
      onTap: onTap,
      builder: (hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(13, 12, 13, 11),
        decoration: BoxDecoration(
          color: hovered ? VyseColors.surfaceHi : VyseColors.surface,
          borderRadius: BorderRadius.circular(13),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (m.hasTeams && (live || m.state == MatchState.finished)) ...[
            Center(child: live ? LivePill(m.status) : const _FinalPill()),
            const SizedBox(height: 8),
          ],
          if (m.hasTeams)
            Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _teamLine(context, m.home!),
                  const SizedBox(height: 9),
                  _teamLine(context, m.away!),
                ]),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 92,
                child: m.state == MatchState.upcoming
                    ? Center(
                        child: Text(rightLabel,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 12,
                              height: 1.35,
                              fontWeight: FontWeight.w800,
                              fontFeatures: [FontFeature.tabularFigures()],
                            )),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          SizedBox(
                            height: 30,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${m.home!.score ?? '-'}',
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w900,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 9),
                          SizedBox(
                            height: 30,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: Text(
                                '${m.away!.score ?? '-'}',
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w900,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ])
          else
            Row(children: [
              TeamBadge(url: m.leagueLogo, size: 34),
              const SizedBox(width: 10),
              Expanded(child: Text(m.name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800))),
              Text(rightLabel, style: TextStyle(fontSize: 12, color: VyseColors.textDim, fontWeight: FontWeight.w700)),
            ]),
          const SizedBox(height: 10),
          Divider(height: 1, thickness: 1, color: Colors.white.withValues(alpha: .06)),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.live_tv_rounded, size: 14, color: hovered ? VyseColors.accent : VyseColors.textFaint),
            const SizedBox(width: 7),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: MatchFinder.found,
                builder: (context, found, _) {
                  final exact = found[m.id] ?? const {};
                  final names = m.channels.map((c) => exact[c.id]?.firstOrNull ?? c.name).toList();
                  final channels = names.toSet().join(' · ');
                  return Text(channels.isEmpty ? 'Broadcast information unavailable' : channels,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, height: 1.3,
                          color: hovered ? VyseColors.textDim : VyseColors.textFaint));
                },
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

class _Side extends StatelessWidget {
  const _Side({required this.team});
  final Team team;

  @override
  Widget build(BuildContext context) => Column(children: [
        TeamBadge(url: team.logo, size: 38),
        const SizedBox(height: 6),
        Text(team.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
      ]);
}
), '');
    return OutlineCard(
      label: m.name,
      radius: 13,
      onTap: onTap,
      builder: (hovered) => AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(13, 12, 13, 11),
        decoration: BoxDecoration(
          color: hovered ? VyseColors.surfaceHi : VyseColors.surface,
          borderRadius: BorderRadius.circular(13),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (m.hasTeams && (live || m.state == MatchState.finished)) ...[
            Center(child: live ? LivePill(m.status) : const _FinalPill()),
            const SizedBox(height: 8),
          ],
          if (m.hasTeams)
            Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _teamLine(context, m.home!),
                  const SizedBox(height: 9),
                  _teamLine(context, m.away!),
                ]),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 92,
                child: m.state == MatchState.upcoming
                    ? Center(
                        child: Text(rightLabel,
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              fontFeatures: [FontFeature.tabularFigures()],
                            )),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          SizedBox(
                            height: 30,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '${m.home!.score ?? '-'}',
                                    textAlign: TextAlign.right,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w900,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 9),
                          SizedBox(
                            height: 30,
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: Text(
                                '${m.away!.score ?? '-'}',
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w900,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ])
          else
            Row(children: [
              TeamBadge(url: m.leagueLogo, size: 34),
              const SizedBox(width: 10),
              Expanded(child: Text(m.name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800))),
              Text(rightLabel, style: TextStyle(fontSize: 12, color: VyseColors.textDim, fontWeight: FontWeight.w700)),
            ]),
          const SizedBox(height: 10),
          Divider(height: 1, thickness: 1, color: Colors.white.withValues(alpha: .06)),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.live_tv_rounded, size: 14, color: hovered ? VyseColors.accent : VyseColors.textFaint),
            const SizedBox(width: 7),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: MatchFinder.found,
                builder: (context, found, _) {
                  final exact = found[m.id] ?? const {};
                  final names = m.channels.map((c) => exact[c.id]?.firstOrNull ?? c.name).toList();
                  final channels = names.toSet().join(' · ');
                  return Text(channels.isEmpty ? 'Broadcast information unavailable' : channels,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, height: 1.3,
                          color: hovered ? VyseColors.textDim : VyseColors.textFaint));
                },
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

class _Side extends StatelessWidget {
  const _Side({required this.team});
  final Team team;

  @override
  Widget build(BuildContext context) => Column(children: [
        TeamBadge(url: team.logo, size: 38),
        const SizedBox(height: 6),
        Text(team.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
      ]);
}
