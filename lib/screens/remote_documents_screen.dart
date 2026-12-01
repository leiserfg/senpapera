import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/local_document_repository.dart';
import '../models/remote_document.dart';
import '../services/external_document_store.dart';
import '../services/paperless/paperless_api_client.dart';
import '../services/paperless/paperless_connection_storage.dart';
import '../services/paperless/paperless_log.dart';
import '../services/paperless/paperless_sync_service.dart';

class RemoteDocumentsScreen extends StatefulWidget {
  const RemoteDocumentsScreen({
    required this.connection,
    required this.documentStore,
    required this.repository,
    required this.storage,
    this.embedded = false,
    super.key,
  });

  final PaperlessConnection connection;
  final ExternalDocumentStore documentStore;
  final LocalDocumentRepository repository;
  final PaperlessConnectionStorage storage;
  final bool embedded;

  @override
  State<RemoteDocumentsScreen> createState() => _RemoteDocumentsScreenState();
}

class _RemoteDocumentsScreenState extends State<RemoteDocumentsScreen> {
  List<RemoteDocument> _documents = const [];
  final Map<int, Uint8List> _thumbnails = {};
  int _pushableCount = 0;
  int _processingCount = 0;
  bool _syncing = false;
  bool _downloadAllPreviews = false;
  String? _error;
  String? _progress;
  double? _progressValue;

  @override
  void initState() {
    super.initState();
    _refreshPendingCounts();
  }

  Future<void> _refreshPendingCounts() async {
    try {
      final pending = await widget.repository.listPendingSyncDocuments();
      if (!mounted) return;
      setState(() {
        _pushableCount = pending
            .where((item) => item.remoteTaskId == null)
            .length;
        _processingCount = pending
            .where((item) => item.remoteTaskId != null)
            .length;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not load local sync status: $error');
      }
    }
  }

  Future<void> _pushLocalChanges() async {
    if (_syncing || _pushableCount == 0) return;
    await _runWithClient((client) async {
      await PaperlessSyncService(
        repository: widget.repository,
        documentStore: widget.documentStore,
      ).pushLocalChanges(
        client,
        onProgress: (message, progress) {
          if (mounted) {
            setState(() {
              _progress = message;
              _progressValue = progress <= 0 ? null : progress;
            });
          }
        },
      );
    }, initialMessage: 'Pushing local documents…');
    await _refreshPendingCounts();
  }

  Future<void> _refreshRemoteList() async {
    if (_syncing) return;
    await _runWithClient((client) async {
      if (mounted) {
        setState(() {
          _progress = 'Fetching remote document metadata…';
          _progressValue = null;
        });
      }
      var documents = await client.fetchAllDocuments();
      if (!mounted) return;
      setState(() {
        _documents = documents;
        _progress = 'Checking upload status…';
      });

      final reconciled =
          await PaperlessSyncService(
            repository: widget.repository,
            documentStore: widget.documentStore,
          ).reconcileUploads(
            client,
            documents,
            onProgress: (message) {
              if (mounted) setState(() => _progress = message);
            },
          );
      if (reconciled) {
        if (mounted) {
          setState(() => _progress = 'Refreshing remote metadata…');
        }
        documents = await client.fetchAllDocuments();
        if (mounted) setState(() => _documents = documents);
      }

      if (mounted) {
        setState(() {
          _progress = 'Fetching previews…';
          _progressValue = documents.isEmpty ? 1 : 0;
          _thumbnails.clear();
        });
      }
      final previewCount = _downloadAllPreviews
          ? documents.length
          : (documents.length < 30 ? documents.length : 30);
      for (var index = 0; index < previewCount; index++) {
        final document = documents[index];
        try {
          final thumbnail = await client.fetchThumbnail(document.id);
          if (mounted) setState(() => _thumbnails[document.id] = thumbnail);
        } on PaperlessApiException {
          // Some file types have no thumbnail; leave the list placeholder.
        }
        if (mounted) {
          setState(() {
            _progressValue =
                (index + 1) / (previewCount == 0 ? 1 : previewCount);
            _progress = 'Fetched ${index + 1} of $previewCount previews';
          });
        }
      }
      if (mounted) setState(() => _progress = null);
    }, initialMessage: 'Refreshing remote documents…');
    await _refreshPendingCounts();
  }

  Future<void> _runWithClient(
    Future<void> Function(PaperlessApiClient client) action, {
    required String initialMessage,
  }) async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _error = null;
      _progress = initialMessage;
      _progressValue = null;
    });
    var client = PaperlessApiClient(
      serverUrl: widget.connection.serverUrl,
      token: widget.connection.token,
    );
    try {
      try {
        await action(client);
      } on PaperlessApiException catch (error) {
        final username = widget.connection.username;
        final password = widget.connection.password;
        if (error.statusCode != 401 || username == null || password == null) {
          rethrow;
        }
        if (mounted) {
          setState(() {
            _progress = 'Session expired; reconnecting securely…';
            _progressValue = null;
          });
        }
        final token = await PaperlessApiClient.authenticate(
          serverUrl: widget.connection.serverUrl,
          username: username,
          password: password,
        );
        final refreshedConnection = PaperlessConnection(
          serverUrl: widget.connection.serverUrl,
          token: token,
          username: username,
          password: password,
        );
        await widget.storage.save(refreshedConnection);
        client.close();
        client = PaperlessApiClient(
          serverUrl: refreshedConnection.serverUrl,
          token: refreshedConnection.token,
        );
        await action(client);
      }
    } catch (error) {
      PaperlessLog.error(
        'Remote screen action failed with ${error.runtimeType}',
      );
      if (mounted) setState(() => _error = '$error');
    } finally {
      client.close();
      if (mounted) {
        setState(() {
          _syncing = false;
          _progressValue = null;
        });
      }
    }
  }

  Future<void> _openRemotePdf(RemoteDocument document) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Open remote PDF?'),
        content: Text(
          'This downloads “${document.title}” from Paperless now and saves a '
          'local copy under Documents/Senpapera/remote-${document.id}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Download and open'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final client = PaperlessApiClient(
      serverUrl: widget.connection.serverUrl,
      token: widget.connection.token,
    );
    try {
      final bytes = await client.fetchDocumentPdf(document.id);
      final uri = await widget.documentStore.saveRemotePdf(
        remoteDocumentId: document.id,
        bytes: bytes,
      );
      await widget.documentStore.openPdf(uri);
    } catch (error) {
      if (mounted) _showMessage('Could not open remote PDF: $error');
    } finally {
      client.close();
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _buildBody() => Column(
    children: [
      if (_pushableCount > 0 || _processingCount > 0)
        Card(
          margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_pushableCount > 0)
                  Text(
                    '$_pushableCount local document${_pushableCount == 1 ? '' : 's'} '
                    'not yet pushed to Paperless.',
                  ),
                if (_processingCount > 0)
                  Text(
                    '$_processingCount upload${_processingCount == 1 ? '' : 's'} '
                    'being processed. Pull down to check status; they will not be uploaded again.',
                  ),
                if (_pushableCount > 0) ...[
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _syncing ? null : _pushLocalChanges,
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: Text('Push $_pushableCount local changes'),
                  ),
                ],
              ],
            ),
          ),
        ),
      CheckboxListTile(
        value: _downloadAllPreviews,
        onChanged: _syncing
            ? null
            : (value) => setState(() => _downloadAllPreviews = value ?? false),
        title: const Text('Download all previews during refresh'),
        subtitle: const Text(
          'By default, refresh fetches previews for up to 30 items.',
        ),
        controlAffinity: ListTileControlAffinity.leading,
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _syncing ? null : _refreshRemoteList,
            icon: _syncing
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            label: Text(_syncing ? 'Working…' : 'Refresh remote list'),
          ),
        ),
      ),
      if (_progress != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            children: [
              LinearProgressIndicator(value: _progressValue),
              const SizedBox(height: 4),
              Text(_progress!),
            ],
          ),
        ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
      ValueListenableBuilder<List<String>>(
        valueListenable: PaperlessLog.listenable,
        builder: (context, entries, _) {
          if (entries.isEmpty) return const SizedBox.shrink();
          return ExpansionTile(
            title: Text('Paperless diagnostics (${entries.length})'),
            children: [
              SizedBox(
                height: 150,
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    for (final entry in entries.reversed.take(30))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: SelectableText(
                          entry,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: PaperlessLog.snapshot.join('\n')),
                  );
                  if (context.mounted) {
                    _showMessage('Diagnostics copied without credentials.');
                  }
                },
                icon: const Icon(Icons.copy),
                label: const Text('Copy diagnostics'),
              ),
            ],
          );
        },
      ),
      Expanded(
        child: _documents.isEmpty && _syncing
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 12),
                    Text(_progress ?? 'Refreshing remote documents…'),
                  ],
                ),
              )
            : RefreshIndicator(
                onRefresh: _refreshRemoteList,
                child: _documents.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: const [
                          SizedBox(height: 64),
                          Icon(Icons.cloud_download_outlined, size: 52),
                          SizedBox(height: 12),
                          Center(
                            child: Text(
                              'Pull down or tap “Refresh remote list” to load Paperless documents.',
                            ),
                          ),
                        ],
                      )
                    : ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        itemCount: _documents.length,
                        itemBuilder: (context, index) {
                          final document = _documents[index];
                          final thumbnail = _thumbnails[document.id];
                          return Card(
                            margin: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 4,
                            ),
                            child: ListTile(
                              leading: thumbnail == null
                                  ? const SizedBox.square(
                                      dimension: 56,
                                      child: Icon(Icons.description_outlined),
                                    )
                                  : Image.memory(
                                      thumbnail,
                                      width: 56,
                                      height: 72,
                                      fit: BoxFit.cover,
                                    ),
                              title: Text(
                                document.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                'Paperless #${document.id}'
                                '${document.createdDate == null ? '' : ' · ${document.createdDate!.toLocal().toString().split(' ').first}'}',
                              ),
                              trailing: IconButton(
                                tooltip: 'Download and open remote PDF',
                                onPressed: _syncing
                                    ? null
                                    : () => _openRemotePdf(document),
                                icon: const Icon(Icons.picture_as_pdf_outlined),
                              ),
                            ),
                          );
                        },
                      ),
              ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) return _buildBody();
    return Scaffold(
      appBar: AppBar(title: const Text('Paperless documents')),
      body: _buildBody(),
    );
  }
}
