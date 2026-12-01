import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/local_document_repository.dart';
import '../models/remote_document.dart';
import 'remote_document_details_screen.dart';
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
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final Map<int, Future<Uint8List?>> _thumbnailRequests = {};
  final Set<int> _busyPdfActions = {};
  List<RemoteDocument> _documents = const [];
  Uri? _nextPage;
  Timer? _searchDebounce;
  int _requestGeneration = 0;
  int _pushableCount = 0;
  int _processingCount = 0;
  bool _loadingFirstPage = false;
  bool _loadingMore = false;
  bool _pushing = false;
  String? _error;
  String? _progress;
  double? _progressValue;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    _scrollController.addListener(_onScroll);
    _refreshPendingCounts();
    // Entering the Paperless tab is the user's explicit request to view remote
    // data. No request is made while the Local tab is active.
    _loadFirstPage();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController
      ..removeListener(_onSearchChanged)
      ..dispose();
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(
      const Duration(milliseconds: 350),
      () => _loadFirstPage(),
    );
  }

  void _onScroll() {
    if (!_scrollController.hasClients || _nextPage == null || _loadingMore) {
      return;
    }
    if (_scrollController.position.extentAfter < 500) _loadNextPage();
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

  Future<void> _loadFirstPage({bool reconcileUploads = false}) async {
    if (_pushing) return;
    final generation = ++_requestGeneration;
    setState(() {
      _documents = const [];
      _nextPage = null;
      _thumbnailRequests.clear();
      _error = null;
      _progress = 'Loading remote documents…';
      _progressValue = null;
      _loadingFirstPage = true;
      _loadingMore = false;
    });
    await _fetchPage(
      generation: generation,
      append: false,
      reconcileUploads: reconcileUploads,
    );
  }

  Future<void> _loadNextPage() async {
    final next = _nextPage;
    if (next == null || _loadingFirstPage || _loadingMore || _pushing) return;
    final generation = _requestGeneration;
    setState(() {
      _loadingMore = true;
      _progress = 'Loading more remote documents…';
      _progressValue = null;
      _error = null;
    });
    await _fetchPage(generation: generation, append: true, nextPage: next);
  }

  Future<void> _fetchPage({
    required int generation,
    required bool append,
    Uri? nextPage,
    bool reconcileUploads = false,
  }) async {
    final client = PaperlessApiClient(
      serverUrl: widget.connection.serverUrl,
      token: widget.connection.token,
    );
    try {
      final page = await client.fetchDocumentsPage(
        nextPage: nextPage,
        searchTerm: append ? null : _searchController.text,
      );
      if (!mounted || generation != _requestGeneration) return;
      final combined = append
          ? [..._documents, ...page.documents]
          : page.documents;
      setState(() {
        _documents = combined;
        _nextPage = page.nextPage;
        _progress = reconcileUploads ? 'Checking pending uploads…' : null;
        _progressValue = null;
      });

      if (reconcileUploads) {
        final changed =
            await PaperlessSyncService(
              repository: widget.repository,
              documentStore: widget.documentStore,
            ).reconcileUploads(
              client,
              combined,
              onProgress: (message) {
                if (mounted && generation == _requestGeneration) {
                  setState(() {
                    _progress = message;
                    _progressValue = null;
                  });
                }
              },
            );
        if (changed) {
          final refreshed = await client.fetchDocumentsPage(
            searchTerm: _searchController.text,
          );
          if (!mounted || generation != _requestGeneration) return;
          setState(() {
            _documents = refreshed.documents;
            _nextPage = refreshed.nextPage;
          });
          await _refreshPendingCounts();
        }
      }
      if (mounted && generation == _requestGeneration) {
        setState(() => _progress = null);
      }
    } catch (error) {
      if (mounted && generation == _requestGeneration) {
        setState(() => _error = '$error');
      }
    } finally {
      client.close();
      if (mounted && generation == _requestGeneration) {
        setState(() {
          _loadingFirstPage = false;
          _loadingMore = false;
          _progressValue = null;
        });
      }
    }
  }

  Future<void> _pushLocalChanges() async {
    if (_pushing || _pushableCount == 0) return;
    setState(() {
      _pushing = true;
      _error = null;
      _progress = 'Pushing local documents…';
      _progressValue = null;
    });
    var client = PaperlessApiClient(
      serverUrl: widget.connection.serverUrl,
      token: widget.connection.token,
    );
    try {
      try {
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
        await PaperlessSyncService(
          repository: widget.repository,
          documentStore: widget.documentStore,
        ).pushLocalChanges(client);
      }
    } catch (error) {
      PaperlessLog.error(
        'Local push UI action failed with ${error.runtimeType}',
      );
      if (mounted) setState(() => _error = '$error');
    } finally {
      client.close();
      if (mounted) {
        setState(() {
          _pushing = false;
          _progress = null;
          _progressValue = null;
        });
      }
      await _refreshPendingCounts();
    }
  }

  Future<Uint8List?> _fetchThumbnail(RemoteDocument document) async {
    final client = PaperlessApiClient(
      serverUrl: widget.connection.serverUrl,
      token: widget.connection.token,
    );
    try {
      return await client.fetchThumbnail(document.id);
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  Future<void> _refreshRemoteList() async {
    if (_loadingFirstPage || _loadingMore || _pushing) return;
    await _loadFirstPage(reconcileUploads: true);
  }

  Future<void> _openRemoteDetails(RemoteDocument document) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RemoteDocumentDetailsScreen(
          connection: widget.connection,
          document: document,
        ),
      ),
    );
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

    await _shareOrOpenRemotePdf(document, share: false);
  }

  Future<void> _shareRemotePdf(RemoteDocument document) =>
      _shareOrOpenRemotePdf(document, share: true);

  Future<void> _shareOrOpenRemotePdf(
    RemoteDocument document, {
    required bool share,
  }) async {
    if (!_busyPdfActions.add(document.id)) return;
    if (mounted) setState(() {});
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
      if (share) {
        await widget.documentStore.sharePdf(uri);
      } else {
        await widget.documentStore.openPdf(uri);
      }
    } catch (error) {
      if (mounted) {
        _showMessage(
          share
              ? 'Could not share remote PDF: $error'
              : 'Could not open remote PDF: $error',
        );
      }
    } finally {
      client.close();
      _busyPdfActions.remove(document.id);
      if (mounted) setState(() {});
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _buildBody() => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
        child: TextField(
          controller: _searchController,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) {
            _searchDebounce?.cancel();
            _loadFirstPage();
          },
          decoration: InputDecoration(
            labelText: 'Search Paperless documents',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _searchController.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () => _searchController.clear(),
                    icon: const Icon(Icons.clear),
                  ),
            border: const OutlineInputBorder(),
          ),
        ),
      ),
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
                    onPressed: _pushing ? null : _pushLocalChanges,
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: Text('Push $_pushableCount local changes'),
                  ),
                ],
              ],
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
        child: _loadingFirstPage && _documents.isEmpty
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 12),
                    Text(_progress ?? 'Loading remote documents…'),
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
                              'Pull down to refresh the Paperless document list.',
                            ),
                          ),
                        ],
                      )
                    : ListView.builder(
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        itemCount:
                            _documents.length + (_nextPage == null ? 0 : 1),
                        itemBuilder: (context, index) {
                          if (index >= _documents.length) {
                            return const Padding(
                              padding: EdgeInsets.all(16),
                              child: Center(child: CircularProgressIndicator()),
                            );
                          }
                          final document = _documents[index];
                          return _RemoteDocumentCard(
                            document: document,
                            thumbnail: _thumbnailRequests.putIfAbsent(
                              document.id,
                              () => _fetchThumbnail(document),
                            ),
                            busy: _busyPdfActions.contains(document.id),
                            onTap: () => _openRemoteDetails(document),
                            onSharePdf: () => _shareRemotePdf(document),
                            onOpenPdf: () => _openRemotePdf(document),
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

class _RemoteDocumentCard extends StatelessWidget {
  const _RemoteDocumentCard({
    required this.document,
    required this.thumbnail,
    required this.busy,
    required this.onTap,
    required this.onSharePdf,
    required this.onOpenPdf,
  });

  final RemoteDocument document;
  final Future<Uint8List?> thumbnail;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onSharePdf;
  final VoidCallback onOpenPdf;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: ListTile(
        onTap: onTap,
        leading: FutureBuilder<Uint8List?>(
          future: thumbnail,
          builder: (context, snapshot) {
            final bytes = snapshot.data;
            if (bytes == null) {
              return const SizedBox.square(
                dimension: 56,
                child: Icon(Icons.description_outlined),
              );
            }
            return Image.memory(
              bytes,
              width: 56,
              height: 72,
              fit: BoxFit.cover,
            );
          },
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
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Share remote PDF',
              onPressed: busy ? null : onSharePdf,
              icon: busy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.share_outlined),
            ),
            IconButton(
              tooltip: 'Open remote PDF',
              onPressed: busy ? null : onOpenPdf,
              icon: const Icon(Icons.picture_as_pdf_outlined),
            ),
          ],
        ),
      ),
    );
  }
}
