import 'package:flutter_doc_scanner/flutter_doc_scanner.dart';
import 'package:uuid/uuid.dart';

import '../data/local_document_repository.dart';
import 'external_document_store.dart';

abstract interface class ScanService {
  Future<String?> scanAndImport();
}

class FlutterDocumentScanService implements ScanService {
  FlutterDocumentScanService({
    required this.repository,
    required this.documentStore,
    FlutterDocScanner? scanner,
  }) : _scanner = scanner ?? FlutterDocScanner();

  final LocalDocumentRepository repository;
  final ExternalDocumentStore documentStore;
  final FlutterDocScanner _scanner;

  @override
  Future<String?> scanAndImport() async {
    final scan = await _scanner.getScannedDocumentAsImages(page: 50);
    if (scan == null) return null;
    if (scan.images.isEmpty) {
      throw const FormatException('The scanner returned no page images.');
    }

    final documentId = const Uuid().v4();
    final pageIds = List.generate(scan.images.length, (_) => const Uuid().v4());
    final storedUris = await documentStore.storeScannedPages(
      documentId: documentId,
      pageIds: pageIds,
      scannerUris: scan.images,
    );
    try {
      await repository.createDocument(
        id: documentId,
        title: 'Untitled document',
        pageIds: pageIds,
        originalPageUris: storedUris,
      );
      await documentStore.refreshManifest(documentId);
      return documentId;
    } catch (_) {
      await documentStore.deleteDocument(documentId);
      rethrow;
    }
  }
}
