import 'dart:io';

import 'package:flutter/material.dart';

import '../data/local_document_repository.dart';
import '../models/local_document.dart';

class LocalDocumentScreen extends StatefulWidget {
  const LocalDocumentScreen({
    required this.documentId,
    required this.repository,
    super.key,
  });

  final String documentId;
  final LocalDocumentRepository repository;

  @override
  State<LocalDocumentScreen> createState() => _LocalDocumentScreenState();
}

class _LocalDocumentScreenState extends State<LocalDocumentScreen> {
  LocalDocumentDetail? _detail;
  late final TextEditingController _titleController;
  bool _loading = true;
  bool _savingTitle = false;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController();
    _load();
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final detail = await widget.repository.getDocument(widget.documentId);
    if (!mounted) return;
    setState(() {
      _detail = detail;
      _loading = false;
      if (detail != null) _titleController.text = detail.document.title;
    });
  }

  Future<void> _saveTitle() async {
    final detail = _detail;
    if (detail == null) return;
    setState(() => _savingTitle = true);
    try {
      await widget.repository.updateTitle(
        widget.documentId,
        _titleController.text,
      );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Title saved on this device.')),
        );
      }
    } catch (error) {
      _showError('Could not save title: $error');
    } finally {
      if (mounted) setState(() => _savingTitle = false);
    }
  }

  Future<void> _rotate(LocalDocumentPage page) async {
    await widget.repository.updatePageRotation(
      page.id,
      page.rotationDegrees + 90,
    );
    await _load();
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    final pages = _detail?.pages;
    if (pages == null) return;
    final ids = pages.map((page) => page.id).toList();
    final moved = ids.removeAt(oldIndex);
    ids.insert(newIndex, moved);
    await widget.repository.reorderPages(widget.documentId, ids);
    await _load();
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    return Scaffold(
      appBar: AppBar(title: const Text('Local document')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : detail == null
          ? const Center(child: Text('Document not found.'))
          : SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _titleController,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _saveTitle(),
                            decoration: const InputDecoration(
                              labelText: 'Document title',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Save title locally',
                          onPressed: _savingTitle ? null : _saveTitle,
                          icon: _savingTitle
                              ? const SizedBox.square(
                                  dimension: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.save_outlined),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Text('${detail.pages.length} pages'),
                        const Spacer(),
                        const Text('Drag to reorder · rotate to edit'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ReorderableListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      itemCount: detail.pages.length,
                      onReorderItem: _reorder,
                      itemBuilder: (context, index) {
                        final page = detail.pages[index];
                        return Card(
                          key: ValueKey(page.id),
                          clipBehavior: Clip.antiAlias,
                          child: Row(
                            children: [
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('Page ${index + 1}'),
                                      const SizedBox(height: 8),
                                      Center(
                                        child: Transform.rotate(
                                          angle:
                                              page.rotationDegrees *
                                              3.141592653589793 /
                                              180,
                                          child: Image.file(
                                            File(page.originalPath),
                                            fit: BoxFit.contain,
                                            height: 220,
                                            errorBuilder: (_, _, _) =>
                                                const SizedBox(
                                                  height: 220,
                                                  child: Center(
                                                    child: Icon(
                                                      Icons
                                                          .broken_image_outlined,
                                                      size: 48,
                                                    ),
                                                  ),
                                                ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Rotate page clockwise',
                                onPressed: () => _rotate(page),
                                icon: const Icon(Icons.rotate_right),
                              ),
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 8),
                                child: Icon(Icons.drag_handle),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
