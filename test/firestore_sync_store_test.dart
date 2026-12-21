import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:vyse_tv/data/account/firestore_sync_store.dart';

void main() {
  group('FirestoreSyncStore', () {
    test('uses a deterministic SHA-256 document ID for kind and key', () {
      final store = FirestoreSyncStore(client: MockClient((_) async => http.Response('{}', 200)));
      expect(
        store.documentId('progress', 'movie:123'),
        '355b45c9b2d4b3df8c08009869a287c0e0fbb2352f353e654df195cc0949a2a5',
      );
      store.close();
    });

    test('reads every page and decodes Firestore typed values', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        if (calls == 1) {
          expect(request.url.queryParameters['pageSize'], '100');
          return http.Response(jsonEncode({
            'documents': [
              {
                'name': 'projects/mannyplay-89c6f/databases/(default)/documents/users/user-1/items/doc-1',
                'fields': {
                  'kind': {'stringValue': 'progress'},
                  'key': {'stringValue': 'movie:123'},
                  'data': {
                    'mapValue': {
                      'fields': {
                        'position': {'integerValue': '42'},
                        'watched': {'booleanValue': true},
                        'tags': {
                          'arrayValue': {
                            'values': [
                              {'stringValue': 'film'},
                              {'nullValue': 'NULL_VALUE'},
                            ],
                          },
                        },
                      },
                    },
                  },
                  'updated_ms': {'integerValue': '1700000000000'},
                  'deleted': {'booleanValue': false},
                },
              },
            ],
            'nextPageToken': 'page-two',
          }), 200);
        }
        expect(request.url.queryParameters['pageToken'], 'page-two');
        return http.Response(jsonEncode({
          'documents': [
            {
              'name': 'projects/mannyplay-89c6f/databases/(default)/documents/users/user-1/items/doc-2',
              'fields': {
                'kind': {'stringValue': 'mylist'},
                'key': {'stringValue': 'movie:456'},
                'data': {'mapValue': {'fields': {}}},
                'updated_ms': {'integerValue': '1700000000001'},
                'deleted': {'booleanValue': true},
              },
            },
          ],
        }), 200);
      });
      final store = FirestoreSyncStore(client: client);

      final items = await store.listItems(uid: 'user-1', idToken: 'test-token');

      expect(calls, 2);
      expect(items, hasLength(2));
      expect(items.first.kind, 'progress');
      expect(items.first.data['position'], 42);
      expect(items.first.data['watched'], true);
      expect(items.first.data['tags'], ['film', null]);
      expect(items.last.deleted, true);
      store.close();
    });

    test('writes in batches of no more than 400 with typed Firestore fields', () async {
      final batchSizes = <int>[];
      final client = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final writes = body['writes'] as List;
        batchSizes.add(writes.length);
        final firstFields = (writes.first as Map)['update']['fields'] as Map;
        expect(firstFields['kind'], {'stringValue': 'progress'});
        expect(firstFields['updated_ms'], {'integerValue': '123'});
        expect(firstFields['deleted'], {'booleanValue': false});
        expect(firstFields['data']['mapValue']['fields']['position'], {'integerValue': '9'});
        return http.Response('{}', 200);
      });
      final store = FirestoreSyncStore(client: client);
      final items = List.generate(
        401,
        (index) => FirestoreSyncItem(
          id: 'item-$index',
          kind: 'progress',
          key: 'movie:$index',
          data: {'position': 9},
          updatedMs: 123,
          deleted: false,
        ),
      );

      await store.writeItems(uid: 'user-1', idToken: 'test-token', items: items);

      expect(batchSizes, [400, 1]);
      store.close();
    });

    test('surfaces Firestore permission errors', () async {
      final store = FirestoreSyncStore(
        client: MockClient((_) async => http.Response(
          jsonEncode({'error': {'message': 'Missing or insufficient permissions.'}}),
          403,
        )),
      );

      await expectLater(
        store.listItems(uid: 'someone-else', idToken: 'test-token'),
        throwsA(
          isA<FirestoreSyncException>()
              .having((error) => error.statusCode, 'statusCode', 403),
        ),
      );
      store.close();
    });
  });
}
