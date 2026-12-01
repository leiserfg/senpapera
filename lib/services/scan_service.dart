import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_doc_scanner/flutter_doc_scanner.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../data/local_document_repository.dart';

abstract interface class ScanService {
  Future<String?> scanAndImport();
}

class FlutterDocumentScanService implements ScanService {
  FlutterDocumentScanService({
    required this._repository,
    FlutterDocScanner? scanner,
  }) : _scanner = scanner ?? FlutterDocScanner();

  static const _imageImportChannel = MethodChannel(
    'com.leiserfg.senpapera/scanned_images',
  );

  final LocalDocumentRepository _repository;
  final FlutterDocScanner _scanner;

  @override
  Future<String?> scanAndImport() async {
    final scan = await _scanner.getScannedDocumentAsImages(page: 50);
    if (scan == null) return null;
    if (scan.images.isEmpty) {
      throw const FormatException('The scanner returned no page images.');
    }

    final id = const Uuid().v4();
    final appDocuments = await getApplicationDocumentsDirectory();
    final originalsDirectory = Directory(
      p.join(appDocuments.path, 'documents', id, 'originals'),
    );
    await originalsDirectory.create(recursive: true);

    try {
      final copiedPaths = await _imageImportChannel.invokeListMethod<String>(
        'copyScannedImages',
        {'uris': scan.images, 'destinationDirectory': originalsDirectory.path},
      );
      if (copiedPaths == null || copiedPaths.isEmpty) {
        throw StateError(
          'The scanner images could not be copied into storage.',
        );
      }
      await _repository.createDocument(
        id: id,
        title: 'Untitled document',
        originalPagePaths: copiedPaths,
      );
      return id;
    } catch (_) {
      await originalsDirectory.parent.delete(recursive: true);
      rethrow;
    }
  }
}
