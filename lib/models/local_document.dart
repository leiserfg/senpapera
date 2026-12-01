class LocalDocument {
  const LocalDocument({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.pageCount,
    this.previewUri,
    this.pdfUri,
    this.remoteId,
    this.remoteTaskId,
    this.remoteServerUrl,
    this.tags = const [],
    this.ocrText = '',
    required this.syncState,
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int pageCount;
  final String? previewUri;
  final String? pdfUri;
  final int? remoteId;
  final String? remoteTaskId;
  final String? remoteServerUrl;
  final List<String> tags;
  final String ocrText;
  final String syncState;
}

class CropBounds {
  const CropBounds({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  final double left;
  final double top;
  final double width;
  final double height;

  Map<String, double> toJson() => {
    'left': left,
    'top': top,
    'width': width,
    'height': height,
  };

  factory CropBounds.fromJson(Map<String, dynamic> json) => CropBounds(
    left: (json['left'] as num).toDouble(),
    top: (json['top'] as num).toDouble(),
    width: (json['width'] as num).toDouble(),
    height: (json['height'] as num).toDouble(),
  );
}

class OcrTextLine {
  const OcrTextLine({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.confidence,
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final double confidence;

  Map<String, Object> toJson() => {
    'text': text,
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
    'confidence': confidence,
  };

  factory OcrTextLine.fromJson(Map<String, dynamic> json) => OcrTextLine(
    text: json['text'] as String,
    left: (json['left'] as num).toDouble(),
    top: (json['top'] as num).toDouble(),
    right: (json['right'] as num).toDouble(),
    bottom: (json['bottom'] as num).toDouble(),
    confidence: (json['confidence'] as num).toDouble(),
  );
}

class LocalDocumentPage {
  const LocalDocumentPage({
    required this.id,
    required this.documentId,
    required this.sortOrder,
    required this.originalUri,
    required this.rotationDegrees,
    this.editedUri,
    this.cropBounds,
    this.ocrLines = const [],
  });

  final String id;
  final String documentId;
  final int sortOrder;
  final String originalUri;
  final int rotationDegrees;
  final String? editedUri;
  final CropBounds? cropBounds;
  final List<OcrTextLine> ocrLines;

  String get displayUri => editedUri ?? originalUri;
}

class LocalDocumentDetail {
  const LocalDocumentDetail({required this.document, required this.pages});

  final LocalDocument document;
  final List<LocalDocumentPage> pages;
}
