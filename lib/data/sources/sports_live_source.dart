import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../net.dart' show netClient;
import 'addons.dart';

/// Device-local SportsStream connection. A personalized manifest URL can contain an access
/// token, so it is never placed in AppSettings, synced backups, logs, or public source code.
class SportsLiveSource {
  SportsLiveSource._();

  static const _storage = FlutterSecureStorage();
  static const _key = 'mannyplay.sports_live.manifest_url';

  static Future<String?> manifestUrl() async {
    try {
      final value = (await _storage.read(key: _key))?.trim();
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

  static Future<void> disconnect() async {
    try {
      await _storage.delete(key: _key);
    } catch (_) {}
  }
}
