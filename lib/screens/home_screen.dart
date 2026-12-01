import 'dart:io';

import 'package:flutter/material.dart';

import '../data/local_document_repository.dart';
import '../models/local_document.dart';
import '../services/scan_service.dart';
import 'local_document_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    required this.repository,
    required this.scanService,
    super.key,
  });

  final LocalDocumentRepository repository;
  final ScanService scanService;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<LocalDocument> _documents = const [];
  bool _loading = true;
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    _loadDocuments();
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
    setState(() => _scanning = true);
    try {
      final id = await widget.scanService.scanAndImport();
      if (id == null || !mounted) return;
      await _loadDocuments();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => LocalDocumentScreen(
            documentId: id,
            repository: widget.repository,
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

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Senpapera'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Chip(
                avatar: const Icon(Icons.cloud_off, size: 18),
                label: const Text('Offline ready'),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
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
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => LocalDocumentScreen(
                                documentId: _documents[index].id,
                                repository: widget.repository,
                              ),
                            ),
                          );
                          await _loadDocuments();
                        },
                      ),
                    ),
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _scanning ? null : _scan,
        icon: _scanning
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.document_scanner_outlined),
        label: Text(_scanning ? 'Scanning…' : 'Scan document'),
      ),
    );
  }
}

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({required this.document, required this.onTap});

  final LocalDocument document;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final previewPath = document.previewPath;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.all(12),
        leading: SizedBox(
          width: 58,
          height: 72,
          child: previewPath == null
              ? const Icon(Icons.description_outlined, size: 36)
              : Image.file(
                  File(previewPath),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) =>
                      const Icon(Icons.broken_image_outlined, size: 36),
                ),
        ),
        title: Text(
          document.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${document.pageCount} ${document.pageCount == 1 ? 'page' : 'pages'} · '
          'Local · ${_formatDate(document.updatedAt)}',
        ),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }

  String _formatDate(DateTime date) {
    final local = date.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }
}
