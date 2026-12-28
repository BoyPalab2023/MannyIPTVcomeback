import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/theme.dart';
import '../../data/live_tv/live_tv.dart';
import '../../models/iptv/m3u_models.dart';
import '../../models/iptv/iptv_models.dart';
import '../../services/iptv/m3u_epg.dart';
import 'live_tv_player_page.dart';

/// TV-first M3U layout. Used on Android TV and Android phones in landscape.
/// Portrait phones continue using the original M3U screen.
class M3uLandscapeLiveView extends StatefulWidget {
  const M3uLandscapeLiveView({super.key, required this.playlist, required this.channels, required this.epgUrl, required this.epgFilePath, required this.onManageEpg, required this.onRefresh});
  final M3uPlaylist playlist;
  final List<M3uChannel> channels;
  final String? epgUrl;
  final String? epgFilePath;
  final VoidCallback onManageEpg;
  final VoidCallback onRefresh;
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
  @override
  void initState() {
    super.initState();
    selected = widget.channels.isEmpty ? null : widget.channels.first;
    loadGuide(selected);
    clock = Timer.periodic(const Duration(minutes: 1), (_) { if (mounted) setState(() {}); });
  }
  @override
  void dispose() { clock?.cancel(); super.dispose(); }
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
  void watch(M3uChannel c) {
    final list = filtered;
    final items = [for (final channel in list) LiveItem.m3u(channel, playlist: widget.playlist.name, epgUrl: widget.epgUrl, epgFilePath: widget.epgFilePath)];
    final index = list.indexWhere((x) => x.url == c.url);
    setState(() { selected = c; recent.removeWhere((x) => x.url == c.url); recent.insert(0, c); if (recent.length > 20) recent.removeLast(); });
    openLivePlayer(
      context,
      items.isEmpty
          ? [LiveItem.m3u(c, playlist: widget.playlist.name, epgUrl: widget.epgUrl, epgFilePath: widget.epgFilePath)]
          : items,
      index < 0 ? 0 : index,
      forceLandscape: true,
    );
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
    return Scaffold(
      backgroundColor: const Color(0xFF090914),
      body: SafeArea(child: Column(children: [
        SizedBox(height: phone ? 38 : 54, child: Padding(padding: EdgeInsets.symmetric(horizontal: phone ? 8 : 20), child: Row(children: [
          const Icon(Icons.play_circle_fill_rounded, color: purple, size: 26), const SizedBox(width: 7),
          const Text('MannyPlay', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          const SizedBox(width: 16), Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: BoxDecoration(color: purple.withValues(alpha: .25), borderRadius: BorderRadius.circular(8)), child: const Text('LIVE TV', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900))),
          const SizedBox(width: 10), Expanded(child: Text(widget.playlist.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70))),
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
            Expanded(child: ListView.builder(itemCount: list.length, itemBuilder: (ctx, i) {
              final c = list[i]; final active = selected?.url == c.url; final fav = favorites.contains(c.url);
              return Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2), child: Material(color: active ? purple : Colors.transparent, borderRadius: BorderRadius.circular(7), child: InkWell(autofocus: i == 0, onTap: () { setState(() => selected = c); loadGuide(c); }, onDoubleTap: () => watch(c), child: Padding(padding: EdgeInsets.symmetric(horizontal: phone ? 5 : 8, vertical: phone ? 5 : 8), child: Row(children: [
                SizedBox(width: phone ? 22 : 30, height: phone ? 22 : 28, child: c.logo.isEmpty ? const Icon(Icons.live_tv_rounded, size: 17, color: Colors.white54) : Image.network(c.logo, fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.live_tv_rounded, size: 17, color: Colors.white54))),
                const SizedBox(width: 5), Expanded(child: Text(c.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: phone ? 9 : 11, fontWeight: active ? FontWeight.w800 : FontWeight.w600))),
                IconButton(tooltip: fav ? 'Unfavorite' : 'Favorite', visualDensity: VisualDensity.compact, onPressed: () => setState(() { fav ? favorites.remove(c.url) : favorites.add(c.url); }), icon: Icon(fav ? Icons.star_rounded : Icons.star_outline_rounded, size: 15, color: fav ? cyan : Colors.white38)),
              ])))));
            })),
          ]))),
          Expanded(child: Padding(padding: EdgeInsets.all(phone ? 6 : 10), child: Column(children: [
            Expanded(flex: 6, child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Container(color: const Color(0xFF17152A), child: Stack(children: [
              Center(child: Column(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.live_tv_rounded, size: 48, color: purple), const SizedBox(height: 8), Text(selected?.name ?? 'Choose a channel', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)), const SizedBox(height: 4), const Text('Select WATCH to start playback', style: TextStyle(color: Colors.white54, fontSize: 10))])),
              Positioned(left: 8, top: 8, child: Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4), decoration: BoxDecoration(color: const Color(0xFFD93455), borderRadius: BorderRadius.circular(5)), child: const Text('LIVE', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900)))),
              Positioned(right: 8, bottom: 8, child: FilledButton.icon(onPressed: selected == null ? null : () => watch(selected!), icon: const Icon(Icons.play_arrow_rounded), label: const Text('WATCH'))),
            ])))),
            const SizedBox(height: 7),
            Expanded(flex: 4, child: Container(padding: EdgeInsets.all(phone ? 8 : 13), decoration: BoxDecoration(color: const Color(0xFF17132A), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFF30264D)),), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [const Icon(Icons.circle, size: 7, color: cyan), const SizedBox(width: 6), const Text('NOW', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: 1.3, color: cyan)), const Spacer(), Text(current == null ? 'EPG unavailable' : current.stop.difference(now).inMinutes.toString() + ' min left', style: const TextStyle(fontSize: 9, color: Colors.white60))]),
              const SizedBox(height: 5), Text(current?.title ?? selected?.name ?? 'No programme information', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: phone ? 11 : 15, fontWeight: FontWeight.w900)),
              const SizedBox(height: 6), Row(children: [Text(current == null ? '--:--' : time(current.start), style: const TextStyle(fontSize: 9, color: cyan)), const SizedBox(width: 5), Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: pct, minHeight: 4, backgroundColor: const Color(0xFF39314D), valueColor: const AlwaysStoppedAnimation(cyan)))), const SizedBox(width: 5), Text(current == null ? '--:--' : time(current.stop), style: const TextStyle(fontSize: 9, color: cyan))]),
              const SizedBox(height: 7), Text('NEXT  ' + (next == null ? '—' : time(next.start)), style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: Colors.white54)),
              const SizedBox(height: 3), Expanded(child: Text(next?.title ?? 'No next programme in the guide.', maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white))),
            ]))),
          ]))),
        ])),
        SizedBox(height: 22, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Row(children: [const Text('OK / TAP: Select    •    DOUBLE TAP: Watch    •    STAR: Favorite', style: TextStyle(fontSize: 8, color: Colors.white38)), const Spacer(), Text(widget.channels.length.toString() + ' CHANNELS', style: const TextStyle(fontSize: 8, color: Colors.white38))]))),
      ])),
    );
  }
}
