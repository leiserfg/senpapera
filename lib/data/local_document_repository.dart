import '../models/local_document.dart';

abstract interface class LocalDocumentRepository {
  Future<List<LocalDocument>> listDocuments();
  Future<LocalDocumentDetail?> getDocument(String id);
  Future<void> createDocument({
    required String id,
    required String title,
    required List<String> originalPagePaths,
  });
  Future<void> updateTitle(String id, String title);
  Future<void> updatePageRotation(String pageId, int rotationDegrees);
  Future<void> reorderPages(String documentId, List<String> pageIds);
}
