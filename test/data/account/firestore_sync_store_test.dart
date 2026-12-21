import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vyse_tv/data/account/firestore_sync_store.dart';

void main() {
  group('FirestoreSyncStore', () {
    test('document IDs are deterministic and separate kind/key pairs', () {
      final store = FirestoreSyncStore(client: MockClient((_) async => http.Response('{}', 200)));
      expect(store.documentId('progress', 'movie-1'), store.documentId('progress', 'movie-1'));
      expect(store.documentId('progress', 'movie-1'), isNot(store.documentId('mylist', 'movie-1')));
      store.close();
    });

    test('reads every page and decodes Firestore typed fields', () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        expect(request.headers['authorization'], 'Bearer test-id-token');
        if (requests == 1) {
          expect(request.url.queryParameters['pageSize'], '100');
          return http.Response(jsonEncode({
            'documents': [{
              'name': 'projects/mannyplay-89c6f/databases/(default)/documents/users/uid/items/item-a',
              'fields': {
                'kind': {'stringValue': 'progress'},
                'key': {'stringValue': 'movie-1'},
                'data': {'mapValue': {'fields': {
                  'position': {'integerValue': '120'},
                  'watched': {'booleanValue': true},
                  'tags': {'arrayValue': {'values': [{'stringValue': 'film'}]}},
                }}},
                'updated_ms': {'integerValue': '1234'},
                'deleted': {'booleanValue': false},
              },
            }],
            'nextPageToken': 'next',
          }), 200);
        }
        expect(request.url.queryParameters['pageToken'], 'next');
        return http.Response(jsonEncode({'documents': []}), 200);
      });
      final store = FirestoreSyncStore(client: client);
      final items = await store.listItems(uid: 'uid', idToken: 'test-id-token');
      expect(requests, 2);
      expect(items, hasLength(1));
      expect(items.single.kind, 'progress');
      expect(items.single.key, 'movie-1');
      expect(items.single.data['position'], 120);
      expect(items.single.data['watched'], isTrue);
      expect(items.single.data['tags'], ['film']);
      expect(items.single.updatedMs, 1234);
      store.close();
    });

    test('writes in chunks of 400 and uses Firestore typed values', () async {
      final batchSizes = <int>[];
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, contains(':commit'));
        expect(request.headers['authorization'], 'Bearer test-id-token');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final writes = body['writes'] as List;
        batchSizes.add(writes.length);
        final fields = writes.first['update']['fields'] as Map<String, dynamic>;
        expect(fields['kind']['stringValue'], 'progress');
        expect(fields['updated_ms']['integerValue'], '10');
        expect(fields['deleted']['booleanValue'], isFalse);
        expect(fields['data']['mapValue']['fields']['position']['integerValue'], '42');
        return http.Response('{}', 200);
      });
      final store = FirestoreSyncStore(client: client);
      final items = List.generate(401, (index) => FirestoreSyncItem(
        id: store.documentId('progress', 'key-$index'),
        kind: 'progress',
        key: 'key-$index',
        data: {'position': 42},
        updatedMs: 10,
        deleted: false,
      ));
      await store.writeItems(uid: 'uid', idToken: 'test-id-token', items: items);
      expect(batchSizes, [400, 1]);
      store.close();
    });
  });
}
