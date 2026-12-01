import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:senpapera/data/local_document_repository.dart';
import 'package:senpapera/models/local_document.dart';
import 'package:senpapera/screens/local_document_screen.dart';
import 'package:senpapera/services/document_processing_service.dart';
import 'package:senpapera/services/external_document_store.dart';
import 'package:senpapera/services/indra_ocr_service.dart';
import 'package:senpapera/services/pdf_generation_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.leiserfg.senpapera/document_store');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('automatically runs OCR and creates a PDF for a new scan', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'indra_ocr_1_2_0_license_accepted': true,
    });
    final repository = _MemoryRepository();
    final store = ExternalDocumentStore(repository: repository);
    final processing = _RecordingProcessingService(
      repository: repository,
      documentStore: store,
    );
    final imageBytes = _testImage();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'readStoredFile') return imageBytes;
          throw MissingPluginException('Unexpected method ${call.method}');
        });

    await tester.pumpWidget(
      MaterialApp(
        home: LocalDocumentScreen(
          documentId: 'doc-1',
          repository: repository,
          documentStore: store,
          processingService: processing,
        ),
      ),
    );
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (processing.ocrAndPdfCalls > 0) break;
    }

    expect(processing.ocrAndPdfCalls, 1);
    expect(processing.pdfOnlyCalls, 0);
    expect(find.text('Open PDF'), findsOneWidget);
    expect(find.text('Recognized text'), findsOneWidget);
    expect(find.textContaining('New scan text'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(1), 'invoice, tax');
    await tester.tap(find.text('Save details'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(repository.savedTags, ['invoice', 'tax']);
    expect(processing.pdfOnlyCalls, 0);
  });
}

class _RecordingProcessingService extends DocumentProcessingService {
  _RecordingProcessingService({
    required super.repository,
    required super.documentStore,
  }) : super(ocrService: IndraOcrService(), pdfService: PdfGenerationService());

  int ocrAndPdfCalls = 0;
  int pdfOnlyCalls = 0;

  @override
  Future<String> runOcrAndCreatePdf(
    String documentId, {
    void Function(String message, double progress)? onProgress,
  }) async {
    ocrAndPdfCalls++;
    await repository.savePageOcr('page-1', const [
      OcrTextLine(
        text: 'New scan text',
        left: 0,
        top: 0,
        right: 8,
        bottom: 8,
        confidence: 1,
      ),
    ]);
    await repository.setDocumentPdfUri(documentId, 'content://pdf/generated');
    onProgress?.call('PDF saved in Documents/Senpapera.', 1);
    return 'content://pdf/generated';
  }

  @override
  Future<String> createPdfFromStoredOcr(
    String documentId, {
    void Function(String message, double progress)? onProgress,
  }) async {
    pdfOnlyCalls++;
    await repository.setDocumentPdfUri(documentId, 'content://pdf/generated');
    return 'content://pdf/generated';
  }
}

class _MemoryRepository implements LocalDocumentRepository {
  final DateTime _now = DateTime.utc(2025);
  List<String> savedTags = const [];
  List<OcrTextLine> _ocrLines = const [];
  late LocalDocument _document = LocalDocument(
    id: 'doc-1',
    title: 'New scan',
    createdAt: _now,
    updatedAt: _now,
    pageCount: 1,
    previewUri: 'content://documents/page-1',
    tags: savedTags,
    syncState: 'localOnly',
  );
  final LocalDocumentPage _page = const LocalDocumentPage(
    id: 'page-1',
    documentId: 'doc-1',
    sortOrder: 0,
    originalUri: 'content://documents/page-1',
    rotationDegrees: 0,
  );

  @override
  Future<List<LocalDocument>> listDocuments() async => [_document];

  @override
  Future<LocalDocumentDetail?> getDocument(String id) async =>
      id == _document.id
      ? LocalDocumentDetail(
          document: _document,
          pages: [
            LocalDocumentPage(
              id: _page.id,
              documentId: _page.documentId,
              sortOrder: _page.sortOrder,
              originalUri: _page.originalUri,
              rotationDegrees: _page.rotationDegrees,
              ocrLines: _ocrLines,
            ),
          ],
        )
      : null;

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
  Future<void> setDocumentPdfUri(String documentId, String? pdfUri) async {
    _document = LocalDocument(
      id: _document.id,
      title: _document.title,
      createdAt: _document.createdAt,
      updatedAt: _now,
      pageCount: _document.pageCount,
      previewUri: _document.previewUri,
      pdfUri: pdfUri,
      tags: savedTags,
      syncState: _document.syncState,
    );
  }

  @override
  Future<void> createDocument({
    required String id,
    required String title,
    required List<String> pageIds,
    required List<String> originalPageUris,
  }) async {}

  @override
  Future<void> updateTitle(String id, String title) async {
    _document = LocalDocument(
      id: _document.id,
      title: title,
      createdAt: _document.createdAt,
      updatedAt: _now,
      pageCount: _document.pageCount,
      previewUri: _document.previewUri,
      pdfUri: _document.pdfUri,
      tags: savedTags,
      syncState: _document.syncState,
    );
  }

  @override
  Future<void> updateTags(String id, List<String> tags) async {
    savedTags = tags
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toList();
  }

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
  Future<void> savePageOcr(String pageId, List<OcrTextLine> lines) async {
    _ocrLines = lines;
  }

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
