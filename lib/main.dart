import 'package:flutter/material.dart';

import 'data/local_document_repository.dart';
import 'data/sqflite_local_document_repository.dart';
import 'screens/first_run_storage_gate.dart';
import 'screens/home_screen.dart';
import 'services/document_processing_service.dart';
import 'services/external_document_store.dart';
import 'services/indra_ocr_service.dart';
import 'services/pdf_generation_service.dart';
import 'services/scan_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final repository = SqfliteLocalDocumentRepository();
  final documentStore = ExternalDocumentStore(repository: repository);
  final processingService = DocumentProcessingService(
    repository: repository,
    documentStore: documentStore,
    ocrService: IndraOcrService(),
    pdfService: PdfGenerationService(),
  );
  runApp(
    SenpaperaApp(
      repository: repository,
      documentStore: documentStore,
      processingService: processingService,
      scanService: FlutterDocumentScanService(
        repository: repository,
        documentStore: documentStore,
      ),
    ),
  );
}

class SenpaperaApp extends StatelessWidget {
  const SenpaperaApp({
    required this.repository,
    required this.documentStore,
    required this.scanService,
    required this.processingService,
    super.key,
  });

  final LocalDocumentRepository repository;
  final ExternalDocumentStore documentStore;
  final ScanService scanService;
  final DocumentProcessingService processingService;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Senpapera',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      home: FirstRunStorageGate(
        documentStore: documentStore,
        child: HomeScreen(
          repository: repository,
          documentStore: documentStore,
          scanService: scanService,
          processingService: processingService,
        ),
      ),
    );
  }
}
