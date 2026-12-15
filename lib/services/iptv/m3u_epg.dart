import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../../models/iptv/iptv_models.dart';

/// XMLTV guide reader for M3U channels. Requests are shared and cached per feed/channel.
class M3uEpg {
  static final Map<String, Future<List<EpgEntry>>> _cache = {};
  static final Map<String, Future<String>> _fileContents = {};

  static void clearCacheForFile(String path) {
    _cache.removeWhere((key, _) => key.startsWith('file:$path|'));
    _fileContents.remove(path);
  }

  static Future<List<EpgEntry>> fetch(String url, String tvgId) {
    final key = '$url|$tvgId';
    return _cache.putIfAbsent(key, () => _load(url, tvgId));
  }

  static Future<List<EpgEntry>> fetchFile(String path, String tvgId) {
    final key = 'file:$path|$tvgId';
    return _cache.putIfAbsent(key, () => _loadFile(path, tvgId));
  }

  static Future<List<EpgEntry>> _loadFile(String path, String tvgId) async {
    try {
      final xml = await _fileContents.putIfAbsent(path, () => File(path).readAsString());
      return _parse(xml, tvgId);
    } catch (_) {
      return const [];
    }
  }

  static Future<List<EpgEntry>> _load(String url, String tvgId) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || (uri.scheme != 'http' && uri.scheme != 'https')) return const [];
    try {
      final response = await http.get(uri, headers: const {'User-Agent': 'MannyPlay/1.0'}).timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) return const [];
      return _parse(response.body, tvgId);
    } catch (_) {
      return const [];
    }
  }

  static List<EpgEntry> _parse(String xml, String tvgId) {
      final document = XmlDocument.parse(xml);
      final entries = <EpgEntry>[];
      for (final node in document.findAllElements('programme')) {
        if (node.getAttribute('channel') != tvgId) continue;
        final start = _xmltvDate(node.getAttribute('start'));
        final stop = _xmltvDate(node.getAttribute('stop'));
        if (start == null || stop == null || !stop.isAfter(start)) continue;
        final title = node.getElement('title')?.innerText.trim() ?? '';
        if (title.isEmpty) continue;
        entries.add(EpgEntry(
          title: title,
          description: node.getElement('desc')?.innerText.trim() ?? '',
          start: start,
          stop: stop,
        ));
      }
      entries.sort((a, b) => a.start.compareTo(b.start));
      final now = DateTime.now();
      return entries.where((e) => e.stop.isAfter(now)).take(12).toList();
  }

  static DateTime? _xmltvDate(String? raw) {
    if (raw == null) return null;
    final match = RegExp(r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(?:\s*([+-])(\d{2})(\d{2}))?').firstMatch(raw.trim());
    if (match == null) return null;
    try {
      final utc = DateTime.utc(
        int.parse(match.group(1)!), int.parse(match.group(2)!), int.parse(match.group(3)!),
        int.parse(match.group(4)!), int.parse(match.group(5)!), int.parse(match.group(6)!),
      );
      final sign = match.group(7);
      if (sign == null) return utc.toLocal();
      final minutes = int.parse(match.group(8)!) * 60 + int.parse(match.group(9)!);
      return (sign == '+' ? utc.subtract(Duration(minutes: minutes)) : utc.add(Duration(minutes: minutes))).toLocal();
    } catch (_) {
      return null;
    }
  }
}
