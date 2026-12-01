import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/local_document_repository.dart';
import '../models/local_document.dart';
import '../services/document_processing_service.dart';
import '../services/external_document_store.dart';
import '../services/paperless/paperless_connection_storage.dart';
import '../services/scan_service.dart';
import '../widgets/stored_document_image.dart';
import 'camera_capture_screen.dart';
import 'local_document_screen.dart';
import 'paperless_connection_screen.dart';
import 'remote_documents_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    required this.repository,
    required this.documentStore,
    required this.scanService,
    required this.processingService,
    required this.paperlessStorage,
    super.key,
  });

  final LocalDocumentRepository repository;
  final ExternalDocumentStore documentStore;
  final ScanService scanService;
  final DocumentProcessingService processingService;
  final PaperlessConnectionStorage paperlessStorage;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  List<LocalDocument> _documents = const [];
  bool _loading = true;
  bool _scanning = false;
  int _selectedTab = 0;
  late final TabController _tabController;
  final _paperlessTabKey = GlobalKey<_PaperlessDocumentsTabState>();
  final Set<String> _deletingDocuments = {};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(_onTabChanged);
    _loadDocuments();
  }

  @override
  void dispose() {
    _tabController
      ..removeListener(_onTabChanged)
      ..dispose();
    super.dispose();
  }

  void _onTabChanged() {
    if (_selectedTab == _tabController.index) return;
    setState(() => _selectedTab = _tabController.index);
  }

  Future<void> _loadDocuments() async {
    try {
      final documents = await widget.repository.listDocuments();
      if (mounted) setState(() => _documents = documents);
    } catch (error) {
      if (mounted) _showMessage('Could not load local documents: $error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    try {
      String? id;
      try {
        id = await widget.scanService.scanAndImport();
      } catch (error) {
        if (!mounted) return;
        id = await _offerCameraFallback(error);
      }
      final documentId = id;
      if (documentId == null || !mounted) return;
      await _loadDocuments();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => LocalDocumentScreen(
            documentId: documentId,
            repository: widget.repository,
            documentStore: widget.documentStore,
            processingService: widget.processingService,
          ),
        ),
      );
      await _loadDocuments();
    } catch (error) {
      if (mounted) _showMessage('Could not scan document: $error');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<String?> _offerCameraFallback(Object scannerError) async {
    final useCamera = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Document scanner unavailable'),
        content: Text(
          '$scannerError\n\nYou can use the regular camera capture instead.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.camera_alt_outlined),
            label: const Text('Use camera'),
          ),
        ],
      ),
    );
    if (useCamera != true || !mounted) return null;
    final pageImages = await Navigator.of(context).push<List<Uint8List>>(
      MaterialPageRoute(builder: (_) => const CameraCaptureScreen()),
    );
    if (pageImages == null || pageImages.isEmpty || !mounted) return null;
    return widget.scanService.importCapturedPages(pageImages);
  }

  Future<void> _sharePdf(LocalDocument document) async {
    final pdfUri = document.pdfUri;
    if (pdfUri == null) {
      _showMessage('The PDF is not ready to share yet.');
      return;
    }
    try {
      await widget.documentStore.sharePdf(pdfUri);
    } catch (error) {
      if (mounted) _showMessage('Could not share PDF: $error');
    }
  }

  Future<void> _deleteDocument(LocalDocument document) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete document?'),
        content: Text(
          'Delete “${document.title}” and all of its original scans, edits, '
          'OCR text, PDF, and manifest from Documents/Senpapera? '
          'This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton.tonal(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deletingDocuments.add(document.id));
    try {
      await widget.documentStore.deleteDocument(document.id);
      await widget.repository.deleteDocument(document.id);
      await _loadDocuments();
      if (mounted) _showMessage('Document deleted.');
    } catch (error) {
      if (mounted) _showMessage('Could not delete document: $error');
    } finally {
      if (mounted) setState(() => _deletingDocuments.remove(document.id));
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _buildLocalTab() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    return RefreshIndicator(
      onRefresh: _loadDocuments,
      child: _documents.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [
                SizedBox(height: 100),
                Icon(Icons.document_scanner_outlined, size: 64),
                SizedBox(height: 16),
                Center(
                  child: Text(
                    'No local documents yet',
                    style: TextStyle(fontSize: 20),
                  ),
                ),
                SizedBox(height: 8),
                Center(child: Text('Scan a document to get started.')),
              ],
            )
          : ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              itemCount: _documents.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) => _DocumentCard(
                document: _documents[index],
                documentStore: widget.documentStore,
                isDeleting: _deletingDocuments.contains(_documents[index].id),
                onShare: () => _sharePdf(_documents[index]),
                onDelete: () => _deleteDocument(_documents[index]),
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => LocalDocumentScreen(
                        documentId: _documents[index].id,
                        repository: widget.repository,
                        documentStore: widget.documentStore,
                        processingService: widget.processingService,
                      ),
                    ),
                  );
                  await _loadDocuments();
                },
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Senpapera'),
        actions: [
          IconButton(
            tooltip: 'Paperless connection settings',
            onPressed: () async {
              await Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => PaperlessConnectionScreen(
                    storage: widget.paperlessStorage,
                    documentStore: widget.documentStore,
                    repository: widget.repository,
                  ),
                ),
              );
              await _paperlessTabKey.currentState?._loadConnection();
            },
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.folder_outlined), text: 'Local'),
            Tab(icon: Icon(Icons.cloud_outlined), text: 'Paperless'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildLocalTab(),
          _PaperlessDocumentsTab(
            key: _paperlessTabKey,
            isActive: _selectedTab == 1,
            storage: widget.paperlessStorage,
            documentStore: widget.documentStore,
            repository: widget.repository,
          ),
        ],
      ),
      floatingActionButton: _selectedTab == 0
          ? FloatingActionButton.extended(
              onPressed: _scanning ? null : _scan,
              icon: _scanning
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.document_scanner_outlined),
              label: Text(_scanning ? 'Scanning…' : 'Scan document'),
            )
          : null,
    );
  }
}

class _PaperlessDocumentsTab extends StatefulWidget {
  const _PaperlessDocumentsTab({
    required this.storage,
    required this.documentStore,
    required this.repository,
    required this.isActive,
    super.key,
  });

  final PaperlessConnectionStorage storage;
  final ExternalDocumentStore documentStore;
  final LocalDocumentRepository repository;
  final bool isActive;

  @override
  State<_PaperlessDocumentsTab> createState() => _PaperlessDocumentsTabState();
}

class _PaperlessDocumentsTabState extends State<_PaperlessDocumentsTab> {
  PaperlessConnection? _connection;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadConnection();
  }

  Future<void> _loadConnection() async {
    try {
      final connection = await widget.storage.read();
      if (!mounted) return;
      setState(() {
        _connection = connection;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not load Paperless connection: $error';
        });
      }
    }
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PaperlessConnectionScreen(
          storage: widget.storage,
          documentStore: widget.documentStore,
          repository: widget.repository,
        ),
      ),
    );
    await _loadConnection();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isActive) {
      return const Center(
        child: Text('Select Paperless to view the remote library.'),
      );
    }
    if (_loading) return const Center(child: CircularProgressIndicator());
    final connection = _connection;
    if (connection != null) {
      return RemoteDocumentsScreen(
        connection: connection,
        documentStore: widget.documentStore,
        repository: widget.repository,
        storage: widget.storage,
        embedded: true,
      );
    }
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(24),
      children: [
        const SizedBox(height: 72),
        const Icon(Icons.cloud_off_outlined, size: 60),
        const SizedBox(height: 16),
        const Center(
          child: Text(
            'No Paperless server connected',
            style: TextStyle(fontSize: 20),
          ),
        ),
        const SizedBox(height: 8),
        const Center(
          child: Text(
            'Local documents stay available offline. Open Paperless settings to connect and view remote documents.',
            textAlign: TextAlign.center,
          ),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: _openSettings,
          icon: const Icon(Icons.settings_outlined),
          label: const Text('Open Paperless settings'),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    );
  }
}

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({
    required this.document,
    required this.documentStore,
    required this.isDeleting,
    required this.onShare,
    required this.onDelete,
    required this.onTap,
  });

  final LocalDocument document;
  final ExternalDocumentStore documentStore;
  final bool isDeleting;
  final VoidCallback onShare;
  final VoidCallback onDelete;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final syncLabel = switch (document.syncState) {
      'pendingUpdate' => 'Pending Paperless update',
      'uploading' => 'Upload in progress',
      'synced' => 'Synced with Paperless',
      _ => 'On device',
    };
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.all(12),
        leading: StoredDocumentImage(
          documentStore: documentStore,
          uri: document.previewUri,
          fit: BoxFit.cover,
          width: 58,
          height: 72,
        ),
        title: Text(
          document.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${document.pageCount} ${document.pageCount == 1 ? 'page' : 'pages'} · '
              '$syncLabel · ${_formatDate(document.updatedAt)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (document.tags.isNotEmpty)
              Text(
                document.tags.join(', '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: document.pdfUri == null ? 'PDF not ready' : 'Share PDF',
              onPressed: document.pdfUri == null ? null : onShare,
              icon: const Icon(Icons.share_outlined),
            ),
            IconButton(
              tooltip: 'Delete document',
              onPressed: isDeleting ? null : onDelete,
              icon: isDeleting
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.delete_outline),
            ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }

  String _formatDate(DateTime date) {
    final local = date.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }
}
