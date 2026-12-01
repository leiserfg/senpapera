class LocalDocument {
  const LocalDocument({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.pageCount,
    this.previewPath,
    this.remoteId,
    required this.syncState,
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int pageCount;
  final String? previewPath;
  final int? remoteId;
  final String syncState;
}

class LocalDocumentPage {
  const LocalDocumentPage({
    required this.id,
    required this.documentId,
    required this.sortOrder,
    required this.originalPath,
    required this.rotationDegrees,
  });

  final String id;
  final String documentId;
  final int sortOrder;
  final String originalPath;
  final int rotationDegrees;
}

class LocalDocumentDetail {
  const LocalDocumentDetail({required this.document, required this.pages});

  final LocalDocument document;
  final List<LocalDocumentPage> pages;
}
