import '../data/local_document_repository.dart';
import '../services/external_document_store.dart';
import '../services/indra_ocr_service.dart';
import '../services/pdf_generation_service.dart';

class DocumentProcessingService {
  DocumentProcessingService({
    required this.repository,
    required this.documentStore,
    required this.ocrService,
    required this.pdfService,
  });

  final LocalDocumentRepository repository;
  final ExternalDocumentStore documentStore;
  final IndraOcrService ocrService;
  final PdfGenerationService pdfService;

  Future<String> runOcrAndCreatePdf(
    String documentId, {
    void Function(String message, double progress)? onProgress,
  }) async {
    var detail = await repository.getDocument(documentId);
    if (detail == null) {
      throw StateError('The local document no longer exists.');
    }
    if (detail.pages.isEmpty) {
      throw StateError('This document has no pages.');
    }

    for (var index = 0; index < detail.pages.length; index++) {
      final page = detail.pages[index];
      onProgress?.call(
        'Reading page ${index + 1} of ${detail.pages.length}…',
        index / (detail.pages.length + 1),
      );
      final bytes = await documentStore.readBytes(page.displayUri);
      final lines = await ocrService.recognizePage(
        bytes,
        rotationDegrees: page.rotationDegrees,
      );
      await repository.savePageOcr(page.id, lines);
      await documentStore.refreshManifest(documentId);
      onProgress?.call(
        'Read page ${index + 1} of ${detail.pages.length}',
        (index + 1) / (detail.pages.length + 1),
      );
    }

    return createPdfFromStoredOcr(documentId, onProgress: onProgress);
  }

  Future<String> createPdfFromStoredOcr(
    String documentId, {
    void Function(String message, double progress)? onProgress,
  }) async {
    final detail = await repository.getDocument(documentId);
    if (detail == null) {
      throw StateError('The local document no longer exists.');
    }
    if (detail.pages.isEmpty) {
      throw StateError('This document has no pages.');
    }
    onProgress?.call('Creating PDF…', 0.9);
    final pdfBytes = await pdfService.generate(
      detail,
      readImage: documentStore.readBytes,
    );
    final pdfUri = await documentStore.saveGeneratedPdf(
      documentId: documentId,
      bytes: pdfBytes,
    );
    await repository.setDocumentPdfUri(documentId, pdfUri);
    await documentStore.refreshManifest(documentId);
    onProgress?.call('PDF saved in Documents/Senpapera.', 1);
    return pdfUri;
  }
}
