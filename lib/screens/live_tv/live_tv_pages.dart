import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/layout.dart';
import '../../core/platform/platform_detector.dart';
import '../../core/theme.dart';
import '../../data/live_tv/iptv_playback.dart';
import '../../data/app_settings.dart';
import '../../data/live_tv/live_tv.dart';
import '../../data/live_tv/portal_names.dart';
import '../../data/live_tv/match_finder.dart';
import '../../data/live_tv/sports_schedule.dart';
import '../../models/iptv/iptv_models.dart';
import '../../models/iptv/m3u_models.dart';
import '../../services/iptv/hardcoded_channels.dart';
import '../../services/iptv/iptv_controller.dart';
import '../../services/iptv/m3u_epg.dart';
import '../../widgets/common.dart';
import 'live_tv_widgets.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'match_widgets.dart';
import 'iptv_video.dart';
import 'live_tv_player_page.dart';
import 'm3u_landscape_live_view.dart';

/// Shared scaffold: glow, header, a toolbar row, then the page's slivers.
class _LivePage extends StatelessWidget {
  const _LivePage({required this.scroll, required this.title, required this.subtitle, required this.slivers});
  final ScrollController scroll;
  final String title;
  final String subtitle;
  final List<Widget> slivers;

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 30);
    return ColoredBox(
      color: VyseColors.bg,
      child: Stack(children: [
        const Positioned(top: -220, right: -160, child: PageGlow()),
        PageScrollbar(
          controller: scroll,
          child: CustomScrollView(controller: scroll, slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(Layout.inset(context), top, pageRight(context), 18),
              sliver: SliverToBoxAdapter(child: SectionHeader(title: title, subtitle: subtitle)),
            ),
            ...slivers,
            SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
          ]),
        ),
      ]),
    );
  }
}

SliverPadding _pad(BuildContext context, Widget child, {double bottom = 14}) => SliverPadding(
      padding: EdgeInsets.fromLTRB(Layout.inset(context), 0, pageRight(context), bottom),
      sliver: SliverToBoxAdapter(child: child),
    );

double _tileW(BuildContext context) => Layout.isPhone(context) ? 120.0 : 160.0;

/// Tiny search box for filtering a grid in place.
class _Filter extends StatelessWidget {
  const _Filter({required this.controller, required this.hint});
  final TextEditingController controller;
  final String hint;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: VyseSearchField(controller: controller, hint: hint)),
      );
}

// ───────────────────────── Featured channel: search portals for it ─────────────────────────

class LiveChannelPage extends StatefulWidget {
  const LiveChannelPage({super.key, required this.channel, this.match});
  final HardcodedChannel channel;

  /// Opened from a fixture: check each feed's TV guide and point at the one showing it.
  final Match? match;

  @override
  State<LiveChannelPage> createState() => _LiveChannelPageState();
}

class _LiveChannelPageState extends State<LiveChannelPage> {
  final _scroll = ScrollController();
  String? _num;
  String? _lang;
  String? _quality;
  late final MatchFinder? _finder = widget.match == null ? null : MatchFinder(widget.match!, widget.channel);

  void _feed() {
    if (iptv.activeHardcoded?.id == ch.id) _finder?.update(iptv.channelResults);
  }

  bool _matches(HitTags t) =>
      (_num == null || t.number == _num) && (_lang == null || t.lang == _lang) && (_quality == null || t.quality == _quality);

  /// One chip row per tag that actually varies across the results (e.g. beIN 1 / 2 / 3, AR / FR / EN).
  List<Widget> _filters(BuildContext context, Iterable<HitTags> tags) {
    List<String> values(String? Function(HitTags) f) {
      final v = {for (final t in tags) ?f(t)}.toList();
      v.sort((a, b) {
        final x = int.tryParse(a), y = int.tryParse(b);
        return x != null && y != null ? x.compareTo(y) : a.compareTo(b);
      });
      return v;
    }

    Widget row(String label, List<String> vals, String? sel, ValueChanged<String?> pick) => Row(children: [
          SizedBox(
            width: 84,
            child: Text(label.toUpperCase(),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1, color: VyseColors.textFaint)),
          ),
          Expanded(
            child: SizedBox(
              height: 34,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                FilterChipPill(label: 'All', selected: sel == null, onTap: () => pick(null)),
                for (final v in vals)
                  Padding(padding: const EdgeInsets.only(left: 4), child: FilterChipPill(label: v, selected: sel == v, onTap: () => pick(v))),
              ]),
            ),
          ),
        ]);

    final nums = values((t) => t.number), langs = values((t) => t.lang), qs = values((t) => t.quality);
    return [
      if (nums.length > 1) _pad(context, row('Channel', nums, _num, (v) => setState(() => _num = v)), bottom: 6),
      if (langs.length > 1) _pad(context, row('Language', langs, _lang, (v) => setState(() => _lang = v)), bottom: 6),
      if (qs.length > 1) _pad(context, row('Quality', qs, _quality, (v) => setState(() => _quality = v)), bottom: 6),
      if (nums.length > 1 || langs.length > 1 || qs.length > 1) const SliverToBoxAdapter(child: SizedBox(height: 12)),
    ];
  }

  HardcodedChannel get ch => widget.channel;

  @override
  void initState() {
    super.initState();
    iptv.openHardcodedChannel(ch);
    if (_finder != null) iptv.addListener(_feed);
  }

  @override
  void dispose() {
    if (iptv.channelIsRunning) iptv.stopChannelSearch();
    iptv.removeListener(_feed);
    _finder?.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([iptv, ?_finder]),
        builder: (context, _) {
          final all = iptv.activeHardcoded?.id == ch.id ? iptv.channelResults : const <ChannelHit>[];
          final tags = {for (final h in all) h: HitTags.of(h.stream.name)};
          final f = _finder;
          // Feeds showing the match go first, so Watch plays the right one.
          final hits = [for (final h in all) if (_matches(tags[h]!)) h]
            ..sort((a, b) => (f?.entryFor(b) != null ? 1 : 0) - (f?.entryFor(a) != null ? 1 : 0));
          final running = iptv.channelIsRunning;
          final items = [for (final h in hits) LiveItem.hit(h, channelName: ch.name)];
          return _LivePage(
            scroll: _scroll,
            title: ch.name,
            subtitle: '${ch.category}  ·  ${hits.isEmpty ? 'Search your portals for this channel' : '${all.length} sources found'}',
            slivers: [
              _pad(
                context,
                Wrap(spacing: 8, runSpacing: 8, children: [
                  if (hits.isNotEmpty)
                    PillButton(primary: true, icon: Icons.play_arrow_rounded, label: 'Watch', onTap: () => openLivePlayer(context, items, 0)),
                  ToolButton(icon: Icons.search_rounded, label: 'Search portals', onTap: running ? null : () => iptv.runChannelScan(ch)),
                  ToolButton(
                    icon: Icons.travel_explore_rounded,
                    label: 'Search deeper',
                    onTap: running ? null : () => iptv.runChannelScan(ch, scrapeMore: true),
                  ),
                  if (hits.isNotEmpty)
                    ToolButton(icon: Icons.clear_all_rounded, label: 'Clear', danger: true, onTap: () => iptv.removeAllChannelHits(ch.id)),
                ]),
                bottom: 16,
              ),
              if (f != null) _pad(context, _MatchGuide(finder: f, sources: all.length, onPick: _pickGroup), bottom: 18),
              ..._filters(context, tags.values),
              if (running || iptv.channelStatus.isNotEmpty)
                _pad(context, StatusLine(text: iptv.channelStatus.isEmpty ? 'Searching…' : iptv.channelStatus, busy: running, onStop: running ? iptv.stopChannelSearch : null)),
              if (hits.isEmpty && !running)
                SliverToBoxAdapter(
                  child: EmptyState(
                    icon: Icons.live_tv_rounded,
                    title: all.isEmpty ? 'No sources yet' : 'Nothing matches these filters',
                    body: iptv.verified.isEmpty ? 'Add a portal in the Portals tab, then search again.' : 'Search your portals to find a stream for ${ch.name}.',
                  ),
                )
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(Layout.inset(context), 0, pageRight(context), 0),
                  sliver: SliverList.builder(
                    itemCount: hits.length,
                    itemBuilder: (context, i) => FadeSlideIn(
                      delay: Duration(milliseconds: 20 * (i % 14)),
                      offset: 6,
                      child: _HitRow(channelId: ch.id, hit: hits[i], guide: f?.entryFor(hits[i]), onTap: () => openLivePlayer(context, items, i)),
                    ),
                  ),
                ),
            ],
          );
        },
      );

  void _pickGroup(String key) {
    final [n, lang] = key.split('|');
    setState(() {
      _num = n.isEmpty ? null : n;
      _lang = lang.isEmpty ? null : lang;
    });
  }
}

/// "On beIN Sports 2 · AR" panel above the sources, filled in as the TV guides come back.
class _MatchGuide extends StatelessWidget {
  const _MatchGuide({required this.finder, required this.sources, required this.onPick});
  final MatchFinder finder;
  final int sources;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final m = finder.match;
    final found = finder.hits;
    final busy = finder.busy || (sources == 0 && iptv.channelIsRunning);
    final String status;
    if (found.isNotEmpty) {
      status = 'Showing this match';
    } else if (busy) {
      status = finder.total == 0 ? 'Finding feeds…' : 'Reading TV guides  ${finder.checked}/${finder.total}';
    } else if (sources == 0) {
      status = 'Search your portals to find feeds for this match';
    } else {
      status = "Couldn't spot it in the TV guides. It's usually on one of the feeds below.";
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(color: VyseColors.bg, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (m.leagueLogo != null) ...[TeamBadge(url: m.leagueLogo, size: 18), const SizedBox(width: 8)],
          Expanded(
            child: Text(m.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
          ),
          if (m.state == MatchState.live)
            LivePill(m.status)
          else
            Text(hhmm(m.start), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: VyseColors.textDim)),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          if (busy && found.isEmpty) ...[
            SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: VyseColors.textDim)),
            const SizedBox(width: 8),
          ] else if (found.isNotEmpty) ...[
            Icon(Icons.check_circle_rounded, size: 14, color: VyseColors.accent),
            const SizedBox(width: 6),
          ],
          Expanded(child: Text(status, style: TextStyle(fontSize: 12, color: VyseColors.textDim))),
        ]),
        if (found.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (key, label, entry) in found)
              Tooltip(
                message: '${entry.title}  ·  ${hhmm(entry.start)}–${hhmm(entry.stop)}',
                child: FilterChipPill(label: label, icon: Icons.live_tv_rounded, selected: true, onTap: () => onPick(key)),
              ),
          ]),
        ],
      ]),
    );
  }
}

class _HitRow extends StatelessWidget {
  const _HitRow({required this.channelId, required this.hit, required this.onTap, this.guide});
  final String channelId;
  final ChannelHit hit;
  final EpgEntry? guide;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fav = iptv.isFavoriteHit(channelId, hit);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Pressable(
        onTap: onTap,
        builder: (context, hovered, _) => AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: VyseColors.ink.withValues(alpha: hovered ? .06 : 0),
          ),
          child: Row(children: [
            Container(
              width: 56,
              height: 38,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(color: VyseColors.surfaceHi, borderRadius: BorderRadius.circular(7)),
              // (decoded as small as it is shown: a channel's page lists a logo for every source
              // found, and a provider's logo can be thousands of pixels wide)
              child: NetImage(url: hit.stream.icon, fit: BoxFit.contain, fallback: Icons.live_tv_rounded, decodeWidth: NetImage.decodeWidthFor(context, 48)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(hit.stream.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(portalLabel(hit.portal),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: VyseColors.textDim)),
                if (guide != null) ...[
                  const SizedBox(height: 3),
                  Text('Showing  ${guide!.title}  ·  ${hhmm(guide!.start)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: VyseColors.accent)),
                ],
              ]),
            ),
            IconButton(
              tooltip: fav ? 'Unfavorite source' : 'Favorite source',
              onPressed: () => iptv.toggleFavoriteHit(hit),
              icon: Icon(fav ? Icons.star_rounded : Icons.star_border_rounded, color: fav ? VyseColors.star : VyseColors.textFaint),
            ),
            Icon(Icons.play_circle_outline_rounded, color: hovered ? VyseColors.accent : VyseColors.textFaint),
            const SizedBox(width: 8),
          ]),
        ),
      ),
    );
  }
}

// The portal browser lives in portal_browser_page.dart.

// ───────────────────────── Series episodes ─────────────────────────

class SeriesPage extends StatefulWidget {
  const SeriesPage({super.key, required this.portal, required this.series});
  final VerifiedPortal portal;
  final IptvStream series;

  @override
  State<SeriesPage> createState() => _SeriesPageState();
}

class _SeriesPageState extends State<SeriesPage> {
  final _scroll = ScrollController();
  late Future<List<IptvEpisode>> _future = fetchSeriesEpisodes(widget.portal, widget.series);
  int? _season;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<IptvEpisode>>(
        future: _future,
        builder: (context, snap) {
          final all = snap.data ?? const <IptvEpisode>[];
          final seasons = {for (final e in all) e.season}.toList()..sort();
          final season = _season ?? seasons.firstOrNull;
          final eps = all.where((e) => e.season == season).toList();
          // An episode opens in the film player (audio and subtitle menus, the episode list,
          // Next), which is handed every episode of the series, not just this season's.
          void play(IptvEpisode e) => openIptvVideo(
            context,
            IptvPlayback.series(
              show: widget.series.name,
              all: [for (final x in all) iptvEpisode(widget.portal, widget.series, x)],
              start: iptvEpisode(widget.portal, widget.series, e),
              portal: portalLabel(widget.portal),
              poster: widget.series.icon,
            ),
          );
          return _LivePage(
            scroll: _scroll,
            title: widget.series.name,
            subtitle: all.isEmpty ? widget.portal.name : '${seasons.length} seasons  ·  ${all.length} episodes',
            slivers: [
              if (seasons.length > 1)
                _pad(
                  context,
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final s in seasons) FilterChipPill(label: 'Season $s', selected: s == season, onTap: () => setState(() => _season = s)),
                  ]),
                ),
              if (snap.hasError)
                SliverToBoxAdapter(
                  child: EmptyState(
                    icon: Icons.wifi_off_rounded,
                    title: "Couldn't load episodes",
                    body: 'The portal didn\'t answer. Try again.',
                    action: ('Retry', () => setState(() { _future = fetchSeriesEpisodes(widget.portal, widget.series); })),
                  ),
                )
              else if (!snap.hasData)
                _pad(context, Shimmer(child: Column(children: [for (var i = 0; i < 6; i++) const Padding(padding: EdgeInsets.only(bottom: 8), child: SkeletonBox(width: double.infinity, height: 84))])))
              else if (eps.isEmpty)
                const SliverToBoxAdapter(child: EmptyState(icon: Icons.video_library_outlined, title: 'No episodes', body: 'This series has no episodes on this portal.'))
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(Layout.inset(context), 0, pageRight(context), 0),
                  sliver: SliverList.builder(
                    itemCount: eps.length,
                    itemBuilder: (context, i) => _EpisodeRow(episode: eps[i], fallbackImage: widget.series.icon, onTap: () => play(eps[i])),
                  ),
                ),
            ],
          );
        },
      );
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({required this.episode, required this.fallbackImage, required this.onTap});
  final IptvEpisode episode;
  final String fallbackImage;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Pressable(
          onTap: onTap,
          builder: (context, hovered, _) => AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: VyseColors.ink.withValues(alpha: hovered ? .06 : 0),
            ),
            child: Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 112,
                  height: 64,
                  child: Stack(fit: StackFit.expand, children: [
                    NetImage(url: episode.image.isNotEmpty ? episode.image : fallbackImage, fallback: Icons.movie_outlined, decodeWidth: NetImage.decodeWidthFor(context, 112)),
                    if (hovered) const ColoredBox(color: Color(0x66000000), child: Icon(Icons.play_arrow_rounded, size: 30)),
                  ]),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('E${episode.episode}  ${episode.title}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                  if (episode.plot.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(episode.plot, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: VyseColors.textDim, height: 1.4)),
                  ],
                ]),
              ),
            ]),
          ),
        ),
      );
}

// ───────────────────────── M3U playlist ─────────────────────────

const String philippinesEpgUrl = 'https://epg.pw/xmltv/epg_PH.xml.gz';

class M3uPlaylistPage extends StatefulWidget {
  const M3uPlaylistPage({super.key, required this.playlist, this.openEpgOnLoad = false});
  final M3uPlaylist playlist;
  final bool openEpgOnLoad;
  @override
  State<M3uPlaylistPage> createState() => _M3uPlaylistPageState();
}

class _M3uPlaylistPageState extends State<M3uPlaylistPage> {
  bool _epgBusy = false;
  bool _hidesBottomBar = false;
  bool _gridView = true;
  String? _epgFilePath;
  final _scroll = ScrollController();
  final _text = TextEditingController();
  final _groupSearch = TextEditingController();
  String? _group;

  M3uPlaylist get _playlist => IptvController.instance.m3uPlaylists.where((p) => p.id == widget.playlist.id).firstOrNull ?? widget.playlist;
  bool get _hasEpg => (_epgFilePath ?? _playlist.epgFilePath)?.isNotEmpty == true || (_playlist.epgUrl?.isNotEmpty ?? false);
  String get _epgLabel {
    if ((_epgFilePath ?? _playlist.epgFilePath)?.isNotEmpty == true) return 'Uploaded guide active';
    if (_playlist.epgUrl == philippinesEpgUrl) return 'Philippines EPG active';
    if (_playlist.epgUrl?.isNotEmpty == true) return 'Playlist EPG active';
    return 'No EPG guide';
  }

  @override
  void initState() {
    super.initState();
    // Android phones can choose the original portrait browser or the landscape channel browser.
    if (Platform.isAndroid && !PlatformDetector.isTV()) {
      final landscape = AppSettings.m3uLandscapePhone.value;
      _setBottomBarHidden(landscape);
      unawaited(SystemChrome.setPreferredOrientations(landscape
          ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]));
    }
    _epgFilePath = widget.playlist.epgFilePath;
    _text.addListener(() => setState(() {}));
    if (widget.openEpgOnLoad) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _showEpgSheet(); });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _text.dispose();
    _groupSearch.dispose();
    _setBottomBarHidden(false);
    // Restore the device's normal orientation behavior outside this route.
    if (Platform.isAndroid && !PlatformDetector.isTV()) {
      unawaited(SystemChrome.setPreferredOrientations(const []));
    }
    super.dispose();
  }

  void _setBottomBarHidden(bool hidden) {
    if (_hidesBottomBar == hidden) return;
    _hidesBottomBar = hidden;
    hideBottomBar.value = (hideBottomBar.value + (hidden ? 1 : -1)).clamp(0, 100000).toInt();
  }

  Future<void> _setPhoneLandscape(bool landscape) async {
    if (!Platform.isAndroid || PlatformDetector.isTV()) return;
    AppSettings.m3uLandscapePhone.set(landscape);
    _setBottomBarHidden(landscape);
    await SystemChrome.setPreferredOrientations(landscape
        ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
        : const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]);
    if (mounted) setState(() {});
  }

  Future<void> _uploadEpg() async {
    if (_epgBusy) return;
    setState(() => _epgBusy = true);
    try {
      final file = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: const ['xml', 'xmltv', 'gz', 'json']);
      if (file == null || !mounted) return;
      final fileLength = await file.length();
      if (fileLength == null || fileLength <= 0) throw const FormatException('The EPG file is empty.');
      final directory = await getApplicationSupportDirectory();
      final folder = Directory('${directory.path}/epg');
      await folder.create(recursive: true);
      final safeName = widget.playlist.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final extension = (file.extension ?? 'xml').toLowerCase();
      final target = File('${folder.path}/${safeName}_guide.$extension');
      if (file.path != null) {
        await File(file.path!).copy(target.path);
      } else {
        final fileBytes = await file.readAsBytes();
        if (fileBytes.isEmpty) throw const FormatException('Could not read the selected EPG file.');
        await target.writeAsBytes(fileBytes, flush: true);
      }
      final handle = await target.open();
      final bytes = await handle.read(512);
      await handle.close();
      final header = String.fromCharCodes(bytes).trimLeft();
      final gzip = bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
      if (!gzip && !header.startsWith('{') && !header.startsWith('[') && !header.startsWith('<?xml') && !header.startsWith('<tv')) {
        await target.delete();
        throw const FormatException('Choose XMLTV, gzip XMLTV, or JSON.');
      }
      await IptvController.instance.setM3uEpgFile(widget.playlist.id, target.path);
      M3uEpg.clearCacheForFile(target.path);
      if (mounted) setState(() => _epgFilePath = target.path);
      if (mounted) showToast(context, Text('EPG guide uploaded: ${file.name}'), icon: Icons.check_circle_outline);
    } catch (e) {
      if (mounted) showToast(context, Text('EPG upload failed: $e', maxLines: 2, overflow: TextOverflow.ellipsis), icon: Icons.error_outline);
    } finally {
      if (mounted) setState(() => _epgBusy = false);
    }
  }

  Future<void> _selectPhilippinesEpg() async {
    await IptvController.instance.setM3uEpgUrl(widget.playlist.id, philippinesEpgUrl);
    if (mounted) setState(() => _epgFilePath = null);
    if (mounted) showToast(context, const Text('Philippines EPG selected. Channel tvg-id must match.'), icon: Icons.info_outline);
  }

  Future<void> _removeEpg() async {
    await IptvController.instance.setM3uEpgUrl(widget.playlist.id, null);
    if (mounted) setState(() => _epgFilePath = null);
    if (mounted) showToast(context, const Text('EPG guide cleared.'), icon: Icons.info_outline);
  }

  void _showEpgSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: VyseColors.surfaceHi,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: VyseColors.textFaint, borderRadius: BorderRadius.circular(4)))),
          const SizedBox(height: 18),
          const Text('Programme guide (EPG)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 5),
          Text(_epgLabel, style: TextStyle(fontSize: 12, color: _hasEpg ? const Color(0xFF45D483) : VyseColors.textDim)),
          const SizedBox(height: 12),
          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.upload_file_rounded), title: const Text('Upload guide'), subtitle: const Text('XMLTV, .gz-compressed XMLTV or JSON'), onTap: _epgBusy ? null : () { Navigator.pop(ctx); _uploadEpg(); }),
          ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.public_rounded), title: const Text('Philippines EPG'), subtitle: const Text('EPG.PW · tvg-id matching required'), onTap: () { Navigator.pop(ctx); _selectPhilippinesEpg(); }),
          if (_hasEpg) ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.delete_outline_rounded, color: Color(0xFFFF7A7C)), title: const Text('Clear guide'), onTap: () { Navigator.pop(ctx); _removeEpg(); }),
          Text('Programme matching uses each channel’s tvg-id. Philippines guide coverage and freshness depend on the third-party EPG.PW source.', style: TextStyle(fontSize: 11, height: 1.4, color: VyseColors.textDim)),
        ]),
      )),
    );
  }

  Future<void> _showGroups(List<String> groups) async {
    _groupSearch.clear();
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: VyseColors.surfaceHi,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, update) {
        final q = _groupSearch.text.trim().toLowerCase();
        final shown = groups.where((g) => g.toLowerCase().contains(q)).toList();
        return SafeArea(child: SizedBox(height: MediaQuery.sizeOf(ctx).height * .72, child: Column(children: [
          Padding(padding: const EdgeInsets.all(18), child: Row(children: [const Expanded(child: Text('Playlist groups', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))), Text('${groups.length}') ])),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: TextField(controller: _groupSearch, onChanged: (_) => update(() {}), decoration: InputDecoration(hintText: 'Search groups', prefixIcon: const Icon(Icons.search_rounded), filled: true, fillColor: VyseColors.bg, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none)))),
          Expanded(child: ListView(children: [
            ListTile(title: const Text('All channels'), trailing: _group == null ? Icon(Icons.check_rounded, color: VyseColors.accent) : null, onTap: () { setState(() => _group = null); Navigator.pop(ctx); }),
            for (final g in shown) ListTile(title: Text(g, maxLines: 1, overflow: TextOverflow.ellipsis), trailing: _group == g ? Icon(Icons.check_rounded, color: VyseColors.accent) : null, onTap: () { setState(() => _group = g); Navigator.pop(ctx); }),
          ])),
        ])));
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
    final pl = _playlist;
    final groups = <String>{for (final c in pl.channels) if (c.group.isNotEmpty) c.group}.toList()..sort();
    final q = _text.text.trim().toLowerCase();
    final list = [for (final c in pl.channels) if ((_group == null || c.group == _group) && (q.isEmpty || c.name.toLowerCase().contains(q))) c];
    final epgFilePath = _epgFilePath ?? pl.epgFilePath;
    final items = [for (final c in list) LiveItem.m3u(c, playlist: pl.name, epgUrl: pl.epgUrl, epgFilePath: epgFilePath)];
    final phone = Layout.isPhone(context);
    final mediaSize = MediaQuery.sizeOf(context);
    final tvLayout = PlatformDetector.isTV();
    // Use this page's actual layout constraints, not only the outer
    // MediaQuery size. ShellRoute can preserve a stale/full-screen MediaQuery
    // while the child is laid out in a rotated app window.
    final phoneLandscape = Platform.isAndroid &&
        !tvLayout &&
        mediaSize.shortestSide < 600 &&
        constraints.maxWidth > constraints.maxHeight;
    if ((phoneLandscape && AppSettings.m3uLandscapePhone.value) || tvLayout) {
      return M3uLandscapeLiveView(
        playlist: pl,
        channels: pl.channels,
        epgUrl: pl.epgUrl,
        epgFilePath: epgFilePath,
        onManageEpg: _showEpgSheet,
        onUsePortrait: Platform.isAndroid && !tvLayout ? () => _setPhoneLandscape(false) : null,
        onRefresh: () { IptvController.instance.refreshM3uPlaylist(pl.id); },
        phoneMode: phoneLandscape && AppSettings.m3uLandscapePhone.value,
      );
    }
    final columns = phone ? 3 : (MediaQuery.sizeOf(context).width < 1100 ? 5 : 6);
    return ColoredBox(color: VyseColors.bg, child: Stack(children: [
      const Positioned(top: -220, right: -160, child: PageGlow()),
      PageScrollbar(controller: _scroll, child: CustomScrollView(controller: _scroll, slivers: [
        SliverToBoxAdapter(child: Padding(
          padding: EdgeInsets.fromLTRB(Layout.inset(context), Layout.topChrome(context) + 8, pageRight(context), 12),
          child: Row(children: [
            IconButton(tooltip: 'Back to playlists', onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.arrow_back_rounded)),
            Expanded(child: Text(pl.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
            if (Platform.isAndroid && !tvLayout) IconButton(tooltip: 'Use landscape channel layout', onPressed: () => _setPhoneLandscape(true), icon: const Icon(Icons.screen_rotation_rounded)),
            const SizedBox(width: 6),
            Pressable(
              onTap: _showEpgSheet,
              tooltip: _hasEpg ? 'Manage EPG' : 'Set EPG',
              focusRadius: 20,
              builder: (_, __, ___) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                decoration: BoxDecoration(
                  color: _hasEpg ? const Color(0x222BD67B) : VyseColors.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _hasEpg ? const Color(0x6645D483) : VyseColors.stroke),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.tv_rounded, size: 14, color: _hasEpg ? const Color(0xFF45D483) : VyseColors.textDim),
                    const SizedBox(width: 5),
                    Text(_hasEpg ? 'EPG active' : 'Set EPG', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _hasEpg ? const Color(0xFF45D483) : VyseColors.textDim)),
                  ],
                ),
              ),
            ),
            PopupMenuButton<String>(color: VyseColors.surfaceHi, onSelected: (v) {
              if (v == 'epg') _showEpgSheet();
              if (v == 'refresh') IptvController.instance.refreshM3uPlaylist(pl.id).then((_) { if (mounted) showToast(context, const Text('Playlist refreshed.'), icon: Icons.check_circle_outline); }).catchError((e) { if (mounted) showToast(context, Text('Refresh failed: $e'), icon: Icons.error_outline); });
            }, itemBuilder: (_) => const [PopupMenuItem(value: 'epg', child: Text('Manage EPG')), PopupMenuItem(value: 'refresh', child: Text('Refresh playlist'))]),
          ]),
        )),
        SliverToBoxAdapter(child: Padding(padding: EdgeInsets.fromLTRB(Layout.inset(context), 0, pageRight(context), 12), child: Text('${pl.channels.length} channels  ·  ${groups.length} groups', style: TextStyle(fontSize: 12, color: VyseColors.textDim)))),
        SliverPersistentHeader(pinned: true, delegate: _M3uToolbarDelegate(height: 58, child: Container(
          color: VyseColors.bg,
          padding: EdgeInsets.fromLTRB(Layout.inset(context), 4, pageRight(context), 8),
          child: Row(children: [
            Expanded(child: SizedBox(height: 44, child: _Filter(controller: _text, hint: 'Search channels'))),
            const SizedBox(width: 7),
            IconButton.filledTonal(tooltip: 'Choose group', onPressed: () => _showGroups(groups), icon: const Icon(Icons.list_rounded)),
            IconButton.filledTonal(tooltip: _gridView ? 'List view' : 'Grid view', onPressed: () => setState(() => _gridView = !_gridView), icon: Icon(_gridView ? Icons.view_list_rounded : Icons.grid_view_rounded)),
          ]),
        ))),
        if (groups.isNotEmpty) SliverToBoxAdapter(child: SizedBox(height: 44, child: ListView(scrollDirection: Axis.horizontal, padding: EdgeInsets.fromLTRB(Layout.inset(context), 2, pageRight(context), 8), children: [
          FilterChipPill(label: 'All', selected: _group == null, onTap: () => setState(() => _group = null)),
          for (final g in groups.take(12)) Padding(padding: const EdgeInsets.only(left: 8), child: FilterChipPill(label: g, selected: _group == g, onTap: () => setState(() => _group = g))),
        ]))),
        if (list.isEmpty) const SliverToBoxAdapter(child: EmptyState(icon: Icons.search_off_rounded, title: 'No matches', body: 'Try another group or search term.'))
        else if (_gridView) SliverPadding(padding: EdgeInsets.fromLTRB(Layout.inset(context), 2, pageRight(context), 0), sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: columns, mainAxisSpacing: 12, crossAxisSpacing: 10, childAspectRatio: .82),
          itemCount: list.length,
          itemBuilder: (context, i) => _M3uChannelCard(channel: list[i], onTap: () => openLivePlayer(context, items, i)),
        ))
        else SliverPadding(padding: EdgeInsets.fromLTRB(Layout.inset(context), 0, pageRight(context), 0), sliver: SliverList.builder(
          itemCount: list.length,
          itemBuilder: (context, i) => ListTile(contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), leading: SizedBox(width: 52, height: 42, child: NetImage(url: list[i].logo, fallback: Icons.live_tv_rounded)), title: Text(list[i].name, maxLines: 2, overflow: TextOverflow.ellipsis), subtitle: list[i].group.isEmpty ? null : Text(list[i].group, maxLines: 1, overflow: TextOverflow.ellipsis), onTap: () => openLivePlayer(context, items, i)),
        )),
        SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
      ])),
    ]));
    });
  }
}

class _M3uToolbarDelegate extends SliverPersistentHeaderDelegate {
  _M3uToolbarDelegate({required this.height, required this.child});
  final double height;
  final Widget child;
  @override double get minExtent => height;
  @override double get maxExtent => height;
  @override Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) => child;
  @override bool shouldRebuild(covariant _M3uToolbarDelegate oldDelegate) => oldDelegate.child != child;
}

class _M3uChannelCard extends StatelessWidget {
  const _M3uChannelCard({required this.channel, required this.onTap});
  final M3uChannel channel;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    tooltip: channel.name,
    focusRadius: 14,
    builder: (_, __, ___) => Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: VyseColors.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: VyseColors.stroke)),
      child: Column(children: [
        Expanded(child: Center(child: channel.logo.isEmpty ? Icon(Icons.live_tv_rounded, size: 30, color: VyseColors.textFaint) : NetImage(url: channel.logo, fit: BoxFit.contain, fallback: Icons.live_tv_rounded))),
        const SizedBox(height: 6),
        Text(channel.name, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, height: 1.2, fontWeight: FontWeight.w700)),
      ]),
    ),
  );
}
