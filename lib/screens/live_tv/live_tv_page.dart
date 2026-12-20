import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/format.dart';
import '../../core/layout.dart';
import '../../core/nav.dart';
import '../../core/theme.dart';
import '../../core/tv_theme.dart';
import '../../data/live_tv/channel_catalog.dart';
import '../../data/live_tv/live_tv.dart';
import '../../data/live_tv/live_favorites.dart';
import '../../data/live_tv/live_smart_channels.dart';
import '../../data/live_tv/portal_names.dart';
import '../../models/iptv/iptv_models.dart';
import '../../models/iptv/m3u_models.dart';
import '../../services/iptv/hardcoded_channels.dart';
import '../../services/iptv/iptv_network.dart' show CatalogSource;
import '../../dpad/dpad_traversal.dart';
import '../../dpad/focusable_wrapper.dart';
import '../../widgets/common.dart';
import 'live_tv_widgets.dart';
import '../../widgets/media_rows.dart';
import '../../widgets/page_scrollbar.dart';
import '../../widgets/section_chrome.dart';
import 'live_tv_pages.dart';
import 'live_tv_player_page.dart' show openLivePlayer;
import 'matches_view.dart';
import 'portal_browser_page.dart';
import '../../core/manny_icon.dart';

/// Live TV: featured channels found across portals, the portal manager, and M3U playlists.
class LiveTvPage extends StatefulWidget {
  const LiveTvPage({super.key});

  @override
  State<LiveTvPage> createState() => _LiveTvPageState();
}

class _LiveTvPageState extends State<LiveTvPage> {
  // Always enter Live TV on its main Channels page; playback history never auto-opens a player.
  final _scroll = ScrollController();
  final _searchFieldKey = GlobalKey();
  int _tab = 0;
  String? _favGroup;
  final _search = TextEditingController();
  String? _smartRuleId;

  @override
  void initState() {
    super.initState();
    ensureIptvStarted();
    _search.addListener(() => setState(() {}));
    PortalNames.load();
    LiveSmartChannels.load();
    LiveFavorites.load();
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _pick(int i) {
    setState(() => _tab = i);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final phone = Layout.isPhone(context);
    final androidPhone = phone && defaultTargetPlatform == TargetPlatform.android;
    final inset = Layout.inset(context);
    final right = pageRight(context);
    final top = Layout.topChrome(context) + (phone ? 12 : 34);
    final tabs = <Widget>[
      FilterChipPill(
        label: 'Favorites${LiveFavorites.saved.value.isEmpty ? '' : ' · ${LiveFavorites.saved.value.length}'}',
        icon: Icons.star_rounded,
        selected: _tab == 4,
        tab: true, onTap: () => _pick(4),
      ),
      FilterChipPill(label: 'Matches', icon: Icons.sports_soccer_rounded, selected: _tab == 3, tab: true, onTap: () => _pick(3)),
      FilterChipPill(label: 'Channels', icon: Icons.live_tv_rounded, selected: _tab == 0, tab: true, onTap: () => _pick(0)),
      FilterChipPill(
        label: 'Portals${iptv.verified.isEmpty ? '' : ' · ${iptv.verified.length}'}',
        icon: Icons.dns_rounded,
        selected: _tab == 1,
        tab: true, onTap: () => _pick(1),
      ),
      FilterChipPill(
        label: 'Playlists${iptv.m3uPlaylists.isEmpty ? '' : ' · ${iptv.m3uPlaylists.length}'}',
        icon: Icons.playlist_play_rounded,
        selected: _tab == 2,
        tab: true, onTap: () => _pick(2),
      ),
    ];

    return ColoredBox(
      color: VyseColors.bg,
      child: Stack(children: [
        const Positioned(top: -220, right: -160, child: PageGlow()),
        PageScrollbar(
          controller: _scroll,
          child: ListenableBuilder(
            listenable: Listenable.merge([iptv, LiveFavorites.saved, PortalNames.changes, LiveSmartChannels.rules]),
            builder: (context, _) => CustomScrollView(controller: _scroll, slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, top, right, 18),
                sliver: SliverToBoxAdapter(
                  child: SectionHeader(title: 'Live TV', subtitle: _tab == 3 ? '' : 'Channels, IPTV portals and your M3U playlists'),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(inset, 0, right, androidPhone ? 18 : 24),
                sliver: SliverToBoxAdapter(
                  child: FadeSlideIn(
                    delay: const Duration(milliseconds: 80),
                    offset: 8,
                    // Keep Android's five Live TV sections in one swipeable navigation rail.
                    // Other platforms retain the existing wrapping layout.
                    child: DpadRail(
                      child: androidPhone
                          ? SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final (index, tab) in tabs.indexed) ...[
                                    if (index > 0) const SizedBox(width: 8),
                                    tab,
                                  ],
                                ],
                              ),
                            )
                          : Wrap(spacing: 8, runSpacing: 8, children: tabs),
                    ),
                  ),
                ),
              ),
              if (iptv.error != null)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 0, right, 16),
                  sliver: SliverToBoxAdapter(child: StatusLine(text: iptv.error!, busy: false)),
                ),
              ...switch (_tab) {
                4 => _favorites(context, inset, right),
                3 => [const SliverToBoxAdapter(child: MatchesView())],
                1 => _portals(context, inset, right),
                2 => _playlists(context, inset, right),
                _ => _channels(context, inset, right),
              },
              SliverToBoxAdapter(child: SizedBox(height: pageBottom(context))),
            ]),
          ),
        ),
        if (_tab == 2)
          Positioned(
            right: 20,
            bottom: pageBottom(context) + 8,
            child: FloatingActionButton.extended(
              heroTag: 'add-m3u-playlist',
              onPressed: iptv.isM3uLoading ? null : _showAddPlaylistSheet,
              backgroundColor: VyseColors.accent,
              foregroundColor: Colors.black,
              icon: const MannyIcon.data(icon: Icons.add_rounded),
              label: const Text('Add Playlist', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ),
      ]),
    );
  }

  Future<void> _showAddPlaylistSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: VyseColors.surfaceHi,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 22),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Container(width: 38, height: 4, decoration: BoxDecoration(color: VyseColors.textFaint, borderRadius: BorderRadius.circular(4)))),
          const SizedBox(height: 18),
          const Text('Add playlist', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          if (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.windows)
            ListTile(contentPadding: EdgeInsets.zero, leading: const MannyIcon.data(icon: Icons.folder_open_rounded), title: const Text('Upload local .m3u file'), subtitle: const Text('Choose a playlist file saved on this device'), onTap: () { Navigator.pop(ctx); _uploadM3u(context); }),
          ListTile(contentPadding: EdgeInsets.zero, leading: const MannyIcon.data(icon: Icons.link_rounded), title: const Text('Add from URL'), subtitle: const Text('Load an online M3U / M3U8 playlist'), onTap: () { Navigator.pop(ctx); _addM3u(context, url: true); }),
          ListTile(contentPadding: EdgeInsets.zero, leading: const MannyIcon.data(icon: Icons.content_paste_rounded), title: const Text('Paste M3U'), subtitle: const Text('Paste playlist contents'), onTap: () { Navigator.pop(ctx); _addM3u(context, url: false); }),
        ]),
      )),
    );
  }

  // ───────── Favorites ─────────

  /// Every channel you starred, from any portal or playlist, in one list. OK plays one, and
  /// Up and Down in the player then go through the rest of them.
  List<Widget> _favorites(BuildContext context, double inset, double right) {
    final all = LiveFavorites.saved.value;
    if (all.isEmpty) {
      return [
        const SliverToBoxAdapter(
          child: EmptyState(
            icon: Icons.star_border_rounded,
            title: 'No favorites yet',
            body: 'Star a channel while it plays, or in a portal\'s list. Every channel you star is kept here.',
          ),
        ),
      ];
    }
    final groups = LiveFavorites.groups;
    final activeGroup = _favGroup != null && groups.contains(_favGroup) ? _favGroup : null;
    final list = activeGroup == null ? all : [for (final c in all) if (c.group == activeGroup) c];
    final items = [for (final c in list) LiveItem.favorite(c)];
    return [
      if (groups.length > 1 || (groups.isNotEmpty && groups.first != 'General'))
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 0, right, 16),
          sliver: SliverToBoxAdapter(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _GroupChip(label: 'All (${all.length})', selected: activeGroup == null, onTap: () => setState(() => _favGroup = null)),
                  for (final g in groups) ...[
                    const SizedBox(width: 8),
                    _GroupChip(
                      label: '$g (${all.where((c) => c.group == g).length})',
                      selected: activeGroup == g,
                      onTap: () => setState(() => _favGroup = g),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
        sliver: SliverList.builder(
          itemCount: list.length,
          itemBuilder: (context, i) => _FavoriteRow(
            channel: list[i],
            onTap: () => openLivePlayer(context, items, i),
            onEditGroup: () => _pickFavoriteGroup(list[i]),
          ),
        ),
      ),
    ];
  }

  Future<void> _pickFavoriteGroup(FavoriteChannel channel) async {
    final ctl = TextEditingController(text: channel.group == 'General' ? '' : channel.group);
    final options = {...LiveFavorites.defaultGroups, ...LiveFavorites.groups}.toList();
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        title: Text('Group for ${channel.title}', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final g in options)
                    ActionChip(
                      label: Text(g),
                      onPressed: () => Navigator.pop(ctx, g),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctl,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                decoration: const InputDecoration(labelText: 'Or type a custom category', labelStyle: TextStyle(color: Colors.white70)),
                onSubmitted: (v) => Navigator.pop(ctx, v),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Save')),
        ],
      ),
    );
    Future.delayed(const Duration(milliseconds: 350), ctl.dispose);
    if (picked == null || !mounted) return;
    LiveFavorites.setGroup(channel.key, picked);
  }

  // ───────── Channels ─────────

  Future<void> _addSmartKeyword(BuildContext context) async {
    final labelCtrl = TextEditingController();
    final kwCtrl = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VyseColors.surface,
        title: const Text('Smart channel group', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: labelCtrl,
              decoration: const InputDecoration(labelText: 'Name (e.g. Motorsports)'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: kwCtrl,
              decoration: const InputDecoration(labelText: 'Keywords, comma-separated (e.g. F1, MotoGP)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (saved == true) {
      final kws = kwCtrl.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
      final label = labelCtrl.text.trim().isEmpty ? (kws.isNotEmpty ? kws.first : '') : labelCtrl.text.trim();
      LiveSmartChannels.addRule(label, kws);
    }
    labelCtrl.dispose();
    kwCtrl.dispose();
  }

  List<Widget> _channels(BuildContext context, double inset, double right) {
    final rules = LiveSmartChannels.rules.value;
    final activeRule = _smartRuleId == null ? null : rules.where((r) => r.id == _smartRuleId).firstOrNull;
    // Search matches the name, short name, category and every keyword ("bein", "f1", "sky news").
    final q = _search.text.trim().toLowerCase();
    bool hit(HardcodedChannel c) {
      if (activeRule != null && !LiveSmartChannels.matchesFeatured(activeRule, c)) return false;
      return q.isEmpty ||
          c.name.toLowerCase().contains(q) ||
          c.short.toLowerCase().contains(q) ||
          c.category.toLowerCase().contains(q) ||
          c.keywords.any((k) => k.toLowerCase().contains(q));
    }

    final smartItems = activeRule == null
        ? const <LiveItem>[]
        : LiveSmartChannels.matchingItems(activeRule, playlists: iptv.m3uPlaylists, favorites: LiveFavorites.saved.value);
    final byCategory = <String, List<HardcodedChannel>>{};
    for (final c in liveChannels) {
      if (hit(c)) byCategory.putIfAbsent(c.category, () => []).add(c);
    }
    final phone = Layout.isPhone(context);
    final androidPhone = phone && defaultTargetPlatform == TargetPlatform.android;
    final tileW = phone ? 230.0 : (MediaQuery.sizeOf(context).width * .2).clamp(250.0, 380.0);
    final groupControls = <Widget>[
      ToolButton(icon: Icons.auto_awesome_rounded, label: 'New smart group', onTap: () => _addSmartKeyword(context)),
      for (final r in rules)
        FilterChipPill(
          label: r.label,
          selected: activeRule?.id == r.id,
          onTap: () => setState(() => _smartRuleId = _smartRuleId == r.id ? null : r.id),
        ),
      if (activeRule != null)
        TextButton(
          onPressed: () {
            LiveSmartChannels.removeRule(activeRule.id);
            setState(() => _smartRuleId = null);
          },
          child: const Text('Remove group'),
        ),
    ];
    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(inset, 0, right, 12),
        sliver: SliverToBoxAdapter(
          child: Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: androidPhone ? double.infinity : 620),
              child: VyseSearchField(key: _searchFieldKey, controller: _search, hint: 'Search channels'),
            ),
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.fromLTRB(inset, 0, right, 18),
        sliver: SliverToBoxAdapter(
          child: androidPhone
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final (index, control) in groupControls.indexed) ...[
                        if (index > 0) const SizedBox(width: 8),
                        control,
                      ],
                    ],
                  ),
                )
              : Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: groupControls,
                ),
        ),
      ),
      if (smartItems.isNotEmpty) ...[
        SliverToBoxAdapter(child: ShelfHeader(title: '${activeRule!.label} · Playlists & Favorites')),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 4, right, 18),
          sliver: SliverList.builder(
            itemCount: smartItems.length,
            itemBuilder: (context, i) => ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const MannyIcon.data(icon: Icons.live_tv_rounded, size: 20),
              title: Text(smartItems[i].title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: smartItems[i].subtitle == null ? null : Text(smartItems[i].subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () => openLivePlayer(context, smartItems, i),
            ),
          ),
        ),
      ],
      if (byCategory.isEmpty && smartItems.isEmpty)
        SliverToBoxAdapter(
          child: EmptyState(icon: Icons.search_off_rounded, title: 'No channels match "$q"', body: 'Try a shorter name, like "sky" or "espn".'),
        ),
      if (iptv.verified.isEmpty)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 0, right, 20),
          sliver: SliverToBoxAdapter(
            child: StatusLine(
              busy: false,
              text: 'Channels are found by searching your IPTV portals. Add or find portals in the Portals tab first.',
              onStop: null,
            ),
          ),
        ),
      for (final e in byCategory.entries) ...[
        SliverToBoxAdapter(child: ShelfHeader(title: e.key)),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 4, right, 26),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: tileW,
              mainAxisSpacing: 14,
              crossAxisSpacing: 10,
              childAspectRatio: 16 / 9,
            ),
            itemCount: e.value.length,
            itemBuilder: (context, i) => FadeSlideIn(
              delay: Duration(milliseconds: 25 * (i % 12)),
              offset: 8,
              child: ChannelTile(
                channel: e.value[i],
                onTap: () => Navigator.of(context).push(ShellRoute(child: LiveChannelPage(channel: e.value[i]))),
              ),
            ),
          ),
        ),
      ],
    ];
  }

  // ───────── Portals ─────────

  List<Widget> _portals(BuildContext context, double inset, double right) {
    final portals = <String, VerifiedPortal>{
      for (final p in [...iptv.verified, ...iptv.manualVerified]) p.key: p,
    }.values.toList()
      ..sort((a, b) => (iptv.isFavoritePortal(b.key) ? 1 : 0) - (iptv.isFavoritePortal(a.key) ? 1 : 0));
    final busy = iptv.isScraping || iptv.isLoading || iptv.isImporting;
    final edit = iptv.editMode;

    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(inset, 0, right, 14),
        sliver: SliverToBoxAdapter(
          child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            ToolButton(icon: Icons.add_rounded, label: 'Add portal', onTap: iptv.isAdding ? null : () => _addPortal(context)),
            _SourcePicker(),
            ToolButton(icon: Icons.travel_explore_rounded, label: 'Find portals', onTap: busy ? null : iptv.scrape),
            ToolButton(icon: Icons.verified_rounded, label: 'Re-verify', onTap: busy || portals.isEmpty ? null : iptv.runVerification),
            ToolButton(icon: Icons.file_upload_outlined, label: 'Import JSON', onTap: iptv.isImporting ? null : () => _import(context)),
            if (portals.isNotEmpty) ToolButton(icon: edit ? Icons.check_rounded : Icons.edit_rounded, label: edit ? 'Done' : 'Edit', onTap: iptv.toggleEditMode),
          ]),
        ),
      ),
      if (edit)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 0, right, 14),
          sliver: SliverToBoxAdapter(
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              ToolButton(icon: Icons.select_all_rounded, label: 'Select all', onTap: iptv.selectAllPortals),
              ToolButton(icon: Icons.deselect_rounded, label: 'Select none', onTap: iptv.deselectAllPortals),
              ToolButton(
                icon: Icons.delete_outline_rounded,
                label: 'Delete ${iptv.selected.length}',
                danger: true,
                onTap: iptv.selected.isEmpty ? null : () => iptv.deletePortalsByKeys({...iptv.selected}),
              ),
            ]),
          ),
        ),
      if (busy || iptv.statusText.isNotEmpty)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 0, right, 14),
          sliver: SliverToBoxAdapter(child: StatusLine(text: iptv.statusText.isEmpty ? 'Working…' : iptv.statusText, busy: busy)),
        ),
      if (iptv.addError != null)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 0, right, 14),
          sliver: SliverToBoxAdapter(child: StatusLine(text: iptv.addError!, busy: false)),
        ),
      if (portals.isEmpty && !busy)
        const SliverToBoxAdapter(
          child: EmptyState(
            icon: Icons.dns_outlined,
            title: 'No portals yet',
            body: 'Add one with its URL and login, import a JSON list, or let VyseTV find some.',
          ),
        )
      else
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 420,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              mainAxisExtent: 88,
            ),
            itemCount: portals.length,
            itemBuilder: (context, i) => FadeSlideIn(
              delay: Duration(milliseconds: 20 * (i % 14)),
              offset: 6,
              child: _PortalCard(portal: portals[i]),
            ),
          ),
        ),
      if (iptv.canGetMore)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 16, right, 0),
          sliver: SliverToBoxAdapter(
            child: Center(child: ToolButton(icon: Icons.expand_more_rounded, label: 'Find more', onTap: busy ? null : iptv.getMore)),
          ),
        ),
    ];
  }

  Future<void> _addPortal(BuildContext context) async {
    final v = await showFieldsDialog(
      context,
      title: 'Add a portal',
      message: 'Xtream Codes login from your provider.',
      confirm: 'Add',
      fields: [
        ('Server URL', 'http://example.com:8080', multiline: false, obscure: false),
        ('Username', 'username', multiline: false, obscure: false),
        ('Password', 'password', multiline: false, obscure: true),
      ],
    );
    if (v == null || v[0].isEmpty) return;
    final ok = await iptv.addManual(url: v[0], username: v[1], password: v[2]);
    if (context.mounted) {
      showToast(context, Text(ok ? 'Portal added' : (iptv.addError ?? "Couldn't verify that portal")),
          icon: ok ? Icons.check_circle_rounded : Icons.error_outline_rounded);
    }
  }

  Future<void> _import(BuildContext context) async {
    final v = await showFieldsDialog(
      context,
      title: 'Import portals',
      message: 'Paste a JSON export of portals.',
      confirm: 'Import',
      fields: [('JSON', '[{"url": …, "username": …, "password": …}]', multiline: true, obscure: false)],
    );
    if (v == null || v[0].isEmpty) return;
    final r = await iptv.importFromJsonString(v[0]);
    if (context.mounted) {
      showToast(
        context,
        Text(r.error ?? 'Added ${r.added}, skipped ${r.skipped}, failed ${r.failed}'),
        icon: r.error == null ? Icons.check_circle_rounded : Icons.error_outline_rounded,
      );
    }
  }

  // ───────── Playlists ─────────

  List<Widget> _playlists(BuildContext context, double inset, double right) {
    final lists = iptv.m3uPlaylists;
    return [
      SliverPadding(
        padding: EdgeInsets.fromLTRB(inset, 0, right, 10),
        sliver: SliverToBoxAdapter(child: Row(children: [
          Expanded(child: Text('${lists.length} saved playlist${lists.length == 1 ? '' : 's'}', style: TextStyle(fontSize: 12, color: VyseColors.textDim))),
          PopupMenuButton<String>(
            tooltip: 'Playlist options',
            color: VyseColors.surfaceHi,
            onSelected: (v) { if (v == 'delete') _confirmDeleteAll(context); },
            itemBuilder: (_) => [PopupMenuItem<String>(value: 'delete', enabled: lists.isNotEmpty, child: const Row(children: [MannyIcon.data(icon: Icons.delete_sweep_outlined, size: 18, color: Color(0xFFFF7A7C)), SizedBox(width: 10), Text('Delete all playlists')]))],
          ),
        ])),
      ),
      if (iptv.isM3uLoading)
        SliverPadding(padding: EdgeInsets.fromLTRB(inset, 0, right, 14), sliver: const SliverToBoxAdapter(child: StatusLine(text: 'Loading playlist…'))),
      if (lists.isEmpty && !iptv.isM3uLoading)
        const SliverToBoxAdapter(child: EmptyState(icon: Icons.playlist_add_rounded, title: 'No playlists', body: 'Add an M3U / M3U8 playlist by URL, upload a file, or paste its contents.'))
      else
        SliverPadding(
          padding: EdgeInsets.fromLTRB(inset, 0, right, 0),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 420, mainAxisSpacing: 10, crossAxisSpacing: 10, mainAxisExtent: 112),
            itemCount: lists.length,
            itemBuilder: (context, i) => _PlaylistCard(playlist: lists[i]),
          ),
        ),
    ];
  }

  Future<void> _addM3u(BuildContext context, {required bool url}) async {
    final v = await showFieldsDialog(
      context,
      title: url ? 'Add playlist' : 'Paste playlist',
      confirm: 'Add',
      fields: [
        ('Name', 'My channels', multiline: false, obscure: false),
        url
            ? ('Playlist URL', 'https://…/playlist.m3u', multiline: false, obscure: false)
            : ('M3U contents', '#EXTM3U …', multiline: true, obscure: false),
      ],
    );
    if (v == null || v[1].isEmpty) return;
    final name = v[0].isEmpty ? 'Playlist' : v[0];
    try {
      url ? await iptv.addM3uFromUrl(name, v[1]) : await iptv.addM3uFromContent(name, v[1]);
      if (context.mounted) {
        showToast(context, Text('Added "$name"', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.playlist_add_check_rounded);
      }
    } catch (e) {
      if (context.mounted) {
        showToast(context, Text("Couldn't add playlist: $e", maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      }
    }
  }

  Future<void> _uploadM3u(BuildContext context) async {
    try {
      String fileName;
      late final List<int> bytes;
      if (TvTheme.maybeOf(context) != null) {
        // Android TV uses the native ACTION_OPEN_DOCUMENT picker for DocumentsUI and USB.
        final path = await const MethodChannel('vyse/files').invokeMethod<String>('pickM3u');
        if (path == null || path.isEmpty) return;
        final picked = File(path);
        fileName = picked.uri.pathSegments.isEmpty ? 'playlist.m3u' : picked.uri.pathSegments.last;
        bytes = await picked.readAsBytes();
      } else {
        final file = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: const ['m3u', 'm3u8'],
        );
        if (file == null) return;
        fileName = file.name;
        bytes = await file.readAsBytes();
      }
      if (bytes.isEmpty) {
        throw const FormatException('The selected playlist file is empty or could not be read.');
      }
      final content = utf8.decode(bytes, allowMalformed: true);
      final dot = fileName.lastIndexOf('.');
      final name = (dot > 0 ? fileName.substring(0, dot) : fileName).trim();
      await iptv.addM3uFromContent(name.isEmpty ? 'Uploaded Playlist' : name, content);
      if (context.mounted) {
        showToast(context, Text('Imported "${fileName}"', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.playlist_add_check_rounded);
      }
    } catch (e) {
      if (context.mounted) {
        showToast(context, Text("Couldn't upload playlist: $e", maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)), icon: Icons.error_outline_rounded);
      }
    }
  }

  Future<void> _confirmDeleteAll(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: VyseColors.surfaceHi,
        title: const Text('Delete all playlists?'),
        content: const Text('This removes your added M3U playlists. MannyPlay Live TV will remain available.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete', style: TextStyle(color: Color(0xFFFF7A7C)))),
        ],
      ),
    );
    if (ok == true) await iptv.deleteAllM3uPlaylists();
  }
}

class _SourcePicker extends StatelessWidget {
  @override
  Widget build(BuildContext context) => PopupMenuButton<CatalogSource>(
        tooltip: 'Where to look for portals',
        color: VyseColors.surfaceHi,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: VyseColors.stroke)),
        onSelected: iptv.setScrapeSource,
        itemBuilder: (_) => [
          for (final s in CatalogSource.values)
            PopupMenuItem(
              value: s,
              height: 38,
              child: Text(_label(s.name), style: TextStyle(color: s == iptv.scrapeSource ? VyseColors.accent : VyseColors.text)),
            ),
        ],
        // the tool button is the menu button's face: taps and focus are the menu button's
        child: IgnorePointer(child: ExcludeFocus(child: ToolButton(icon: Icons.tune_rounded, label: 'Source: ${_label(iptv.scrapeSource.name)}', onTap: () {}))),
      );

  /// camelCase enum name → "Camel case".
  static String _label(String n) {
    final s = n.replaceAllMapped(RegExp('([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}');
    return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1).toLowerCase();
  }
}

class _PortalCard extends StatelessWidget {
  const _PortalCard({required this.portal});
  final VerifiedPortal portal;

  Future<void> _rename(BuildContext context) async {
    final v = await showFieldsDialog(
      context,
      title: 'Rename portal',
      message: 'A name of your own for this portal, on this device. Leave it empty to go back to its own.',
      confirm: 'Save',
      fields: [('Name', portalLabel(portal), multiline: false, obscure: false)],
    );
    if (v != null) PortalNames.set(portal.key, v[0]);
  }

  @override
  Widget build(BuildContext context) {
    final fav = iptv.isFavoritePortal(portal.key);
    final edit = iptv.editMode;
    final selected = iptv.selected.contains(portal.key);
    return InfoTile(
      title: portalLabel(portal),
      selected: selected,
      lines: [
        portal.portal.url,
        [
          if (portal.expiry.isNotEmpty) 'Expires ${portal.expiry}',
          if (portal.maxConnections.isNotEmpty) '${portal.activeConnections}/${portal.maxConnections} connections',
        ].join('  ·  '),
      ],
      onTap: () => edit ? iptv.toggleSelect(portal.key) : Navigator.of(context).push(ShellRoute(child: PortalBrowserPage(portal: portal))),
      trailing: edit
          ? Padding(
              padding: const EdgeInsets.all(10),
              child: MannyIcon.data(icon: selected ? Icons.check_circle_rounded : Icons.circle_outlined, size: 20, color: selected ? Colors.white : VyseColors.textFaint),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // a name of your own for it (its own is often just the account's user name)
                IconButton(
                  tooltip: 'Rename',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _rename(context),
                  icon: MannyIcon.data(icon: Icons.edit_outlined, size: 18, color: VyseColors.textFaint),
                ),
                // the login in one line, to paste into another app or send to someone
                IconButton(
                  tooltip: 'Copy login (url:username:password)',
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    final p = portal.portal;
                    final String url = p.url, username = p.username, password = p.password;
                    Clipboard.setData(ClipboardData(text: '$url:$username:$password'));
                    showToast(
                      context,
                      const Text('Portal login copied', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      icon: Icons.copy_rounded,
                    );
                  },
                  icon: MannyIcon.data(icon: Icons.copy_rounded, size: 18, color: VyseColors.textFaint),
                ),
                IconButton(
                  tooltip: fav ? 'Unfavorite' : 'Favorite',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => iptv.toggleFavoritePortal(portal.key),
                  icon: MannyIcon.data(icon: fav ? Icons.star_rounded : Icons.star_border_rounded, size: 20, color: fav ? VyseColors.star : VyseColors.textFaint),
                ),
              ],
            ),
    );
  }
}

/// One favorite channel: OK plays it, folder changes its category, star removes it.
class _FavoriteRow extends StatelessWidget {
  const _FavoriteRow({required this.channel, required this.onTap, this.onEditGroup});
  final FavoriteChannel channel;
  final VoidCallback onTap;
  final VoidCallback? onEditGroup;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Pressable(
      onTap: onTap,
      builder: (context, hovered, _) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), color: VyseColors.ink.withValues(alpha: hovered ? .06 : 0)),
        child: Row(children: [
          Container(
            width: 56,
            height: 38,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: VyseColors.surfaceHi, borderRadius: BorderRadius.circular(7)),
            child: NetImage(url: channel.logo, fit: BoxFit.contain, fallback: Icons.live_tv_rounded, decodeWidth: NetImage.decodeWidthFor(context, 48)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(channel.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
              if ((channel.from != null && channel.from!.isNotEmpty) || channel.group != 'General') ...[
                const SizedBox(height: 2),
                Text(
                  [if (channel.group != 'General') channel.group, if (channel.from != null && channel.from!.isNotEmpty) channel.from!].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: VyseColors.textDim),
                ),
              ],
            ]),
          ),
          if (onEditGroup != null)
            IconButton(
              tooltip: 'Category (${channel.group})',
              onPressed: onEditGroup,
              icon: MannyIcon.data(icon: Icons.folder_outlined, color: VyseColors.textDim, size: 20),
            ),
          IconButton(
            tooltip: 'Remove from favorites',
            onPressed: () => LiveFavorites.toggleChannel(channel),
            icon: const MannyIcon.data(icon: Icons.star_rounded, color: VyseColors.star),
          ),
          MannyIcon.data(icon: Icons.play_circle_outline_rounded, color: hovered ? VyseColors.accent : VyseColors.textFaint),
          const SizedBox(width: 8),
        ]),
      ),
    ),
  );
}

class _GroupChip extends StatelessWidget {
  const _GroupChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    builder: (context, hovered, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: selected ? VyseColors.accent : VyseColors.ink.withValues(alpha: hovered ? .12 : .06),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: selected ? Colors.black : VyseColors.text),
      ),
    ),
  );
}

class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard({required this.playlist});
  final M3uPlaylist playlist;

  Future<void> _rename(BuildContext context) async {
    final value = await showFieldsDialog(context, title: 'Rename playlist', confirm: 'Save', fields: [('Playlist name', playlist.name, multiline: false, obscure: false)]);
    if (value == null || value.first.trim().isEmpty) return;
    await iptv.renameM3uPlaylist(playlist.id, value.first);
  }

  Future<void> _refresh(BuildContext context) async {
    try {
      await iptv.refreshM3uPlaylist(playlist.id);
      if (context.mounted) showToast(context, const Text('Playlist refreshed.'), icon: Icons.check_circle_outline);
    } catch (e) {
      if (context.mounted) showToast(context, Text('Refresh failed: $e', maxLines: 2, overflow: TextOverflow.ellipsis), icon: Icons.error_outline);
    }
  }

  @override
  Widget build(BuildContext context) {
    final groups = playlist.channels.map((c) => c.group).where((g) => g.trim().isNotEmpty).toSet().length;
    final hasEpg = (playlist.epgFilePath?.isNotEmpty ?? false) || (playlist.epgUrl?.isNotEmpty ?? false);
    void openPlaylist() => Navigator.of(context).push(ShellRoute(child: M3uPlaylistPage(playlist: playlist)));
    final isBuiltIn = iptv.isBuiltInM3uPlaylist(playlist.id);
    final menu = PopupMenuButton<String>(
      tooltip: 'Playlist actions',
      color: VyseColors.surfaceHi,
      onSelected: (v) {
        if (v == 'rename') _rename(context);
        if (v == 'epg') Navigator.of(context).push(ShellRoute(child: M3uPlaylistPage(playlist: playlist, openEpgOnLoad: true)));
        if (v == 'refresh') _refresh(context);
        if (v == 'delete') iptv.deleteM3uPlaylist(playlist.id);
      },
      itemBuilder: (_) => [
        if (!isBuiltIn) const PopupMenuItem(value: 'rename', child: Row(children: [MannyIcon.data(icon: Icons.edit_outlined, size: 18), SizedBox(width: 10), Text('Rename')])),
        const PopupMenuItem(value: 'epg', child: Row(children: [MannyIcon.data(icon: Icons.tv_rounded, size: 18), SizedBox(width: 10), Text('Manage EPG')])),
        const PopupMenuItem(value: 'refresh', child: Row(children: [MannyIcon.data(icon: Icons.refresh_rounded, size: 18), SizedBox(width: 10), Text('Refresh')])),
        if (!isBuiltIn) const PopupMenuItem(value: 'delete', child: Row(children: [MannyIcon.data(icon: Icons.delete_outline_rounded, size: 18, color: Color(0xFFFF7A7C)), SizedBox(width: 10), Text('Delete')])),
      ],
    );

    // Keep the playlist opener and its overflow menu as two independent D-pad targets.
    // Previously the focus wrapper enclosed the PopupMenuButton too, so OK often activated
    // the three-dot control instead of opening the playlist.
    final main = InkWell(
      onTap: openPlaylist,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 9, 4, 9),
        child: Row(children: [
          Container(width: 40, height: 40, decoration: BoxDecoration(color: VyseColors.bg, borderRadius: BorderRadius.circular(10)), child: MannyIcon.data(icon: Icons.playlist_play_rounded, color: VyseColors.accent, size: 24)),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
            Row(children: [
              Flexible(child: Text(playlist.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800))),
              if (isBuiltIn) Padding(padding: const EdgeInsets.only(left: 6), child: Text('BUILT-IN', style: TextStyle(fontSize: 8, fontWeight: FontWeight.w900, color: VyseColors.accent))),
            ]),
            const SizedBox(height: 3),
            Text('${fmtThousands(playlist.channels.length)} channels  ·  $groups groups', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: VyseColors.textDim)),
            const SizedBox(height: 5),
            if (hasEpg) const Row(children: [MannyIcon.data(icon: Icons.circle, size: 7, color: Color(0xFF45D483)), SizedBox(width: 5), Text('EPG Active', style: TextStyle(fontSize: 10.5, color: Color(0xFF45D483), fontWeight: FontWeight.w700))])
            if (isBuiltIn && playlist.channels.isEmpty && iptv.builtInM3uError != null)
              Text(
                'Could not load channels: ${iptv.builtInM3uError}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10.5, color: Color(0xFFFF8585), fontWeight: FontWeight.w600),
              )
            else if (isBuiltIn && playlist.channels.isEmpty && iptv.isM3uLoading)
              const Text('Downloading live channels…', style: TextStyle(fontSize: 10.5, color: VyseColors.accent))
            else if (hasEpg)
              const Row(children: [MannyIcon.data(icon: Icons.circle, size: 7, color: Color(0xFF45D483)), SizedBox(width: 5), Text('EPG Active', style: TextStyle(fontSize: 10.5, color: Color(0xFF45D483), fontWeight: FontWeight.w700))])
            else
              Text('No EPG guide', style: TextStyle(fontSize: 10.5, color: VyseColors.textFaint)),
          ])),
        ]),
      ),
    );

    return Material(
      color: VyseColors.surface,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: VyseColors.stroke)),
        child: Row(children: [
          Expanded(
            child: TvTheme.maybeOf(context) != null
                ? FocusableWrapper(
                    semanticLabel: 'Open playlist ${playlist.name}',
                    onSelect: openPlaylist,
                    borderRadius: 14,
                    child: main,
                  )
                : main,
          ),
          menu,
        ]),
      ),
    );
  }
}
