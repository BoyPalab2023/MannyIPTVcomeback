import 'dart:convert';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/net.dart' show netClient;
import '../../data/sources/addons.dart';
import '../../core/layout.dart';

/// Public Stremio add-ons: the official Stremio index and Cinemeta's live Community catalogue.
/// This is independent of MannyPlay's account server and its private scraper-repository index.
class PublicAddonsPage extends StatefulWidget {
  const PublicAddonsPage({super.key});

  @override
  State<PublicAddonsPage> createState() => _PublicAddonsPageState();
}

class _PublicAddonsPageState extends State<PublicAddonsPage> {
  static const _officialIndex =
      'https://raw.githubusercontent.com/Stremio/stremio-official-addons/master/index.json';
  static const _communityIndex =
      'https://v3-cinemeta.strem.io/addon_catalog/all/community.json';
  String _collection = 'community';
  String _filter = 'all';
  String _query = '';
  bool _loading = true;
  String? _error;
  List<Addon> _addons = const [];
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    Addons.start();
    _load();
  }

  Future<List<Addon>> _loadDescriptors(String url, {required bool community}) async {
    final response = await netClient
        .get(Uri.parse(url), headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw StateError('Catalogue returned HTTP ${response.statusCode}.');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    final entries = community
        ? (decoded is Map && decoded['addons'] is List ? decoded['addons'] as List : null)
        : (decoded is List ? decoded : null);
    if (entries == null) throw const FormatException('Invalid Stremio add-on catalogue.');
    final seen = <String>{};
    return [
      for (final item in entries)
        if (item is Map &&
            item['transportUrl'] is String &&
            item['manifest'] is Map &&
            _isSupportedManifestUrl(item['transportUrl'] as String) &&
            seen.add(Addons.normalize(item['transportUrl'] as String)))
          Addon.fromManifest(
            Addons.normalize(item['transportUrl'] as String),
            Map<String, dynamic>.from(item['manifest'] as Map),
          ),
    ];
  }

  Future<List<Addon>> _loadOfficial() => _loadDescriptors(_officialIndex, community: false);

  Future<List<Addon>> _loadCommunity() => _loadDescriptors(_communityIndex, community: true);

  static bool _isSupportedManifestUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.path.toLowerCase().endsWith('/manifest.json');
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<Addon> loaded;
      if (_collection == 'official') {
        loaded = await _loadOfficial();
      } else {
        loaded = await _loadCommunity();
      }
      final seen = <String>{};
      final compatible = [
        for (final addon in loaded)
          if (_isSupportedManifestUrl(addon.manifestUrl) &&
              !addon.isAdult &&
              (addon.streams || addon.subtitles || addon.metadata || addon.addonCatalogs.isNotEmpty) &&
              seen.add(addon.id))
            addon,
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      if (mounted) {
        setState(() {
          _addons = compatible;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  List<Addon> get _shown {
    final q = _query.trim().toLowerCase();
    return [
      for (final addon in _addons)
        if ((q.isEmpty ||
                addon.name.toLowerCase().contains(q) ||
                addon.description.toLowerCase().contains(q) ||
                addon.id.toLowerCase().contains(q)) &&
            (_filter == 'all' ||
                (_filter == 'streams' && addon.streams) ||
                (_filter == 'catalogs' && addon.metadata) ||
                (_filter == 'subtitles' && addon.subtitles)))
          addon,
    ];
  }

  Future<void> _install(Addon addon) async {
    if (_busy.contains(addon.manifestUrl)) return;
    setState(() => _busy.add(addon.manifestUrl));
    try {
      final installed = await Addons.install(addon.manifestUrl);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${installed.name} added to Your Add-ons.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(addon.manifestUrl));
    }
  }

  Future<void> _configure(Addon addon) async {
    final url = addon.configureUrl;
    if (url == null) return;
    final opened = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the add-on configuration page.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: Layout.inset(context),
        title: const Text('Public Stremio Add-ons'),
        actions: [
          IconButton(
            tooltip: 'Refresh catalogue',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Padding(
        padding: EdgeInsets.only(left: Layout.inset(context)),
        child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Browse public Stremio add-ons. MannyPlay filters out entries that do not use supported Stremio features.',
                  style: TextStyle(fontSize: 13, height: 1.4),
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'community', label: Text('Community')),
                    ButtonSegment(value: 'official', label: Text('Official')),
                  ],
                  selected: {_collection},
                  onSelectionChanged: (value) {
                    setState(() => _collection = value.first);
                    _load();
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  onChanged: (value) => setState(() => _query = value),
                  decoration: InputDecoration(
                    hintText: 'Search add-ons',
                    prefixIcon: const Icon(Icons.search_rounded),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                ),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final entry in const [
                        ('all', 'All'),
                        ('streams', 'Streams'),
                        ('catalogs', 'Catalogs'),
                        ('subtitles', 'Subtitles'),
                      ]) ...[
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(entry.$2),
                            selected: _filter == entry.$1,
                            onSelected: (_) => setState(() => _filter = entry.$1),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? _Message(
                        message: 'Could not load the ${_collection == 'official' ? 'official' : 'community'} catalogue.\n$_error',
                        action: TextButton.icon(
                          onPressed: _load,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Try again'),
                        ),
                      )
                    : shown.isEmpty
                        ? const _Message(message: 'No compatible add-ons match your search.')
                        : ValueListenableBuilder<List<Addon>>(
                            valueListenable: Addons.list,
                            builder: (context, installed, _) {
                              return ListView.separated(
                                padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                                itemCount: shown.length,
                                separatorBuilder: (_, _) => const SizedBox(height: 8),
                                itemBuilder: (context, index) {
                                  final addon = shown[index];
                                  final isInstalled = installed.any(
                                    (item) => item.manifestUrl == addon.manifestUrl || item.id == addon.id,
                                  );
                                  final busy = _busy.contains(addon.manifestUrl);
                                  return Card(
                                    clipBehavior: Clip.antiAlias,
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Row(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          _AddonLogo(addon: addon),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(addon.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                                                if (addon.description.isNotEmpty) ...[
                                                  const SizedBox(height: 4),
                                                  Text(
                                                    addon.description,
                                                    maxLines: 3,
                                                    overflow: TextOverflow.ellipsis,
                                                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12.5, height: 1.35),
                                                  ),
                                                ],
                                                const SizedBox(height: 8),
                                                Wrap(
                                                  spacing: 6,
                                                  runSpacing: 4,
                                                  children: [
                                                    if (addon.streams) const _Tag('Streams'),
                                                    if (addon.metadata) const _Tag('Catalogs'),
                                                    if (addon.subtitles) const _Tag('Subtitles'),
                                                    if (addon.configurable) const _Tag('Configurable'),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          if (isInstalled)
                                            const Padding(
                                              padding: EdgeInsets.only(top: 8),
                                              child: _Tag('Installed'),
                                            )
                                          else if (addon.needsSetup)
                                            addon.configureUrl != null
                                                ? TextButton(
                                                    onPressed: busy ? null : () => _configure(addon),
                                                    child: const Text('Configure'),
                                                  )
                                                : const Tooltip(
                                                    message: 'This add-on requires setup on its provider website.',
                                                    child: Icon(Icons.info_outline_rounded),
                                                  )
                                          else
                                            FilledButton.tonal(
                                              onPressed: busy ? null : () => _install(addon),
                                              child: busy
                                                  ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                                  : const Text('Install'),
                                            ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          ),
          ),
        ],
      ),
      ),
    );
  }
}

class _AddonLogo extends StatelessWidget {
  const _AddonLogo({required this.addon});
  final Addon addon;

  @override
  Widget build(BuildContext context) {
    final fallback = CircleAvatar(
      radius: 23,
      child: Text(addon.name.isEmpty ? '?' : addon.name.characters.first.toUpperCase()),
    );
    final url = addon.logo;
    if (url == null || !url.startsWith('https://')) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox.square(
        dimension: 46,
        child: CachedNetworkImage(
          imageUrl: url,
          fit: BoxFit.cover,
          errorWidget: (_, _, _) => fallback,
          placeholder: (_, _) => fallback,
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Text(label, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600)),
        ),
      );
}

class _Message extends StatelessWidget {
  const _Message({required this.message, this.action});
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center),
              if (action != null) ...[const SizedBox(height: 12), action!],
            ],
          ),
        ),
      );
}
