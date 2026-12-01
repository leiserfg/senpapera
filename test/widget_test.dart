import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:senpapera/data/local_document_repository.dart';
import 'package:senpapera/screens/home_screen.dart';
import 'package:senpapera/services/document_processing_service.dart';
import 'package:senpapera/services/external_document_store.dart';
import 'package:senpapera/services/indra_ocr_service.dart';
import 'package:senpapera/services/pdf_generation_service.dart';
import 'package:senpapera/models/local_document.dart';
import 'package:senpapera/services/scan_service.dart';
import 'package:senpapera/services/paperless/paperless_connection_storage.dart';

void main() {
  testWidgets('shows an offline local-documents screen', (tester) async {
    final repository = _MemoryDocumentRepository();
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          repository: repository,
          documentStore: ExternalDocumentStore(repository: repository),
          scanService: _NoopScanService(),
          processingService: DocumentProcessingService(
            repository: repository,
            documentStore: ExternalDocumentStore(repository: repository),
            ocrService: IndraOcrService(),
            pdfService: PdfGenerationService(),
          ),
          paperlessStorage: _MemoryPaperlessStorage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Senpapera'), findsOneWidget);
    expect(find.text('Local'), findsOneWidget);
    expect(find.text('Paperless'), findsOneWidget);
    expect(find.text('No local documents yet'), findsOneWidget);
    expect(find.text('Scan document'), findsOneWidget);
  });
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
