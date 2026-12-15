import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../../models/iptv/iptv_models.dart';

/// Reads XMLTV (plain or gzip) and common JSON programme feeds for M3U channels.
/// Matching is deliberately by tvg-id/channel ID; names alone are not reliable enough.
class M3uEpg {
  static final Map<String, Future<List<EpgEntry>>> _cache = {};

  static void clearCacheForFile(String path) {
    _cache.removeWhere((key, _) => key.startsWith('file:$path|'));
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
      return _parseBytes(await File(path).readAsBytes(), tvgId, path: path);
    } catch (_) {
      return const [];
    }
  }

  static Future<List<EpgEntry>> _load(String url, String tvgId) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || (uri.scheme != 'http' && uri.scheme != 'https')) return const [];
    try {
      final response = await http.get(uri, headers: const {'User-Agent': 'MannyPlay/1.0'}).timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) return const [];
      return _parseBytes(response.bodyBytes, tvgId, path: uri.path);
    } catch (_) {
      return const [];
    }
  }

  static List<EpgEntry> _parseBytes(Uint8List bytes, String tvgId, {String path = ''}) {
    try {
      if (bytes.isEmpty) return const [];
      final isGzip = bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
      // Detect gzip by its magic bytes, not the filename: HTTP clients may already decompress it.
      final decoded = isGzip ? GZipDecoder().decodeBytes(bytes) : bytes;
      final content = utf8.decode(decoded, allowMalformed: true).replaceFirst('\uFEFF', '').trim();
      if (content.isEmpty) return const [];
      final entries = content.startsWith('{') || content.startsWith('[')
          ? _parseJson(content, tvgId)
          : _parseXml(content, tvgId);
      entries.sort((a, b) => a.start.compareTo(b.start));
      final now = DateTime.now();
      return entries.where((e) => e.stop.isAfter(now)).take(12).toList();
    } catch (_) {
      return const [];
    }
  }

  static List<EpgEntry> _parseXml(String xml, String tvgId) {
    try {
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
      return entries;
    } catch (_) {
      return const [];
    }
  }

  static List<EpgEntry> _parseJson(String source, String tvgId) {
    final decoded = jsonDecode(source);
    Object? raw = decoded;
    if (decoded is Map) {
      raw = decoded['programmes'] ?? decoded['programs'] ?? decoded['epg'] ?? decoded['epg_data'] ?? decoded['events'] ?? decoded['data'];
      if (raw is Map) {
        final channelData = raw[tvgId];
        raw = channelData ?? raw['programmes'] ?? raw['programs'] ?? raw['events'];
      }
      if (raw is! List && decoded['channels'] is List) {
        final channels = decoded['channels'] as List;
        for (final channel in channels) {
          if (channel is! Map) continue;
          final id = (channel['id'] ?? channel['channel'] ?? channel['tvg_id'] ?? '').toString();
          if (id != tvgId) continue;
          raw = channel['programmes'] ?? channel['programs'] ?? channel['events'] ?? channel['listings'];
          break;
        }
      }
    }
    if (raw is! List) return const [];
    final entries = <EpgEntry>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final channel = (item['channel'] ?? item['channel_id'] ?? item['channelId'] ?? item['tvg_id'] ?? item['tvgId'] ?? item['id'] ?? '').toString();
      if (channel.isNotEmpty && channel != tvgId) continue;
      final title = (item['title'] ?? item['name'] ?? item['programme'] ?? item['program'] ?? '').toString().trim();
      final start = _jsonDate(item['start'] ?? item['start_time'] ?? item['startTime'] ?? item['begin']);
      final stop = _jsonDate(item['stop'] ?? item['end'] ?? item['end_time'] ?? item['endTime'] ?? item['finish']);
      if (title.isEmpty || start == null || stop == null || !stop.isAfter(start)) continue;
      entries.add(EpgEntry(
        title: title,
        description: (item['description'] ?? item['desc'] ?? item['summary'] ?? '').toString(),
        start: start,
        stop: stop,
      ));
    }
    return entries;
  }

  static DateTime? _jsonDate(Object? value) {
    if (value == null) return null;
    if (value is num) {
      final n = value.toInt();
      return DateTime.fromMillisecondsSinceEpoch(n.abs() < 100000000000 ? n * 1000 : n).toLocal();
    }
    final raw = value.toString().trim();
    final xmltv = _xmltvDate(raw);
    if (xmltv != null) return xmltv;
    return DateTime.tryParse(raw)?.toLocal();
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
