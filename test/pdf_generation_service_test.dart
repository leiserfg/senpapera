import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:senpapera/models/local_document.dart';
import 'package:senpapera/services/pdf_generation_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('generates a PDF page from a stored image and OCR lines', () async {
    final raster = img.Image(width: 40, height: 60);
    img.fill(raster, color: img.ColorRgb8(255, 255, 255));
    final imageBytes = Uint8List.fromList(img.encodePng(raster));
    final now = DateTime.utc(2025);
    final detail = LocalDocumentDetail(
      document: LocalDocument(
        id: 'doc-1',
        title: 'Test page',
        createdAt: now,
        updatedAt: now,
        pageCount: 1,
        syncState: 'localOnly',
      ),
      pages: [
        const LocalDocumentPage(
          id: 'page-1',
          documentId: 'doc-1',
          sortOrder: 0,
          originalUri: 'content://test/page',
          rotationDegrees: 0,
          ocrLines: [
            OcrTextLine(
              text: 'Offline OCR works',
              left: 2,
              top: 4,
              right: 38,
              bottom: 12,
              confidence: 0.99,
            ),
          ],
        ),
      ],
    );

    final bytes = await PdfGenerationService().generate(
      detail,
      readImage: (_) async => imageBytes,
    );

    expect(utf8.decode(bytes.take(4).toList()), '%PDF');
    expect(bytes.length, greaterThan(500));
  });
}
