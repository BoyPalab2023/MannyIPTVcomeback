import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../net.dart' show netClient;
import 'addons.dart';
import '../live_tv/sports_schedule.dart' show Match, MatchState;
import '../catalog/tmdb.dart' show Media;

/// Device-local SportsStream connection. A personalized manifest URL can contain an access
/// token, so it is never placed in AppSettings, synced backups, logs, or public source code.
class SportsLiveSource {
  SportsLiveSource._();

  static const _storage = FlutterSecureStorage();
  static const _key = 'mannyplay.sports_live.manifest_url';
  // Supplied only by a private build secret; never commit a personalized URL.
  static const _initialManifestUrl = String.fromEnvironment('SPORTS_LIVE_MANIFEST_URL');

  static Future<String?> manifestUrl() async {
    try {
      var value = (await _storage.read(key: _key))?.trim();
      if ((value == null || value.isEmpty) && _initialManifestUrl.isNotEmpty) {
        // Validate the manifest and persist it once in device secure storage.
        await connect(_initialManifestUrl);
        value = (await _storage.read(key: _key))?.trim();
      }
      return value == null || value.isEmpty ? null : value;
    } catch (_) {
      return null;
    }
  }

  static Future<Addon?> addon() async {
    final url = await manifestUrl();
    if (url == null) return null;
    final response = await netClient.get(
      Uri.parse(url),
      headers: const {'Accept': 'application/json'},
    ).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw StateError('SportsStream manifest returned HTTP ${response.statusCode}.');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) throw const FormatException('Invalid SportsStream manifest.');
    final addon = Addon.fromManifest(url, Map<String, dynamic>.from(decoded));
    if (!addon.streams || !addon.streamTypes.contains('sport')) {
      throw const FormatException('This manifest does not provide sport streams.');
    }
    if (!addon.catalogs.any((catalog) => catalog.type == 'sport' && catalog.id == 'sports_live')) {
      throw const FormatException('This manifest does not provide the Sports Live catalogue.');
    }
    return addon;
  }

  static Future<void> connect(String input) async {
    final parsed = Uri.tryParse(input.trim());
    if (parsed == null || parsed.scheme != 'https' || parsed.host.isEmpty ||
        !parsed.path.toLowerCase().endsWith('/manifest.json') ||
        parsed.userInfo.isNotEmpty) {
      throw const FormatException('Enter the complete HTTPS SportsStream manifest URL ending in /manifest.json.');
    }
    final response = await netClient.get(
      parsed,
      headers: const {'Accept': 'application/json'},
    ).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw StateError('SportsStream manifest returned HTTP ${response.statusCode}.');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) throw const FormatException('Invalid SportsStream manifest.');
    final addon = Addon.fromManifest(input.trim(), Map<String, dynamic>.from(decoded));
    if (!addon.streams || !addon.streamTypes.contains('sport')) {
      throw const FormatException('This manifest does not provide sport streams.');
    }
    if (!addon.catalogs.any((catalog) => catalog.type == 'sport' && catalog.id == 'sports_live')) {
      throw const FormatException('This manifest does not provide the Sports Live catalogue.');
    }
    await _storage.write(key: _key, value: input.trim());
  }

  /// Finds this ESPN fixture in SportsStream's live catalogue, then asks the add-on for
  /// its sport stream list. Matching requires both team names when the fixture has two teams.
  static Future<AddonPick?> findLivePick(Match match) async {
    if (match.state != MatchState.live) return null;
    final source = await addon();
    if (source == null) return null;
    final response = await netClient.get(
      Uri.parse('${source.base}/catalog/sport/sports_live.json'),
      headers: const {'Accept': 'application/json'},
    ).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw StateError('SportsStream live catalogue returned HTTP ${response.statusCode}.');
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    final metas = decoded is Map && decoded['metas'] is List ? decoded['metas'] as List : const [];
    String normal(String value) => value.toLowerCase()
        .replaceAll(RegExp(r'\b(at|vs?\.?|v)\b'), ' ')
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
    bool containsTeam(String haystack, String team) {
      final needle = normal(team);
      final words = needle.split(' ').where((word) => word.isNotEmpty).toList();
      final nickname = words.isEmpty ? '' : words.last;
      return needle.isNotEmpty && (haystack.contains(needle) || words.every(haystack.contains) || (nickname.length >= 4 && haystack.contains(nickname)));
    }
    final event = metas.whereType<Map>().where((item) {
      final title = normal('${item['name'] ?? ''}');
      if (title.isEmpty) return false;
      if (match.hasTeams) {
        return containsTeam(title, match.home!.name) && containsTeam(title, match.away!.name);
      }
      final expected = normal(match.name);
      return expected.isNotEmpty && (title.contains(expected) || expected.contains(title));
    }).firstOrNull;
    final eventId = event?['id'];
    if (eventId is! String || eventId.isEmpty) return null;

    final target = AddonTarget(type: 'sport', raw: eventId, title: match.name);
    final result = await Addons.streams(source, target);
    final streams = result?.streams.where((stream) => stream.playable).toList() ?? const <AddonStream>[];
    if (streams.isEmpty) return null;
    return AddonPick(streams.first, target, rest: streams.skip(1).toList());
  }

  static Future<void> disconnect() async {
    try {
      await _storage.delete(key: _key);
    } catch (_) {}
  }
}
