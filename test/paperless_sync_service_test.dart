import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:senpapera/data/local_document_repository.dart';
import 'package:senpapera/models/local_document.dart';
import 'package:senpapera/models/remote_document.dart';
import 'package:senpapera/services/external_document_store.dart';
import 'package:senpapera/services/paperless/paperless_api_client.dart';
import 'package:senpapera/services/paperless/paperless_sync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storageChannel = MethodChannel('com.leiserfg.senpapera/document_store');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(storageChannel, null);
  });

  test(
    'push uploads once and stores the returned task for pull-refresh',
    () async {
      final repository = _MemoryRepository();
      final documentStore = ExternalDocumentStore(repository: repository);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            storageChannel,
            (call) async => Uint8List.fromList([37, 80, 68, 70]),
          );
      var uploads = 0;
      final taskId = 'd48e9719-7249-4c48-b27e-391b2481e717';
      final client = PaperlessApiClient(
        serverUrl: 'https://paperless.example',
        token: 'token',
        httpClient: MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.url.path, '/api/documents/post_document/');
          expect(request.body, contains('local-1.pdf'));
          uploads++;
          return http.Response(jsonEncode(taskId), 200);
        }),
      );

      await PaperlessSyncService(
        repository: repository,
        documentStore: documentStore,
      ).pushLocalChanges(client);

      expect(uploads, 1);
      expect(repository.remoteId, isNull);
      expect(repository.remoteTaskId, taskId);
      expect(repository.remoteServerUrl, 'https://paperless.example/');
      expect(repository.syncState, 'uploading');
      client.close();
    },
  );

  test(
    'refresh reconciles a visible upload without polling or repatching',
    () async {
      final repository = _MemoryRepository()
        ..remoteTaskId = 'already-uploaded-task'
        ..remoteServerUrl = 'https://paperless.example/';
      repository.syncState = 'uploading';
      final documentStore = ExternalDocumentStore(repository: repository);
      final requests = <String>[];
      final client = PaperlessApiClient(
        serverUrl: 'https://paperless.example',
        token: 'token',
        httpClient: MockClient((request) async {
          requests.add('${request.method} ${request.url.path}');
          if (request.method == 'GET' && request.url.path.endsWith('/tags/')) {
            return http.Response(
              jsonEncode({
                'next': null,
                'results': [
                  {'id': 4, 'name': 'Finance'},
                ],
              }),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/documents/81/')) {
            return http.Response(
              jsonEncode({
                'id': 81,
                'title': 'Annual report',
                'tags': [4],
              }),
              200,
            );
          }
          return http.Response('', 404);
        }),
      );

      final changed =
          await PaperlessSyncService(
            repository: repository,
            documentStore: documentStore,
          ).reconcileUploads(client, const [
            RemoteDocument(
              id: 81,
              title: 'Annual report',
              originalFileName: 'senpapera-local-1.pdf',
            ),
          ]);

      expect(changed, isTrue);
      expect(repository.remoteId, 81);
      expect(repository.syncState, 'synced');
      expect(requests, ['GET /api/tags/', 'GET /api/documents/81/']);
      client.close();
    },
  );

  test(
    'pull checks task once and links its related document if completed',
    () async {
      final repository = _MemoryRepository()
        ..remoteTaskId = 'task-1'
        ..remoteServerUrl = 'https://paperless.example/';
      repository.syncState = 'uploading';
      final documentStore = ExternalDocumentStore(repository: repository);
      var taskLookups = 0;
      final client = PaperlessApiClient(
        serverUrl: 'https://paperless.example',
        token: 'token',
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/tasks/')) {
            taskLookups++;
            expect(request.url.queryParameters['task_id'], 'task-1');
            return http.Response(
              jsonEncode({
                'results': [
                  {
                    'task_id': 'task-1',
                    'status': 'SUCCESS',
                    'related_document': '81',
                  },
                ],
              }),
              200,
            );
          }
          if (request.method == 'GET' && request.url.path.endsWith('/tags/')) {
            return http.Response(
              jsonEncode({
                'next': null,
                'results': [
                  {'id': 4, 'name': 'Finance'},
                ],
              }),
              200,
            );
          }
          if (request.method == 'GET' &&
              request.url.path.endsWith('/documents/81/')) {
            return http.Response(
              jsonEncode({
                'id': 81,
                'title': 'Annual report',
                'tags': [4],
              }),
              200,
            );
          }
          return http.Response('', 404);
        }),
      );

      final changed = await PaperlessSyncService(
        repository: repository,
        documentStore: documentStore,
      ).reconcileUploads(client, const []);

      expect(changed, isTrue);
      expect(taskLookups, 1);
      expect(repository.remoteId, 81);
      expect(repository.syncState, 'synced');
      client.close();
    },
  );

  test(
    'does not send a linked document to a different configured server',
    () async {
      final repository = _MemoryRepository()
        ..remoteId = 81
        ..remoteServerUrl = 'https://old-server.example/';
      repository.syncState = 'pendingUpdate';
      var requests = 0;
      final client = PaperlessApiClient(
        serverUrl: 'https://new-server.example',
        token: 'token',
        httpClient: MockClient((request) async {
          requests++;
          return http.Response('', 200);
        }),
      );

      await expectLater(
        PaperlessSyncService(
          repository: repository,
          documentStore: ExternalDocumentStore(repository: repository),
        ).pushLocalChanges(client),
        throwsA(isA<StateError>()),
      );
      expect(requests, 0);
      client.close();
    },
  );
}

class _MemoryRepository implements LocalDocumentRepository {
  final DateTime _now = DateTime.utc(2025);
  int? remoteId;
  String? remoteTaskId;
  String? remoteServerUrl;
  String syncState = 'localOnly';

  LocalDocument get _document => LocalDocument(
    id: 'local-1',
    title: 'Annual report',
    createdAt: _now,
    updatedAt: _now,
    pageCount: 0,
    pdfUri: 'content://local/pdf',
    remoteId: remoteId,
    remoteTaskId: remoteTaskId,
    remoteServerUrl: remoteServerUrl,
    tags: const ['Finance'],
    syncState: syncState,
  );

  @override
  Future<List<LocalDocument>> listDocuments() async => [_document];

  @override
  Future<LocalDocumentDetail?> getDocument(String id) async => id == 'local-1'
      ? LocalDocumentDetail(document: _document, pages: const [])
      : null;

  @override
  Future<List<LocalDocument>> listPendingSyncDocuments() async =>
      syncState == 'synced' ? const [] : [_document];

  @override
  Future<void> setRemoteTaskId(
    String id,
    String? taskId, {
    String? serverUrl,
  }) async {
    remoteTaskId = taskId;
    remoteServerUrl = taskId == null ? null : serverUrl;
    syncState = taskId == null ? 'localOnly' : 'uploading';
  }

  @override
  Future<void> setRemoteDocumentId(
    String id,
    int idOnServer,
    String serverUrl,
  ) async {
    remoteId = idOnServer;
    remoteTaskId = null;
    remoteServerUrl = serverUrl;
    syncState = 'pendingUpdate';
  }

  @override
  Future<void> markDocumentSynced(String id) async {
    syncState = 'synced';
    remoteTaskId = null;
  }

  @override
  Future<void> deleteDocument(String id) async {}

  @override
  Future<void> createDocument({
    required String id,
    required String title,
    required List<String> pageIds,
    required List<String> originalPageUris,
  }) async {}

  @override
  Future<void> updateTitle(String id, String title) async {}

  @override
  Future<void> updateTags(String id, List<String> tags) async {}

  @override
  Future<void> updatePageRotation(String pageId, int rotationDegrees) async {}

  @override
  Future<void> savePageEdit(
    String pageId,
    String editedUri,
    CropBounds cropBounds,
    int rotationDegrees,
  ) async {}

  @override
  Future<void> resetPageEdit(String pageId) async {}

  @override
  Future<void> savePageOcr(String pageId, List<OcrTextLine> lines) async {}

  @override
  Future<void> setDocumentPdfUri(String documentId, String? pdfUri) async {}

  @override
  Future<void> updatePageStorageUris({
    required String pageId,
    required String originalUri,
    String? editedUri,
  }) async {}

  @override
  Future<void> reorderPages(String documentId, List<String> pageIds) async {}
}
