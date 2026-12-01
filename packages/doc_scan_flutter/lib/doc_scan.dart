import 'dart:async';

import 'package:flutter/services.dart';

/// Represents the format in which the document will be scanned.
enum DocScanFormat {
  /// Scans the document and saves it as a PDF file.
  pdf,

  /// Scans the document and saves it as a JPEG file.
  jpeg,
}

/// The main class for scanning documents.
class DocumentScanner {
  static const MethodChannel _channel = MethodChannel('doc_scan');

  /// Scans a document and returns the file path(s) of the scanned document(s).
  ///
  /// Throws a [DocumentScannerException] if the scan fails.
  static Future<List<String>?> scan({DocScanFormat format = .jpeg}) async {
    try {
      final result = await _channel.invokeMethod('scanDocument', {
        'format': format == .pdf ? 'pdf' : 'jpeg',
      });

      if (result == null || result is! List) {
        return null;
      }

      return result.cast<String>();
    } on PlatformException catch (e) {
      throw DocumentScannerException(
        e.message ?? 'Unknown error',
        code: e.code,
      );
    }
  }
}

/// Exception thrown when the document scanning fails.
class DocumentScannerException implements Exception {
  /// Creates a [DocumentScannerException] with the given message.
  DocumentScannerException(this.message, {this.code});

  /// The error message.
  final String message;

  /// Platform error code, when one was provided.
  final String? code;

  @override
  String toString() =>
      'DocumentScannerException${code == null ? '' : ' ($code)'}: $message';
}
