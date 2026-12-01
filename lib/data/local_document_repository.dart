import '../models/local_document.dart';

abstract interface class LocalDocumentRepository {
  Future<List<LocalDocument>> listDocuments();
  Future<LocalDocumentDetail?> getDocument(String id);
  Future<void> deleteDocument(String id);
  Future<List<LocalDocument>> listPendingSyncDocuments();
  Future<void> setRemoteTaskId(String id, String? taskId, {String? serverUrl});
  Future<void> setRemoteDocumentId(String id, int remoteId, String serverUrl);
  Future<void> markDocumentSynced(String id);
  Future<void> createDocument({
    required String id,
    required String title,
    required List<String> pageIds,
    required List<String> originalPageUris,
  });
  Future<void> updateTitle(String id, String title);
  Future<void> updateTags(String id, List<String> tags);
  Future<void> updatePageRotation(String pageId, int rotationDegrees);
  Future<void> savePageEdit(
    String pageId,
    String editedUri,
    CropBounds cropBounds,
    int rotationDegrees,
  );
  Future<void> resetPageEdit(String pageId);
  Future<void> savePageOcr(String pageId, List<OcrTextLine> lines);
  Future<void> setDocumentPdfUri(String documentId, String? pdfUri);
  Future<void> updatePageStorageUris({
    required String pageId,
    required String originalUri,
    String? editedUri,
  });
  Future<void> reorderPages(String documentId, List<String> pageIds);
}
