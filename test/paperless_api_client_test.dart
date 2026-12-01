import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:senpapera/models/remote_document.dart';
import 'package:senpapera/services/paperless/paperless_api_client.dart';

void main() {
  test('authenticates with the documented HTTPS token endpoint', () async {
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.toString(), 'https://paperless.example/api/token/');
      expect(request.headers['content-type'], contains('application/json'));
      expect(jsonDecode(request.body), {
        'username': 'alice',
        'password': 'secret',
      });
      return http.Response(jsonEncode({'token': 'api-token'}), 200);
    });

    final token = await PaperlessApiClient.authenticate(
      serverUrl: 'https://paperless.example',
      username: 'alice',
      password: 'secret',
      httpClient: client,
    );

    expect(token, 'api-token');
  });

  test('refuses cleartext HTTP and credentials embedded in server URLs', () {
    expect(
      () => PaperlessApiClient(
        serverUrl: 'http://paperless.example',
        token: 'token',
      ),
      throwsA(isA<PaperlessApiException>()),
    );
    expect(
      () => PaperlessApiClient(
        serverUrl: 'https://alice:secret@paperless.example',
        token: 'token',
      ),
      throwsA(isA<PaperlessApiException>()),
    );
  });

  test(
    'fetches paginated metadata and never requests PDFs during listing',
    () async {
      final requested = <Uri>[];
      final client = MockClient((request) async {
        requested.add(request.url);
        expect(request.headers['authorization'], 'Token api-token');
        if (request.url.queryParameters['page'] == '2') {
          return http.Response(
            jsonEncode({
              'next': null,
              'results': [
                {
                  'id': 2,
                  'title': 'Second page',
                  'created_date': '2025-02-03',
                  'tags': [7],
                  'correspondent': 4,
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'next': 'https://paperless.example/api/documents/?page=2',
            'results': [
              {
                'id': 1,
                'title': 'First page',
                'created': '2025-01-02T03:04:05Z',
                'tags': [3, 5],
              },
            ],
          }),
          200,
        );
      });
      final api = PaperlessApiClient(
        serverUrl: 'https://paperless.example',
        token: 'api-token',
        httpClient: client,
      );

      final documents = await api.fetchAllDocuments();

      expect(documents.map((document) => document.id), [1, 2]);
      expect(documents.first.tags, [3, 5]);
      expect(documents.first.created, DateTime.utc(2025, 1, 2, 3, 4, 5));
      expect(documents.last.correspondent, 4);
      expect(requested, hasLength(2));
      expect(
        requested.every((uri) => uri.path.endsWith('/documents/')),
        isTrue,
      );
      expect(requested.any((uri) => uri.path.endsWith('/download/')), isFalse);
      api.close();
    },
  );

  test('fetches one searchable document page for lazy list loading', () async {
    final requested = <Uri>[];
    final api = PaperlessApiClient(
      serverUrl: 'https://paperless.example',
      token: 'api-token',
      httpClient: MockClient((request) async {
        requested.add(request.url);
        return http.Response(
          jsonEncode({
            'next': request.url.queryParameters['page'] != '2'
                ? 'https://paperless.example/api/documents/?page=2&text=invoice'
                : null,
            'results': [
              {
                'id': requested.length,
                'title': 'Invoice ${requested.length}',
                'tags': [],
              },
            ],
          }),
          200,
        );
      }),
    );

    final first = await api.fetchDocumentsPage(
      searchTerm: 'invoice',
      pageSize: 20,
    );
    expect(first.documents.single.title, 'Invoice 1');
    expect(first.nextPage, isNotNull);
    expect(requested.single.queryParameters['text'], 'invoice');
    expect(requested.single.queryParameters['page_size'], '20');

    final second = await api.fetchDocumentsPage(nextPage: first.nextPage);
    expect(second.documents.single.title, 'Invoice 2');
    expect(second.nextPage, isNull);
    expect(requested, hasLength(2));
    api.close();
  });

  test(
    'rebases proxy-generated pagination hosts to the configured HTTPS server',
    () async {
      final requested = <Uri>[];
      final api = PaperlessApiClient(
        serverUrl: 'https://paperless.example',
        token: 'api-token',
        httpClient: MockClient((request) async {
          requested.add(request.url);
          expect(request.headers['authorization'], 'Token api-token');
          if (request.url.queryParameters['page'] == '2') {
            return http.Response(
              jsonEncode({'next': null, 'results': const []}),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'next': 'http://internal-host/api/documents/?page=2',
              'results': const [],
            }),
            200,
          );
        }),
      );

      await api.fetchAllDocuments();

      expect(requested, hasLength(2));
      expect(requested.last.host, 'paperless.example');
      expect(requested.last.scheme, 'https');
      expect(requested.last.queryParameters['page'], '2');
      api.close();
    },
  );

  test(
    'fetches thumbnails separately and only downloads PDF on explicit call',
    () async {
      final requests = <Uri>[];
      final api = PaperlessApiClient(
        serverUrl: 'https://paperless.example/base/',
        token: 'api-token',
        httpClient: MockClient((request) async {
          requests.add(request.url);
          if (request.url.path.endsWith('/thumb/')) {
            return http.Response.bytes([137, 80, 78, 71], 200);
          }
          if (request.url.path.endsWith('/download/')) {
            return http.Response.bytes([37, 80, 68, 70], 200);
          }
          return http.Response('', 404);
        }),
      );

      final thumbnail = await api.fetchThumbnail(42);
      expect(thumbnail, [137, 80, 78, 71]);
      expect(requests.single.path, '/base/api/documents/42/thumb/');
      expect(requests.any((uri) => uri.path.endsWith('/download/')), isFalse);

      final pdf = await api.fetchDocumentPdf(42);
      expect(pdf, [37, 80, 68, 70]);
      expect(requests.last.path, '/base/api/documents/42/download/');
      api.close();
    },
  );

  test('uploads generated PDF through multipart consume endpoint', () async {
    final client = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/documents/post_document/');
      expect(request.headers['authorization'], 'Token api-token');
      expect(
        request.headers['content-type'],
        startsWith('multipart/form-data;'),
      );
      expect(request.body, contains('name="document"'));
      expect(request.body, contains('scan.pdf'));
      expect(request.body, contains('name="title"'));
      expect(request.body, contains('Tax scan'));
      return http.Response(
        jsonEncode('9a88d8bf-6657-41e5-bb8b-03d7c8f76e89'),
        200,
      );
    });
    final api = PaperlessApiClient(
      serverUrl: 'https://paperless.example',
      token: 'api-token',
      httpClient: client,
    );

    final taskId = await api.uploadPdf(
      bytes: Uint8List.fromList([37, 80, 68, 70]),
      filename: 'scan.pdf',
      title: 'Tax scan',
    );

    expect(taskId, '9a88d8bf-6657-41e5-bb8b-03d7c8f76e89');
    api.close();
  });

  test('resolves Paperless tag names and patches linked metadata', () async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.method == 'GET' && request.url.path.endsWith('/tags/')) {
        return http.Response(jsonEncode({'next': null, 'results': []}), 200);
      }
      if (request.method == 'POST' && request.url.path.endsWith('/tags/')) {
        expect(jsonDecode(request.body), {'name': 'Finance'});
        return http.Response(jsonEncode({'id': 9, 'name': 'Finance'}), 201);
      }
      if (request.method == 'GET' &&
          request.url.path.endsWith('/documents/42/')) {
        return http.Response(
          jsonEncode({'id': 42, 'title': 'Old title', 'tags': []}),
          200,
        );
      }
      if (request.method == 'PATCH' &&
          request.url.path.endsWith('/documents/42/')) {
        expect(jsonDecode(request.body), {
          'title': 'Tax scan',
          'tags': [9],
        });
        return http.Response('', 200);
      }
      return http.Response('', 404);
    });
    final api = PaperlessApiClient(
      serverUrl: 'https://paperless.example',
      token: 'api-token',
      httpClient: client,
    );

    await api.updateDocumentMetadata(
      documentId: 42,
      title: 'Tax scan',
      tagNames: const ['Finance'],
    );

    expect(requests.map((request) => request.method), [
      'GET',
      'POST',
      'GET',
      'PATCH',
    ]);
    api.close();
  });

  test(
    'skips metadata PATCH when server title and tags already match',
    () async {
      var patches = 0;
      final api = PaperlessApiClient(
        serverUrl: 'https://paperless.example',
        token: 'api-token',
        httpClient: MockClient((request) async {
          if (request.method == 'GET' && request.url.path.endsWith('/tags/')) {
            return http.Response(
              jsonEncode({
                'next': null,
                'results': [
                  {'id': 9, 'name': 'Finance'},
                ],
              }),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/documents/42/')) {
            return http.Response(
              jsonEncode({
                'id': 42,
                'title': 'Tax scan',
                'tags': [9],
              }),
              200,
            );
          }
          if (request.method == 'PATCH') patches++;
          return http.Response('', 404);
        }),
      );

      await api.updateDocumentMetadata(
        documentId: 42,
        title: 'Tax scan',
        tagNames: const ['Finance'],
      );

      expect(patches, 0);
      api.close();
    },
  );

  test('fetches one task record from a paginated task response', () async {
    var requests = 0;
    final api = PaperlessApiClient(
      serverUrl: 'https://paperless.example',
      token: 'api-token',
      httpClient: MockClient((request) async {
        requests++;
        expect(request.url.path, '/api/tasks/');
        expect(request.url.queryParameters['task_id'], 'task-1');
        return http.Response(
          jsonEncode({
            'next': null,
            'results': [
              {
                'task_id': 'task-1',
                'status': 'SUCCESS',
                'related_document': '321',
              },
            ],
          }),
          200,
        );
      }),
    );

    final task = await api.fetchUploadTask('task-1');

    expect(requests, 1);
    expect(task!.status, 'SUCCESS');
    expect(task.relatedDocumentId, 321);
    api.close();
  });

  test('loads remote detail content without downloading its PDF', () async {
    var requestedDownload = false;
    final api = PaperlessApiClient(
      serverUrl: 'https://paperless.example',
      token: 'api-token',
      httpClient: MockClient((request) async {
        expect(request.url.path, '/api/documents/44/');
        if (request.url.path.endsWith('/download/')) requestedDownload = true;
        return http.Response(
          jsonEncode({
            'id': 44,
            'title': 'Remote invoice',
            'content': 'Invoice number 1234',
            'tags': [3],
            'created_date': '2025-03-04',
          }),
          200,
        );
      }),
    );

    final detail = await api.fetchDocumentDetails(44);

    expect(detail.content, 'Invoice number 1234');
    expect(detail.tags, [3]);
    expect(requestedDownload, isFalse);
    api.close();
  });

  test('parses remote document records defensively', () {
    final document = RemoteDocument.fromJson({
      'id': 42,
      'title': 'Tax record',
      'tags': [2, 'invalid', 6],
      'correspondent': null,
      'created': 'invalid-date',
      'content': 'Scanned text',
    });

    expect(document.id, 42);
    expect(document.title, 'Tax record');
    expect(document.tags, [2, 6]);
    expect(document.created, isNull);
    expect(document.content, 'Scanned text');
  });
}
