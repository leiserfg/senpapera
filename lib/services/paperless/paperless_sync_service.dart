import '../../data/local_document_repository.dart';
import '../../models/local_document.dart';
import '../../models/remote_document.dart';
import '../external_document_store.dart';
import 'paperless_api_client.dart';
import 'paperless_log.dart';

class PaperlessSyncService {
  const PaperlessSyncService({
    required this.repository,
    required this.documentStore,
  });

  final LocalDocumentRepository repository;
  final ExternalDocumentStore documentStore;

  /// Starts pending local uploads and applies local metadata edits. New uploads
  /// stop after Paperless returns a task ID; task status is checked only when
  /// the user refreshes the remote list.
  Future<void> pushLocalChanges(
    PaperlessApiClient api, {
    void Function(String message, double progress)? onProgress,
  }) async {
    final pending = await repository.listPendingSyncDocuments();
    final pushable = pending
        .where((document) => document.remoteTaskId == null)
        .toList(growable: false);
    PaperlessLog.info('Explicit push found ${pushable.length} local changes');

    for (var index = 0; index < pushable.length; index++) {
      var document = pushable[index];
      PaperlessLog.info(
        'Pushing local item ${index + 1}/${pushable.length} state=${document.syncState}',
      );
      onProgress?.call(
        'Pushing local item ${index + 1}/${pushable.length}…',
        index / pushable.length,
      );
      try {
        final remoteId = document.remoteId;
        if (remoteId != null) {
          _ensureSameServer(document, api);
          await _applyLocalMetadata(document, remoteId, api);
          await repository.markDocumentSynced(document.id);
          PaperlessLog.info('Pushed local metadata update');
          continue;
        }

        final detail = await repository.getDocument(document.id);
        final pdfUri = detail?.document.pdfUri;
        if (pdfUri == null) {
          throw StateError(
            'A local document has no generated PDF yet. Process it locally before pushing.',
          );
        }
        final bytes = await documentStore.readBytes(pdfUri);
        final taskId = await api.uploadPdf(
          bytes: bytes,
          filename: _uploadFilename(document),
          title: document.title,
        );
        await repository.setRemoteTaskId(
          document.id,
          taskId,
          serverUrl: api.normalizedServerUrl,
        );
        PaperlessLog.info(
          'Upload accepted; saved task reference for pull-to-refresh reconciliation',
        );
        onProgress?.call(
          'Uploaded ${index + 1}/${pushable.length}; Paperless is processing it. Pull down to check status.',
          (index + 1) / pushable.length,
        );
      } catch (error) {
        PaperlessLog.error(
          'Local push failed with ${error.runtimeType}; pending state retained',
        );
        rethrow;
      }
    }
    onProgress?.call('Local changes pushed; refresh to check processing.', 1);
  }

  /// Checks each saved consume-task once and reconciles completed uploads with
  /// the remote list. Called only from an explicit remote-list refresh/pull.
  Future<bool> reconcileUploads(
    PaperlessApiClient api,
    List<RemoteDocument> remoteDocuments, {
    void Function(String message)? onProgress,
  }) async {
    final pending = await repository.listPendingSyncDocuments();
    final waiting = pending
        .where((document) => document.remoteTaskId != null)
        .toList(growable: false);
    if (waiting.isEmpty) return false;

    var changed = false;
    for (var index = 0; index < waiting.length; index++) {
      final document = waiting[index];
      _ensureSameServer(document, api);
      onProgress?.call(
        'Checking Paperless upload ${index + 1}/${waiting.length}…',
      );

      final filename = _uploadFilename(document).toLowerCase();
      final filenameMatch = remoteDocuments.where(
        (remote) => remote.originalFileName?.toLowerCase() == filename,
      );
      var remoteId = filenameMatch.isEmpty ? null : filenameMatch.first.id;
      if (remoteId == null) {
        final task = await api.fetchUploadTask(document.remoteTaskId!);
        if (task == null ||
            task.status == 'PENDING' ||
            task.status == 'STARTED') {
          PaperlessLog.info('Saved upload is still pending on Paperless');
          onProgress?.call(
            'Paperless is still processing an upload. Pull down again later.',
          );
          continue;
        }
        if (task.status == 'FAILURE') {
          PaperlessLog.error(
            'Paperless reported a failed document-consumption task',
          );
          await repository.setRemoteTaskId(document.id, null);
          continue;
        }
        if (task.status != 'SUCCESS' || task.relatedDocumentId == null) {
          PaperlessLog.warning(
            'Paperless returned an unrecognized task result; local task reference retained',
          );
          continue;
        }
        remoteId = task.relatedDocumentId;
      }

      final resolvedRemoteId = remoteId;
      if (resolvedRemoteId == null) continue;
      await repository.setRemoteDocumentId(
        document.id,
        resolvedRemoteId,
        api.normalizedServerUrl,
      );
      final updated =
          (await repository.getDocument(document.id))?.document ?? document;
      await _applyLocalMetadata(updated, resolvedRemoteId, api);
      await repository.markDocumentSynced(document.id);
      PaperlessLog.info(
        'Reconciled completed local upload with remote document',
      );
      changed = true;
    }
    return changed;
  }

  Future<void> _applyLocalMetadata(
    LocalDocument document,
    int remoteId,
    PaperlessApiClient api,
  ) async {
    _ensureSameServer(document, api);
    await api.updateDocumentMetadata(
      documentId: remoteId,
      title: document.title,
      tagNames: document.tags,
    );
  }

  void _ensureSameServer(LocalDocument document, PaperlessApiClient api) {
    if (document.remoteServerUrl != api.normalizedServerUrl) {
      throw StateError(
        'A local document is linked to a different Paperless server; it was not changed.',
      );
    }
  }

  String _uploadFilename(LocalDocument document) =>
      'senpapera-${document.id}.pdf';
}
