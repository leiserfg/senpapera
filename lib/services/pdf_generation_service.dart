import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/local_document.dart';

class PdfGenerationService {
  Future<Uint8List> generate(
    LocalDocumentDetail detail, {
    required Future<Uint8List> Function(String) readImage,
  }) async {
    final fontData = await rootBundle.load('assets/fonts/DejaVuSans.ttf');
    final font = pw.Font.ttf(fontData);
    final document = pw.Document(
      title: detail.document.title,
      author: 'Senpapera',
      creator: 'Senpapera offline OCR',
    );
    const pageFormat = PdfPageFormat.a4;
    const margin = 24.0;
    final availableWidth = pageFormat.width - margin * 2;
    final availableHeight = pageFormat.height - margin * 2;

    for (final page in detail.pages) {
      final sourceBytes = await readImage(page.displayUri);
      var raster = img.decodeImage(sourceBytes);
      if (raster == null) {
        throw FormatException('Could not decode page ${page.sortOrder + 1}.');
      }
      if (page.rotationDegrees != 0) {
        raster = img.copyRotate(raster, angle: page.rotationDegrees);
      }
      final imageBytes = Uint8List.fromList(img.encodeJpg(raster, quality: 92));
      final image = pw.MemoryImage(imageBytes);
      final scale = math.min(
        availableWidth / raster.width,
        availableHeight / raster.height,
      );
      final renderedWidth = raster.width * scale;
      final renderedHeight = raster.height * scale;
      final offsetX = (availableWidth - renderedWidth) / 2;
      final offsetY = (availableHeight - renderedHeight) / 2;
      final searchableText = page.ocrLines
          .map((line) => _pdfSafeText(line.text))
          .where((line) => line.isNotEmpty)
          .join('\n');

      document.addPage(
        pw.Page(
          pageFormat: pageFormat,
          margin: const pw.EdgeInsets.all(margin),
          build: (_) => pw.Stack(
            children: [
              pw.Positioned(
                left: offsetX,
                top: offsetY,
                child: pw.SizedBox(
                  width: renderedWidth,
                  height: renderedHeight,
                  child: pw.Image(image, fit: pw.BoxFit.fill),
                ),
              ),
              if (searchableText.isNotEmpty)
                pw.Positioned.fill(
                  child: pw.Opacity(
                    opacity: 0,
                    child: pw.Text(
                      searchableText,
                      style: pw.TextStyle(font: font, fontSize: 8),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return Uint8List.fromList(await document.save());
  }

  String _pdfSafeText(String text) =>
      String.fromCharCodes(text.runes.where(_supportsFontCodePoint));

  bool _supportsFontCodePoint(int codePoint) =>
      codePoint == 9 ||
      codePoint == 10 ||
      (codePoint >= 32 && codePoint <= 0x024f) ||
      (codePoint >= 0x0370 && codePoint <= 0x052f) ||
      (codePoint >= 0x0590 && codePoint <= 0x08ff) ||
      (codePoint >= 0x2000 && codePoint <= 0x206f) ||
      (codePoint >= 0x20a0 && codePoint <= 0x20cf);
}
