import 'package:flutter/material.dart';

import 'data/local_document_repository.dart';
import 'data/sqflite_local_document_repository.dart';
import 'screens/home_screen.dart';
import 'services/scan_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final repository = SqfliteLocalDocumentRepository();
  runApp(
    SenpaperaApp(
      repository: repository,
      scanService: FlutterDocumentScanService(repository: repository),
    ),
  );
}

class SenpaperaApp extends StatelessWidget {
  const SenpaperaApp({
    required this.repository,
    required this.scanService,
    super.key,
  });

  final LocalDocumentRepository repository;
  final ScanService scanService;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Senpapera',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      home: HomeScreen(repository: repository, scanService: scanService),
    );
  }
}
