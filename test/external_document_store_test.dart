import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:senpapera/data/local_document_repository.dart';
import 'package:senpapera/models/local_document.dart';
import 'package:senpapera/services/external_document_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('com.leiserfg.senpapera/document_store');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'stores scanner content URIs in SAF and returns their persisted URIs',
    () async {
      final repository = _MemoryDocumentRepository();
      final store = ExternalDocumentStore(repository: repository);
      var called = false;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            called = true;
            expect(call.method, 'storeScannedPages');
            expect(call.arguments, {
              'documentId': 'doc-1',
              'pages': [
                {'pageId': 'page-1', 'sourceUri': 'content://scanner/page-1'},
                {'pageId': 'page-2', 'sourceUri': 'content://scanner/page-2'},
              ],
            });
            return [
              {'uri': 'content://documents/page-1'},
              {'uri': 'content://documents/page-2'},
            ];
          });

      final stored = await store.storeScannedPages(
        documentId: 'doc-1',
        pageIds: const ['page-1', 'page-2'],
        scannerUris: const [
          'content://scanner/page-1',
          'content://scanner/page-2',
        ],
      );

      expect(called, isTrue);
      expect(stored, const [
        'content://documents/page-1',
        'content://documents/page-2',
      ]);
    },
  );

  test('shares generated PDFs through the Android storage channel', () async {
    var sharedUri = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'sharePdf');
          sharedUri = (call.arguments as Map)['uri'] as String;
          return null;
        });
    final store = ExternalDocumentStore(
      repository: _MemoryDocumentRepository(),
    );

    await store.sharePdf('content://documents/doc-1/document.pdf');

    expect(sharedUri, 'content://documents/doc-1/document.pdf');
  });

  test(
    'rejects mismatched scan page metadata before platform storage',
    () async {
      var called = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            called = true;
            return const [];
          });
      final store = ExternalDocumentStore(
        repository: _MemoryDocumentRepository(),
      );

      await expectLater(
        store.storeScannedPages(
          documentId: 'doc-1',
          pageIds: const ['page-1'],
          scannerUris: const [],
        ),
        throwsArgumentError,
      );
      expect(called, isFalse);
    },
  );

  test(
    'writes crop bounds and stable page data into the document manifest',
    () async {
      final repository = _MemoryDocumentRepository();
      final store = ExternalDocumentStore(repository: repository);
      String? manifestJson;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'writeDocumentManifest');
            manifestJson = (call.arguments as Map)['manifestJson'] as String;
            return null;
          });
      final now = DateTime.utc(2025, 1, 2);
      final detail = LocalDocumentDetail(
        document: LocalDocument(
          id: 'doc-1',
          title: 'Receipts',
          createdAt: now,
          updatedAt: now,
          pageCount: 1,
          tags: const ['finance'],
          syncState: 'localOnly',
        ),
        pages: const [
          LocalDocumentPage(
            id: 'page-stable-id',
            documentId: 'doc-1',
            sortOrder: 0,
            originalUri: 'content://documents/original',
            editedUri: 'content://documents/edited',
            rotationDegrees: 90,
            cropBounds: CropBounds(
              left: 12.5,
              top: 24,
              width: 300,
              height: 420,
            ),
            ocrLines: [
              OcrTextLine(
                text: 'Invoice 42',
                left: 1,
                top: 2,
                right: 3,
                bottom: 4,
                confidence: 0.9,
              ),
            ],
          ),
        ],
      );

      await store.writeManifest(detail);

      final manifest = jsonDecode(manifestJson!) as Map<String, dynamic>;
      final page = (manifest['pages'] as List).single as Map<String, dynamic>;
      expect(manifest['tags'], ['finance']);
      expect(page['id'], 'page-stable-id');
      expect(page['editedFile'], 'edits/page-stable-id.png');
      expect(page['rotationDegrees'], 90);
      expect(page['cropBounds'], {
        'left': 12.5,
        'top': 24.0,
        'width': 300.0,
        'height': 420.0,
      });
      expect(page['ocrText'], 'Invoice 42');
    },
  );

  test('crop bounds survive JSON serialization without precision loss', () {
    const bounds = CropBounds(
      left: 12.25,
      top: 48.5,
      width: 320.75,
      height: 640.125,
    );

    final restored = CropBounds.fromJson(
      jsonDecode(jsonEncode(bounds.toJson())) as Map<String, dynamic>,
    );

    expect(restored.left, bounds.left);
    expect(restored.top, bounds.top);
    expect(restored.width, bounds.width);
    expect(restored.height, bounds.height);
  });
}

class _MemoryDocumentRepository implements LocalDocumentRepository {
  @override
  Future<List<LocalDocument>> listDocuments() async => const [];

  @override
  Future<LocalDocumentDetail?> getDocument(String id) async => null;

  @override
  Future<void> deleteDocument(String id) async {}

  @override
  Future<List<LocalDocument>> listPendingSyncDocuments() async => const [];

  @override
  Future<void> setRemoteTaskId(
    String id,
    String? taskId, {
    String? serverUrl,
  }) async {}

  @override
  Future<void> setRemoteDocumentId(
    String id,
    int remoteId,
    String serverUrl,
  ) async {}

  @override
  Future<void> markDocumentSynced(String id) async {}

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
