import 'dart:typed_data';

import 'package:doc_scan_flutter/doc_scan.dart';
import 'package:uuid/uuid.dart';

import '../data/local_document_repository.dart';
import 'external_document_store.dart';

abstract interface class ScanService {
  Future<String?> scanAndImport();
  Future<String?> importCapturedPages(List<Uint8List> pageImages);
}

class ExternalDocumentScanService implements ScanService {
  ExternalDocumentScanService({
    required this.repository,
    required this.documentStore,
  });

  final LocalDocumentRepository repository;
  final ExternalDocumentStore documentStore;
  Future<String?>? _scanInFlight;

  @override
  Future<String?> scanAndImport() async {
    final activeScan = _scanInFlight;
    if (activeScan != null) return activeScan;
    final operation = _scanWithDocumentScanner();
    _scanInFlight = operation;
    try {
      return await operation;
    } finally {
      if (identical(_scanInFlight, operation)) _scanInFlight = null;
    }
  }

  Future<String?> _scanWithDocumentScanner() async {
    final pageUris = await DocumentScanner.scan();
    if (pageUris == null || pageUris.isEmpty) return null;

    final documentId = const Uuid().v4();
    final pageIds = List.generate(pageUris.length, (_) => const Uuid().v4());
    final storedUris = await documentStore.storeScannedPages(
      documentId: documentId,
      pageIds: pageIds,
      scannerUris: pageUris,
    );
    return _recordDocument(documentId, pageIds, storedUris);
  }

  @override
  Future<String?> importCapturedPages(List<Uint8List> pageImages) async {
    if (pageImages.isEmpty) return null;
    final documentId = const Uuid().v4();
    final pageIds = List.generate(pageImages.length, (_) => const Uuid().v4());
    final storedUris = await documentStore.storeCapturedPages(
      documentId: documentId,
      pageIds: pageIds,
      pageBytes: pageImages,
    );
    return _recordDocument(documentId, pageIds, storedUris);
  }

  Future<String> _recordDocument(
    String documentId,
    List<String> pageIds,
    List<String> storedUris,
  ) async {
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
