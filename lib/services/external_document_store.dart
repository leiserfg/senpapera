import 'dart:convert';

import 'package:flutter/services.dart';

import '../data/local_document_repository.dart';
import '../models/local_document.dart';

class ExternalDocumentStore {
  ExternalDocumentStore({required this.repository});

  static const _channel = MethodChannel(
    'com.leiserfg.senpapera/document_store',
  );

  final LocalDocumentRepository repository;

  Future<bool> hasSelectedFolder() async {
    final status = await _channel.invokeMapMethod<String, Object?>(
      'getStorageStatus',
    );
    return status?['configured'] == true;
  }

  Future<String?> chooseFolder() =>
      _channel.invokeMethod<String>('chooseStorageFolder');

  Future<List<String>> storeCapturedPages({
    required String documentId,
    required List<String> pageIds,
    required List<Uint8List> pageBytes,
  }) async {
    if (pageIds.length != pageBytes.length || pageIds.isEmpty) {
      throw ArgumentError('Every captured page must have a stable page id.');
    }
    final pages = [
      for (var index = 0; index < pageIds.length; index++)
        {'pageId': pageIds[index], 'bytes': pageBytes[index]},
    ];
    final stored = await _channel.invokeListMethod<Object?>(
      'storeCapturedPages',
      {'documentId': documentId, 'pages': pages},
    );
    if (stored == null || stored.length != pageIds.length) {
      throw StateError('The captured pages were not all stored.');
    }
    return [
      for (final item in stored)
        (item as Map<Object?, Object?>)['uri']! as String,
    ];
  }

  Future<List<String>> storeScannedPages({
    required String documentId,
    required List<String> pageIds,
    required List<String> scannerUris,
  }) async {
    if (pageIds.length != scannerUris.length) {
      throw ArgumentError('Every scanned image must have a page id.');
    }
    final pages = [
      for (var index = 0; index < pageIds.length; index++)
        {'pageId': pageIds[index], 'sourceUri': scannerUris[index]},
    ];
    final stored = await _channel.invokeListMethod<Object?>(
      'storeScannedPages',
      {'documentId': documentId, 'pages': pages},
    );
    if (stored == null || stored.length != pageIds.length) {
      throw StateError('The scanned pages were not all stored.');
    }
    return [
      for (final item in stored)
        (item as Map<Object?, Object?>)['uri']! as String,
    ];
  }

  Future<Uint8List> readBytes(String uriOrPath) async {
    final bytes = await _channel.invokeMethod<Uint8List>('readStoredFile', {
      'uriOrPath': uriOrPath,
    });
    if (bytes == null) {
      throw StateError('Could not read the stored document image.');
    }
    return bytes;
  }

  Future<String> saveEditedPage({
    required String documentId,
    required String pageId,
    required Uint8List bytes,
  }) async {
    final uri = await _channel.invokeMethod<String>('storeEditedPage', {
      'documentId': documentId,
      'pageId': pageId,
      'bytes': bytes,
    });
    if (uri == null) throw StateError('Could not save edited page.');
    return uri;
  }

  Future<bool> _isInCurrentFolder(String uri) async =>
      await _channel.invokeMethod<bool>('isInCurrentFolder', {'uri': uri}) ??
      false;

  Future<String> _copyLegacyFile({
    required String documentId,
    required String pageId,
    required String sourcePath,
    required bool edited,
  }) async {
    final uri = await _channel.invokeMethod<String>('copyLegacyFile', {
      'documentId': documentId,
      'pageId': pageId,
      'sourcePath': sourcePath,
      'edited': edited,
    });
    if (uri == null) throw StateError('Could not move an existing page file.');
    return uri;
  }

  Future<void> deleteFile(String uriOrPath) =>
      _channel.invokeMethod<void>('deleteStoredFile', {'uriOrPath': uriOrPath});

  Future<String> saveRemotePdf({
    required int remoteDocumentId,
    required Uint8List bytes,
  }) async {
    final uri = await _channel.invokeMethod<String>('writeRemotePdf', {
      'remoteDocumentId': remoteDocumentId,
      'bytes': bytes,
    });
    if (uri == null) throw StateError('Could not cache the remote PDF.');
    return uri;
  }

  Future<String> saveGeneratedPdf({
    required String documentId,
    required Uint8List bytes,
  }) async {
    final uri = await _channel.invokeMethod<String>('writeGeneratedPdf', {
      'documentId': documentId,
      'bytes': bytes,
    });
    if (uri == null) throw StateError('Could not write generated PDF.');
    return uri;
  }

  Future<void> openPdf(String uri) =>
      _channel.invokeMethod<void>('openPdf', {'uri': uri});

  Future<void> sharePdf(String uri) =>
      _channel.invokeMethod<void>('sharePdf', {'uri': uri});

  Future<void> deleteDocument(String documentId) => _channel.invokeMethod<void>(
    'deleteStoredDocument',
    {'documentId': documentId},
  );

  Future<void> refreshManifest(String documentId) async {
    final detail = await repository.getDocument(documentId);
    if (detail == null) return;
    await writeManifest(detail);
  }

  Future<void> writeManifest(LocalDocumentDetail detail) async {
    final manifest = {
      'format': 'senpapera-document',
      'formatVersion': 1,
      'id': detail.document.id,
      'title': detail.document.title,
      'tags': detail.document.tags,
      'createdAt': detail.document.createdAt.toUtc().toIso8601String(),
      'updatedAt': detail.document.updatedAt.toUtc().toIso8601String(),
      if (detail.document.pdfUri != null) 'pdfFile': 'document.pdf',
      'pages': [
        for (final page in detail.pages)
          {
            'id': page.id,
            'order': page.sortOrder,
            'originalFile': 'originals/${page.id}.jpg',
            if (page.editedUri != null) 'editedFile': 'edits/${page.id}.png',
            'rotationDegrees': page.rotationDegrees,
            if (page.cropBounds != null)
              'cropBounds': page.cropBounds!.toJson(),
            'ocrText': page.ocrLines.map((line) => line.text).join('\n'),
          },
      ],
    };
    await _channel.invokeMethod<void>('writeDocumentManifest', {
      'documentId': detail.document.id,
      'manifestJson': const JsonEncoder.withIndent('  ').convert(manifest),
    });
  }

  Future<void> migrateLegacyDocuments() async {
    final documents = await repository.listDocuments();
    for (final document in documents) {
      final detail = await repository.getDocument(document.id);
      if (detail == null) continue;
      final privateFilesToDelete = <String>[];
      for (final page in detail.pages) {
        var originalUri = page.originalUri;
        var editedUri = page.editedUri;
        var changed = false;
        if (!_isContentUri(originalUri) ||
            !await _isInCurrentFolder(originalUri)) {
          originalUri = await _copyLegacyFile(
            documentId: detail.document.id,
            pageId: page.id,
            sourcePath: originalUri,
            edited: false,
          );
          if (!_isContentUri(page.originalUri)) {
            privateFilesToDelete.add(page.originalUri);
          }
          changed = true;
        }
        if (editedUri != null &&
            (!_isContentUri(editedUri) ||
                !await _isInCurrentFolder(editedUri))) {
          editedUri = await _copyLegacyFile(
            documentId: detail.document.id,
            pageId: page.id,
            sourcePath: editedUri,
            edited: true,
          );
          if (!_isContentUri(page.editedUri!)) {
            privateFilesToDelete.add(page.editedUri!);
          }
          changed = true;
        }
        if (changed) {
          await repository.updatePageStorageUris(
            pageId: page.id,
            originalUri: originalUri,
            editedUri: editedUri,
          );
        }
      }
      final migrated = await repository.getDocument(document.id);
      if (migrated == null) continue;
      await writeManifest(migrated);
      for (final path in privateFilesToDelete) {
        await deleteFile(path);
      }
    }
  }

  bool _isContentUri(String value) => value.startsWith('content://');
}
