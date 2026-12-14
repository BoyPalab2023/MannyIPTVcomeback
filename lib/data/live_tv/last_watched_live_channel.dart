import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'live_tv.dart';

/// Remembers only the most recently tuned live channel. The stream URL can contain
/// provider credentials, so keep this small record in secure storage rather than preferences.
abstract final class LastWatchedLiveChannel {
  static const _storage = FlutterSecureStorage();
  static const _key = 'mannyplay.last_watched_live_channel';

  static Future<void> save(LiveItem item) async {
    if (!item.live || item.url.trim().isEmpty) return;
    try {
      await _storage.write(
        key: _key,
        value: jsonEncode({
          'title': item.title,
          'url': item.url,
          if (item.logo != null && item.logo!.isNotEmpty) 'logo': item.logo,
        }),
      );
    } catch (_) {
      // Playback must never wait for, or fail because of, a local history write.
    }
  }

  static Future<LiveItem?> restore() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final title = decoded['title'];
      final url = decoded['url'];
      if (title is! String || title.trim().isEmpty ||
          url is! String || url.trim().isEmpty) {
        return null;
      }
      final logo = decoded['logo'];
      return LiveItem(
        title: title,
        url: url,
        logo: logo is String && logo.isNotEmpty ? logo : null,
        live: true,
      );
    } catch (_) {
      return null;
    }
  }
}
