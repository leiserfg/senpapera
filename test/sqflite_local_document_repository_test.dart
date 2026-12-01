import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:senpapera/data/sqflite_local_document_repository.dart';
import 'package:senpapera/models/local_document.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;

  setUpAll(() {
    sqfliteFfiInit();
  });

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('senpapera-db-test-');
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  SqfliteLocalDocumentRepository repository(String filename) =>
      SqfliteLocalDocumentRepository(
        databaseFactory: databaseFactoryFfi,
        databasePathProvider: () async => '${directory.path}/$filename',
      );

  test('persists page edits, OCR, ordering, and PDF invalidation', () async {
    final repo = repository('documents.db');
    await repo.createDocument(
      id: 'doc-1',
      title: '  Receipts  ',
      pageIds: const ['page-1', 'page-2'],
      originalPageUris: const ['content://original/1', 'content://original/2'],
    );
    await repo.updateTags('doc-1', const [' invoice ', 'tax', '', 'invoice']);
    await repo.setDocumentPdfUri('doc-1', 'content://pdf/generated');
    await repo.savePageEdit(
      'page-1',
      'content://edit/1',
      const CropBounds(left: 12.5, top: 24, width: 300, height: 420),
      90,
    );
    await repo.savePageOcr('page-1', const [
      OcrTextLine(
        text: 'Invoice 42',
        left: 1,
        top: 2,
        right: 3,
        bottom: 4,
        confidence: 0.95,
      ),
    ]);
    await repo.reorderPages('doc-1', const ['page-2', 'page-1']);

    final detail = await repo.getDocument('doc-1');
    expect(detail, isNotNull);
    expect(detail!.document.title, '  Receipts  ');
    expect(detail.document.pageCount, 2);
    expect(detail.document.previewUri, 'content://original/2');
    expect(detail.document.pdfUri, isNull);
    expect(detail.document.syncState, 'localOnly');
    expect(detail.document.tags, ['invoice', 'tax']);
    expect(detail.pages.map((page) => page.id), ['page-2', 'page-1']);
    final editedPage = detail.pages.last;
    expect(editedPage.originalUri, 'content://original/1');
    expect(editedPage.editedUri, 'content://edit/1');
    expect(editedPage.rotationDegrees, 90);
    expect(editedPage.cropBounds!.left, 12.5);
    expect(editedPage.cropBounds!.height, 420);
    expect(editedPage.ocrLines.single.text, 'Invoice 42');
    expect((await repo.listDocuments()).single.ocrText, 'Invoice 42');

    await repo.close();
    final reopened = repository('documents.db');
    final persisted = await reopened.getDocument('doc-1');
    expect(persisted!.pages.last.cropBounds!.width, 300);
    expect(persisted.pages.last.ocrLines.single.confidence, 0.95);
    expect(persisted.document.tags, ['invoice', 'tax']);
    await reopened.close();
  });

  test('unchanged title and tags do not invalidate a synced record', () async {
    final repo = repository('no-op-edits.db');
    await repo.createDocument(
      id: 'doc-1',
      title: 'Annual report',
      pageIds: const ['page-1'],
      originalPageUris: const ['content://original/1'],
    );
    await repo.updateTags('doc-1', const ['Finance']);
    await repo.setDocumentPdfUri('doc-1', 'content://pdf/generated');
    await repo.setRemoteDocumentId('doc-1', 42, 'https://paperless.example/');
    await repo.markDocumentSynced('doc-1');

    final before = (await repo.getDocument('doc-1'))!.document;
    await repo.updateTitle('doc-1', ' Annual report ');
    await repo.updateTags('doc-1', const ['Finance']);
    final after = (await repo.getDocument('doc-1'))!.document;

    expect(after.syncState, 'synced');
    expect(after.pdfUri, before.pdfUri);
    expect(after.updatedAt, before.updatedAt);
    await repo.close();
  });

  test(
    'rejects incomplete or duplicate page orders without changing order',
    () async {
      final repo = repository('orders.db');
      await repo.createDocument(
        id: 'doc-1',
        title: 'Pages',
        pageIds: const ['page-1', 'page-2'],
        originalPageUris: const ['content://one', 'content://two'],
      );

      await expectLater(
        repo.reorderPages('doc-1', const ['page-1']),
        throwsArgumentError,
      );
      await expectLater(
        repo.reorderPages('doc-1', const ['page-1', 'page-1']),
        throwsArgumentError,
      );

      final detail = await repo.getDocument('doc-1');
      expect(detail!.pages.map((page) => page.id), ['page-1', 'page-2']);
      await repo.close();
    },
  );

  test('deletes a document and cascades its page records', () async {
    final repo = repository('delete.db');
    await repo.createDocument(
      id: 'doc-1',
      title: 'Delete me',
      pageIds: const ['page-1'],
      originalPageUris: const ['content://original/1'],
    );

    await repo.deleteDocument('doc-1');

    expect(await repo.getDocument('doc-1'), isNull);
    expect(await repo.listDocuments(), isEmpty);
    await repo.close();
  });

  test(
    'persists upload task and remote association for retryable sync',
    () async {
      final repo = repository('sync.db');
      await repo.createDocument(
        id: 'local-1',
        title: 'Local scan',
        pageIds: const ['page-1'],
        originalPageUris: const ['content://original/1'],
      );
      expect((await repo.listPendingSyncDocuments()).single.id, 'local-1');

      await repo.setRemoteTaskId(
        'local-1',
        'task-uuid',
        serverUrl: 'https://paperless.example/',
      );
      var document = (await repo.getDocument('local-1'))!.document;
      expect(document.remoteTaskId, 'task-uuid');
      expect(document.syncState, 'uploading');

      await repo.setRemoteDocumentId(
        'local-1',
        42,
        'https://paperless.example/',
      );
      document = (await repo.getDocument('local-1'))!.document;
      expect(document.remoteId, 42);
      expect(document.remoteTaskId, isNull);
      expect(document.remoteServerUrl, 'https://paperless.example/');
      expect(document.syncState, 'pendingUpdate');

      await repo.markDocumentSynced('local-1');
      expect((await repo.listPendingSyncDocuments()), isEmpty);
      expect((await repo.getDocument('local-1'))!.document.syncState, 'synced');
      await repo.close();
    },
  );

  test(
    'upgrades a version-one schema through crop, PDF, and OCR migrations',
    () async {
      final path = '${directory.path}/legacy.db';
      final legacy = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, version) async {
            await db.execute('''
            CREATE TABLE documents (
              id TEXT PRIMARY KEY,
              title TEXT NOT NULL,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL,
              remote_id INTEGER,
              sync_state TEXT NOT NULL DEFAULT 'localOnly'
            )
          ''');
            await db.execute('''
            CREATE TABLE document_pages (
              id TEXT PRIMARY KEY,
              document_id TEXT NOT NULL REFERENCES documents(id),
              sort_order INTEGER NOT NULL,
              original_path TEXT NOT NULL,
              rotation_degrees INTEGER NOT NULL DEFAULT 0
            )
          ''');
            await db.insert('documents', {
              'id': 'legacy-doc',
              'title': 'Legacy',
              'created_at': '2025-01-01T00:00:00.000Z',
              'updated_at': '2025-01-01T00:00:00.000Z',
              'sync_state': 'localOnly',
            });
            await db.insert('document_pages', {
              'id': 'legacy-page',
              'document_id': 'legacy-doc',
              'sort_order': 0,
              'original_path': 'content://legacy/original',
              'rotation_degrees': 0,
            });
          },
        ),
      );
      await legacy.close();

      final repo = repository('legacy.db');
      final beforeEdit = await repo.getDocument('legacy-doc');
      expect(beforeEdit!.pages.single.originalUri, 'content://legacy/original');
      expect(beforeEdit.pages.single.cropBounds, isNull);
      expect(beforeEdit.pages.single.ocrLines, isEmpty);
      expect(beforeEdit.document.pdfUri, isNull);
      expect(beforeEdit.document.tags, isEmpty);
      expect((await repo.listDocuments()).single.ocrText, isEmpty);

      await repo.savePageEdit(
        'legacy-page',
        'content://legacy/edited',
        const CropBounds(left: 2, top: 3, width: 40, height: 50),
        180,
      );
      final upgraded = await repo.getDocument('legacy-doc');
      expect(upgraded!.pages.single.cropBounds!.top, 3);
      expect(upgraded.pages.single.rotationDegrees, 180);
      await repo.close();
    },
  );
}
