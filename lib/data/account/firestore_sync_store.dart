import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

/// One cloud sync document. Its ID is deterministic from its kind and key.
class FirestoreSyncItem {
  const FirestoreSyncItem({
    required this.id,
    required this.kind,
    required this.key,
    required this.data,
    required this.updatedMs,
    required this.deleted,
  });

  final String id;
  final String kind;
  final String key;
  final Map<String, dynamic> data;
  final int updatedMs;
  final bool deleted;

  factory FirestoreSyncItem.fromDocument(Map<String, dynamic> document) {
    final fields = _decodeFields(document['fields'] as Map<String, dynamic>? ?? const {});
    final name = document['name'] as String? ?? '';
    return FirestoreSyncItem(
      id: name.split('/').last,
      kind: fields['kind'] as String? ?? '',
      key: fields['key'] as String? ?? '',
      data: Map<String, dynamic>.from(fields['data'] as Map? ?? const {}),
      updatedMs: (fields['updated_ms'] as num?)?.toInt() ?? 0,
      deleted: fields['deleted'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toDocumentFields() => {
    'kind': kind,
    'key': key,
    'data': data,
    'updated_ms': updatedMs,
    'deleted': deleted,
  };
}

/// Firestore REST adapter for MannyPlay's existing AccountSync item contract.
///
/// Uses the Firebase ID token supplied by the caller; Firestore security rules
/// enforce that the token UID owns the nested users/{uid}/items collection.
class FirestoreSyncStore {
  FirestoreSyncStore({
    http.Client? client,
    this.projectId = 'mannyplay-89c6f',
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final String projectId;

  String documentId(String kind, String key) =>
      sha256.convert(utf8.encode('$kind/$key')).toString();

  String _collectionPath(String uid) =>
      'projects/$projectId/databases/(default)/documents/users/$uid/items';

  Uri _collectionUri(String uid, {String? pageToken}) {
    final query = <String, String>{'pageSize': '100'};
    if (pageToken != null && pageToken.isNotEmpty) query['pageToken'] = pageToken;
    return Uri.https('firestore.googleapis.com', '/v1/${_collectionPath(uid)}', query);
  }

  Uri _commitUri() => Uri.https(
    'firestore.googleapis.com',
    '/v1/projects/$projectId/databases/(default)/documents:commit',
  );

  /// Reads every page. A partial first page is never treated as the full account.
  Future<List<FirestoreSyncItem>> listItems({
    required String uid,
    required String idToken,
  }) async {
    final items = <FirestoreSyncItem>[];
    String? pageToken;
    do {
      final response = await _client.get(
        _collectionUri(uid, pageToken: pageToken),
        headers: _headers(idToken),
      );
      final body = _decodeResponse(response);
      final documents = body['documents'] as List? ?? const [];
      for (final raw in documents) {
        if (raw is Map<String, dynamic>) {
          items.add(FirestoreSyncItem.fromDocument(raw));
        }
      }
      pageToken = body['nextPageToken'] as String?;
    } while (pageToken != null && pageToken.isNotEmpty);
    return items;
  }

  /// Writes full documents in chunks below Firestore's 500-write commit limit.
  Future<void> writeItems({
    required String uid,
    required String idToken,
    required List<FirestoreSyncItem> items,
  }) async {
    for (var offset = 0; offset < items.length; offset += 400) {
      final chunk = items.skip(offset).take(400);
      final writes = chunk.map((item) {
        final name = '${_collectionPath(uid)}/${item.id}';
        return {
          'update': {
            'name': name,
            'fields': _encodeFields(item.toDocumentFields()),
          },
        };
      }).toList();

      final response = await _client.post(
        _commitUri(),
        headers: _headers(idToken),
        body: jsonEncode({'writes': writes}),
      );
      _decodeResponse(response);
    }
  }

  Map<String, String> _headers(String token) => {
    'Authorization': 'Bearer $token',
    'Content-Type': 'application/json',
  };

  Map<String, dynamic> _decodeResponse(http.Response response) {
    final body = response.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final error = body['error'];
      final message = error is Map
          ? (error['message'] as String? ?? 'Firestore request failed.')
          : 'Firestore request failed (HTTP ${response.statusCode}).';
      throw FirestoreSyncException(message, response.statusCode);
    }
    return body;
  }

  @override
  void close() => _client.close();
}

/// Firestore REST typed-value encoding. Maps and lists must be represented using
/// mapValue/arrayValue rather than embedded as ordinary JSON.
Map<String, dynamic> _encodeFields(Map<String, dynamic> fields) => {
  for (final entry in fields.entries) entry.key: _encodeValue(entry.value),
};

Map<String, dynamic> _encodeValue(Object? value) {
  if (value == null) return {'nullValue': 'NULL_VALUE'};
  if (value is bool) return {'booleanValue': value};
  if (value is int) return {'integerValue': value.toString()};
  if (value is double) return {'doubleValue': value};
  if (value is num) return {'doubleValue': value.toDouble()};
  if (value is String) return {'stringValue': value};
  if (value is List) {
    return {'arrayValue': {'values': value.map(_encodeValue).toList()}};
  }
  if (value is Map) {
    return {
      'mapValue': {
        'fields': _encodeFields(Map<String, dynamic>.from(value)),
      },
    };
  }
  throw ArgumentError('Unsupported Firestore value type: ${value.runtimeType}');
}

Map<String, dynamic> _decodeFields(Map<String, dynamic> fields) => {
  for (final entry in fields.entries) entry.key: _decodeValue(entry.value as Map<String, dynamic>),
};

dynamic _decodeValue(Map<String, dynamic> value) {
  if (value.containsKey('nullValue')) return null;
  if (value.containsKey('booleanValue')) return value['booleanValue'];
  if (value.containsKey('integerValue')) return int.parse(value['integerValue'].toString());
  if (value.containsKey('doubleValue')) return (value['doubleValue'] as num).toDouble();
  if (value.containsKey('stringValue')) return value['stringValue'];
  if (value.containsKey('timestampValue')) return DateTime.parse(value['timestampValue'] as String);
  if (value.containsKey('arrayValue')) {
    final values = (value['arrayValue'] as Map)['values'] as List? ?? const [];
    return values.map((v) => _decodeValue(Map<String, dynamic>.from(v as Map))).toList();
  }
  if (value.containsKey('mapValue')) {
    final fields = (value['mapValue'] as Map)['fields'] as Map? ?? const {};
    return _decodeFields(Map<String, dynamic>.from(fields));
  }
  throw FormatException('Unknown Firestore value encoding: ${value.keys.join(', ')}');
}

class FirestoreSyncException implements Exception {
  const FirestoreSyncException(this.message, this.statusCode);
  final String message;
  final int statusCode;

  @override
  String toString() => message;
}
