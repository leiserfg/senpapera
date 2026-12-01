import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:senpapera/data/local_document_repository.dart';
import 'package:senpapera/models/local_document.dart';
import 'package:senpapera/screens/home_screen.dart';
import 'package:senpapera/services/document_processing_service.dart';
import 'package:senpapera/services/external_document_store.dart';
import 'package:senpapera/services/indra_ocr_service.dart';
import 'package:senpapera/services/pdf_generation_service.dart';
import 'package:senpapera/services/scan_service.dart';
import 'package:senpapera/services/paperless/paperless_connection_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.leiserfg.senpapera/document_store');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets(
    'shares PDF and requires confirmation before deleting a document',
    (tester) async {
      final repository = _MemoryRepository();
      final documentStore = ExternalDocumentStore(repository: repository);
      var shares = 0;
      var storageDeletions = 0;
      final imageBytes = _testImage();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            switch (call.method) {
              case 'readStoredFile':
                return imageBytes;
              case 'sharePdf':
                shares++;
                expect(
                  (call.arguments as Map)['uri'],
                  'content://documents/doc-1/document.pdf',
                );
                return null;
              case 'deleteStoredDocument':
                storageDeletions++;
                expect((call.arguments as Map)['documentId'], 'doc-1');
                return null;
              default:
                throw MissingPluginException(
                  'Unexpected method ${call.method}',
                );
            }
          });

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(
            repository: repository,
            documentStore: documentStore,
            scanService: _NoopScanService(),
            processingService: _NoopProcessingService(
              repository: repository,
              documentStore: documentStore,
            ),
            paperlessStorage: _MemoryPaperlessStorage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Share PDF'));
      await tester.pump();
      expect(shares, 1);

      await tester.tap(find.byTooltip('Delete document'));
      await tester.pumpAndSettle();
      expect(find.text('Delete document?'), findsOneWidget);
      expect(find.textContaining('This cannot be undone.'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repository.deleted, isFalse);
      expect(storageDeletions, 0);
      expect(find.text('Annual report'), findsOneWidget);
      expect(find.textContaining('Report body text appears'), findsNothing);

      await tester.tap(find.byTooltip('Delete document'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(storageDeletions, 1);
      expect(repository.deleted, isTrue);
      expect(find.text('Annual report'), findsNothing);
    },
  );
}

class _MemoryPaperlessStorage implements PaperlessConnectionStorage {
  @override
  Future<void> clear() async {}

  @override
  Future<PaperlessConnection?> read() async => null;

  @override
  Future<void> save(PaperlessConnection connection) async {}
}

class _NoopScanService implements ScanService {
  @override
  Future<String?> scanAndImport() async => null;

  @override
  Future<String?> importCapturedPages(List<Uint8List> pageImages) async => null;
}

class _NoopProcessingService extends DocumentProcessingService {
  _NoopProcessingService({
    required super.repository,
    required super.documentStore,
  }) : super(ocrService: IndraOcrService(), pdfService: PdfGenerationService());

  @override
  Future<String> runOcrAndCreatePdf(
    String documentId, {
    void Function(String message, double progress)? onProgress,
  }) async => throw StateError('Not used in this test.');
}

class _MemoryRepository implements LocalDocumentRepository {
  final DateTime _now = DateTime.utc(2025, 1, 1);
  bool deleted = false;

  LocalDocument get _document => LocalDocument(
    id: 'doc-1',
    title: 'Annual report',
    createdAt: _now,
    updatedAt: _now,
    pageCount: 1,
    previewUri: 'content://documents/doc-1/originals/page-1.jpg',
    pdfUri: 'content://documents/doc-1/document.pdf',
    tags: const ['finance'],
    ocrText: 'Report body text appears in local list.',
    syncState: 'localOnly',
  );

  @override
  Future<List<LocalDocument>> listDocuments() async =>
      deleted ? const [] : [_document];

  @override
  Future<LocalDocumentDetail?> getDocument(String id) async => deleted
      ? null
      : LocalDocumentDetail(
          document: _document,
          pages: const [
            LocalDocumentPage(
              id: 'page-1',
              documentId: 'doc-1',
              sortOrder: 0,
              originalUri: 'content://documents/doc-1/originals/page-1.jpg',
              rotationDegrees: 0,
            ),
          ],
        );

  @override
  Future<void> deleteDocument(String id) async {
    deleted = true;
  }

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

Uint8List _testImage() {
  final image = img.Image(width: 8, height: 8);
  img.fill(image, color: img.ColorRgb8(255, 255, 255));
  return Uint8List.fromList(img.encodePng(image));
}
