import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme.dart';
import '../../data/live_tv/live_tv.dart';
import '../../models/iptv/m3u_models.dart';
import '../../models/iptv/iptv_models.dart';
import '../../services/iptv/m3u_epg.dart';
import 'live_tv_player_page.dart';

// Combined Android build: includes TV remote playback and sports fullscreen behavior.
/// Immersive, TV-first M3U layout for Android TV and Android phones in landscape.
/// Portrait phones continue using the original M3U screen; EPG stays compact below video.
class M3uLandscapeLiveView extends StatefulWidget {
  const M3uLandscapeLiveView({super.key, required this.playlist, required this.channels, required this.epgUrl, required this.epgFilePath, required this.onManageEpg, this.onUsePortrait, required this.onRefresh, this.phoneMode = false});
  final M3uPlaylist playlist;
  final List<M3uChannel> channels;
  final String? epgUrl;
  final String? epgFilePath;
  final VoidCallback onManageEpg;
  final VoidCallback? onUsePortrait;
  final VoidCallback onRefresh;
  final bool phoneMode;
  @override
  State<M3uLandscapeLiveView> createState() => _M3uLandscapeLiveViewState();
}

class _M3uLandscapeLiveViewState extends State<M3uLandscapeLiveView> {
  static const purple = Color(0xFF7138F4);
  static const cyan = Color(0xFF65D9E8);
  String group = 'All channels';
  String query = '';
  final favorites = <String>{};
  final recent = <M3uChannel>[];
  M3uChannel? selected;
  List<EpgEntry> guide = const [];
  Timer? clock;
  Timer? _fullscreenTimer;
  bool _playerStarted = false;
  bool _playerFullscreen = false;
  bool _playerIsPlaying = false;
  // Hide the landscape category/channel browser while the TV player owns playback.
  // MPV can hand video rendering to a native surface, which may otherwise expose
  // the still-mounted browser panels behind the player route.
  bool _tvPlaybackActive = false;
  String? _focusedChannelUrl;
  @override
  void initState() {
    super.initState();
    // Edge-to-edge landscape playlist on Android phone and TV.
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
    selected = widget.channels.isEmpty ? null : widget.channels.first;
    loadGuide(selected);
    clock = Timer.periodic(const Duration(minutes: 1), (_) { if (mounted) setState(() {}); });
  }
  @override
  void dispose() {
    clock?.cancel();
    _fullscreenTimer?.cancel();
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }
  Future<void> loadGuide(M3uChannel? c) async {
    if (c == null || c.tvgId.isEmpty) { if (mounted) setState(() => guide = const []); return; }
    final f = widget.epgFilePath;
    final u = widget.epgUrl;
    final result = f != null && f.isNotEmpty ? await M3uEpg.fetchFile(f, c.tvgId) : u != null && u.isNotEmpty ? await M3uEpg.fetch(u, c.tvgId) : const <EpgEntry>[];
    if (mounted && selected?.tvgId == c.tvgId) setState(() => guide = result);
  }
  List<String> get groups {
    final g = <String>{for (final c in widget.channels) if (c.group.isNotEmpty) c.group}.toList()..sort();
    return ['All channels', 'Favorites', 'Recently watched', ...g];
  }
  List<M3uChannel> get filtered {
    Iterable<M3uChannel> source = widget.channels;
    if (group == 'Favorites') source = source.where((c) => favorites.contains(c.url));
    else if (group == 'Recently watched') source = recent;
    else if (group != 'All channels') source = source.where((c) => c.group == group);
    final q = query.toLowerCase().trim();
    if (q.isNotEmpty) source = source.where((c) => c.name.toLowerCase().contains(q) || c.group.toLowerCase().contains(q));
    return source.toList();
  }
  String time(DateTime d) => d.hour.toString().padLeft(2, '0') + ':' + d.minute.toString().padLeft(2, '0');
  void _resetFullscreenTimer() {
    _fullscreenTimer?.cancel();
    if (!widget.phoneMode || !_playerStarted || !_playerIsPlaying || _playerFullscreen) return;
    _fullscreenTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _playerStarted && _playerIsPlaying) {
        setState(() => _playerFullscreen = true);
      }
    });
  }

  void _onPlayerPlayingChanged(bool playing) {
    _playerIsPlaying = playing;
    if (!playing) {
      _fullscreenTimer?.cancel();
      return;
    }
    _resetFullscreenTimer();
  }

  void _exitEmbeddedPlayer() {
    _fullscreenTimer?.cancel();
    setState(() {
      _playerStarted = false;
      _playerFullscreen = false;
      _playerIsPlaying = false;
    });
  }

  Future<void> watch(M3uChannel c) async {
    final list = filtered;
    final items = [for (final channel in list) LiveItem.m3u(channel, playlist: widget.playlist.name, epgUrl: widget.epgUrl, epgFilePath: widget.epgFilePath)];
    final index = list.indexWhere((x) => x.url == c.url);
    setState(() { selected = c; recent.removeWhere((x) => x.url == c.url); recent.insert(0, c); if (recent.length > 20) recent.removeLast(); });
    unawaited(loadGuide(c));
    if (widget.phoneMode) {
      _fullscreenTimer?.cancel();
      setState(() {
        _playerStarted = true;
        _playerFullscreen = false;
        _playerIsPlaying = false;
      });
    } else {
      // The native MPV surface can leave the Flutter route visible behind playback.
      // Replace the landscape browser with a clean black surface until the player exits.
      setState(() => _tvPlaybackActive = true);
      try {
        await openLivePlayer(
          context,
          items.isEmpty
              ? [LiveItem.m3u(c, playlist: widget.playlist.name, epgUrl: widget.epgUrl, epgFilePath: widget.epgFilePath)]
              : items,
          index < 0 ? 0 : index,
          forceLandscape: true,
        );
      } finally {
        if (mounted) setState(() => _tvPlaybackActive = false);
      }
    }
  }
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final phone = size.shortestSide < 600;
    final side = phone ? 112.0 : 190.0;
    final mid = phone ? 180.0 : 270.0;
    final list = filtered;
    final now = DateTime.now();
    final current = guide.where((e) => e.isNow).firstOrNull;
    final next = guide.where((e) => e.start.isAfter(now)).firstOrNull;
    final pct = current == null ? 0.0 : (now.difference(current.start).inSeconds / current.stop.difference(current.start).inSeconds).clamp(0.0, 1.0);
    final playerItems = [
      for (final channel in widget.channels)
        LiveItem.m3u(channel, playlist: widget.playlist.name, epgUrl: widget.epgUrl, epgFilePath: widget.epgFilePath)
    ];
    final playerIndex = selected == null ? 0 : widget.channels.indexWhere((c) => c.url == selected!.url);
    return Scaffold(
      backgroundColor: const Color(0xFF090914),
      body: _tvPlaybackActive
          ? const ColoredBox(color: Colors.black)
          : LayoutBuilder(builder: (context, constraints) {
        final headerHeight = phone ? 34.0 : 44.0;
        final footerHeight = 16.0;
        final availableHeight = (constraints.maxHeight - headerHeight - footerHeight - 7).clamp(0.0, constraints.maxHeight).toDouble();
        final previewHeight = availableHeight * .78;
        final previewBottom = constraints.maxHeight - (headerHeight + 6 + previewHeight);
        return Listener(
          onPointerDown: (_) => _resetFullscreenTimer(),
          onPointerSignal: (_) => _resetFullscreenTimer(),
          child: Stack(children: [
            Column(children: [
        SizedBox(height: phone ? 34 : 44, child: Padding(padding: EdgeInsets.symmetric(horizontal: phone ? 8 : 20), child: Row(children: [
          const Icon(Icons.play_circle_fill_rounded, color: purple, size: 26), const SizedBox(width: 7),
          const Text('MannyPlay', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(width: 16), Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: BoxDecoration(color: purple.withValues(alpha: .25), borderRadius: BorderRadius.circular(8)), child: const Text('LIVE TV', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900))),
          const SizedBox(width: 10), Expanded(child: Text(widget.playlist.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70))),
          if (widget.onUsePortrait != null) IconButton(tooltip: 'Use original portrait channel list', onPressed: widget.onUsePortrait, icon: const Icon(Icons.stay_current_portrait_rounded, size: 19)),
          IconButton(tooltip: 'Refresh playlist', onPressed: widget.onRefresh, icon: const Icon(Icons.refresh_rounded, size: 19)),
          IconButton(tooltip: 'Manage EPG', onPressed: widget.onManageEpg, icon: const Icon(Icons.event_note_rounded, size: 19)),
          Text(time(now), style: const TextStyle(color: Colors.white60, fontSize: 11)),
        ]))),
        Expanded(child: Row(children: [
          SizedBox(width: side, child: ColoredBox(color: const Color(0xFF111020), child: Column(children: [
            Padding(padding: const EdgeInsets.all(8), child: Text('CATEGORIES', style: TextStyle(fontSize: phone ? 8 : 10, letterSpacing: 1, color: Colors.white60, fontWeight: FontWeight.w900))),
            Expanded(child: ListView.builder(itemCount: groups.length, itemBuilder: (ctx, i) {
              final g = groups[i]; final active = group == g;
              return Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2), child: Material(color: active ? purple : Colors.transparent, borderRadius: BorderRadius.circular(8), child: InkWell(autofocus: i == 0, onTap: () => setState(() => group = g), child: Padding(padding: EdgeInsets.symmetric(horizontal: phone ? 5 : 10, vertical: phone ? 8 : 11), child: Text(g, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: phone ? 9 : 11, fontWeight: FontWeight.w700))))));
            })),
          ]))),
          SizedBox(width: mid, child: ColoredBox(color: const Color(0xFF151326), child: Column(children: [
            Padding(padding: const EdgeInsets.fromLTRB(7, 7, 4, 4), child: Row(children: [Expanded(child: Text(group.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: Colors.white60))), IconButton(tooltip: 'Favorites', visualDensity: VisualDensity.compact, onPressed: () => setState(() => group = 'Favorites'), icon: const Icon(Icons.star_outline_rounded, size: 17, color: cyan))])),
            Padding(padding: const EdgeInsets.fromLTRB(7, 0, 7, 6), child: SizedBox(height: phone ? 30 : 36, child: TextField(onChanged: (v) => setState(() => query = v), style: const TextStyle(fontSize: 11), decoration: InputDecoration(hintText: 'Search channels', prefixIcon: const Icon(Icons.search_rounded, size: 16), filled: true, fillColor: const Color(0xFF0D0B19), contentPadding: const EdgeInsets.symmetric(vertical: 3), border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none))))),
            // Keep TV remote focus on each channel row; OK/Enter is handled by its parent Focus.
            Expanded(child: FocusTraversalGroup(child: ListView.builder(itemCount: list.length, itemBuilder: (ctx, i) {
              final c = list[i];
              final active = selected?.url == c.url;
              final focused = _focusedChannelUrl == c.url;
              final fav = favorites.contains(c.url);
              final tvMode = !widget.phoneMode;
              return Focus(
                autofocus: tvMode && i == 0,
                canRequestFocus: true,
                descendantsAreFocusable: !tvMode,
                onFocusChange: (hasFocus) {
                  if (tvMode && mounted) setState(() => _focusedChannelUrl = hasFocus ? c.url : (_focusedChannelUrl == c.url ? null : _focusedChannelUrl));
                },
                onKeyEvent: (node, event) {
                  if (tvMode && event is KeyDownEvent &&
                      (event.logicalKey == LogicalKeyboardKey.select ||
                       event.logicalKey == LogicalKeyboardKey.enter ||
                       event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                       event.logicalKey == LogicalKeyboardKey.space ||
                       event.logicalKey == LogicalKeyboardKey.gameButtonA)) {
                    watch(c);
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Material(
                    color: active ? purple : focused ? purple.withValues(alpha: .42) : Colors.transparent,
                    borderRadius: BorderRadius.circular(7),
                    child: InkWell(
                      autofocus: !tvMode && i == 0,
                      onTap: () => watch(c),
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: phone ? 5 : 8, vertical: phone ? 5 : 8),
                        child: Row(children: [
                          SizedBox(width: phone ? 22 : 30, height: phone ? 22 : 28, child: c.logo.isEmpty ? const Icon(Icons.live_tv_rounded, size: 17, color: Colors.white54) : Image.network(c.logo, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.live_tv_rounded, size: 17, color: Colors.white54))),
                          const SizedBox(width: 5),
                          Expanded(child: Text(c.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: phone ? 9 : 11, fontWeight: active || focused ? FontWeight.w800 : FontWeight.w600))),
                          Focus(
                            canRequestFocus: !tvMode,
                            child: IconButton(
                              tooltip: fav ? 'Unfavorite' : 'Favorite',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => setState(() { fav ? favorites.remove(c.url) : favorites.add(c.url); }),
                              icon: Icon(fav ? Icons.star_rounded : Icons.star_outline_rounded, size: 15, color: fav ? cyan : Colors.white38),
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ),
                ),
              );
            }))),
          ]))),
          Expanded(child: Padding(padding: EdgeInsets.all(phone ? 4 : 6), child: Column(children: [
            Expanded(flex: 8, child: ClipRRect(borderRadius: BorderRadius.circular(10), child: Container(color: const Color(0xFF17152A), child: Stack(children: [
              Center(child: Column(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.live_tv_rounded, size: 48, color: purple), const SizedBox(height: 8), Text(selected?.name ?? 'Choose a channel', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)), const SizedBox(height: 4), const Text('Tap a channel to start playback', style: TextStyle(color: Colors.white54, fontSize: 10))])),
              Positioned(left: 8, top: 8, child: Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4), decoration: BoxDecoration(color: const Color(0xFFD93455), borderRadius: BorderRadius.circular(5)), child: const Text('LIVE', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900)))),
            ])))),
            const SizedBox(height: 3),
            Expanded(flex: 2, child: Container(padding: EdgeInsets.symmetric(horizontal: phone ? 6 : 9, vertical: phone ? 4 : 6), decoration: BoxDecoration(color: const Color(0xFF17132A), borderRadius: BorderRadius.circular(9), border: Border.all(color: const Color(0xFF30264D)),), child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
              Row(children: [const Icon(Icons.circle, size: 7, color: cyan), const SizedBox(width: 6), const Text('NOW', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1.3, color: cyan)), const Spacer(), Text(current == null ? 'EPG unavailable' : current.stop.difference(now).inMinutes.toString() + ' min left', style: const TextStyle(fontSize: 9, color: Colors.white60))]),
              const SizedBox(height: 2), Text(current?.title ?? selected?.name ?? 'No programme information', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: phone ? 10 : 12, fontWeight: FontWeight.w900)),
              const SizedBox(height: 3), Row(children: [Text(current == null ? '--:--' : time(current.start), style: const TextStyle(fontSize: 8, color: cyan)), const SizedBox(width: 4), Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: pct, minHeight: 3, backgroundColor: const Color(0xFF39314D), valueColor: const AlwaysStoppedAnimation(cyan)))), const SizedBox(width: 4), Text(current == null ? '--:--' : time(current.stop), style: const TextStyle(fontSize: 8, color: cyan))]),
              const SizedBox(height: 2), Text('NEXT  ' + (next == null ? '—' : time(next.start) + '  ' + next.title), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: Colors.white60)),
            ]))),
          ]))),
        ])),
        SizedBox(height: 16, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Row(children: [const Text('D-PAD: Browse    •    OK: Play    •    STAR: Favorite', style: TextStyle(fontSize: 8, color: Colors.white38)), const Spacer(), Text(widget.channels.length.toString() + ' CHANNELS', style: const TextStyle(fontSize: 8, color: Colors.white38))]))),
            ]),
            if (widget.phoneMode && _playerStarted && playerItems.isNotEmpty)
              AnimatedPositioned(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeInOutCubic,
                left: _playerFullscreen ? 0 : side + mid + 6,
                top: _playerFullscreen ? 0 : headerHeight + 6,
                right: _playerFullscreen ? 0 : 6,
                bottom: _playerFullscreen ? 0 : previewBottom,
                child: ClipRRect(
                  borderRadius: _playerFullscreen ? BorderRadius.zero : BorderRadius.circular(12),
                  child: LiveTvPlayerPage(
                    key: const ValueKey('m3u-phone-landscape-embedded-player'),
                    items: playerItems,
                    index: playerIndex < 0 ? 0 : playerIndex,
                    forceLandscape: true,
                    embedded: true,
                    embeddedFullscreen: _playerFullscreen,
                    onToggleFullscreen: () {
                      _fullscreenTimer?.cancel();
                      setState(() => _playerFullscreen = !_playerFullscreen);
                      _resetFullscreenTimer();
                    },
                    onExit: _exitEmbeddedPlayer,
                    onPlayingChanged: _onPlayerPlayingChanged,
                  ),
                ),
              ),
          ]),
        );
      }),
    );
  }
}
