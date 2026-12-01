import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/local_document_repository.dart';
import '../models/local_document.dart';
import '../services/document_processing_service.dart';
import '../services/external_document_store.dart';
import '../widgets/stored_document_image.dart';
import 'page_crop_screen.dart';

class LocalDocumentScreen extends StatefulWidget {
  const LocalDocumentScreen({
    required this.documentId,
    required this.repository,
    required this.documentStore,
    required this.processingService,
    super.key,
  });

  final String documentId;
  final LocalDocumentRepository repository;
  final ExternalDocumentStore documentStore;
  final DocumentProcessingService processingService;

  @override
  State<LocalDocumentScreen> createState() => _LocalDocumentScreenState();
}

class _LocalDocumentScreenState extends State<LocalDocumentScreen> {
  LocalDocumentDetail? _detail;
  late final TextEditingController _titleController;
  bool _loading = true;
  bool _savingTitle = false;
  bool _processing = false;
  String _processingMessage = '';
  double _processingProgress = 0;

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
    if (_detail == null) return;
    setState(() => _savingTitle = true);
    try {
      await widget.repository.updateTitle(
        widget.documentId,
        _titleController.text,
      );
      await _load();
      await _refreshManifest();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Title saved in Documents/Senpapera.')),
        );
      }
    } catch (error) {
      _showMessage('Could not save title: $error');
    } finally {
      if (mounted) setState(() => _savingTitle = false);
    }
  }

  Future<void> _processDocument() async {
    if (!await _confirmIndraLicense() || !mounted) return;
    setState(() {
      _processing = true;
      _processingMessage = 'Starting local OCR…';
      _processingProgress = 0;
    });
    try {
      final pdfUri = await widget.processingService.runOcrAndCreatePdf(
        widget.documentId,
        onProgress: (message, progress) {
          if (mounted) {
            setState(() {
              _processingMessage = message;
              _processingProgress = progress;
            });
          }
        },
      );
      await _load();
      if (mounted) {
        _showMessage('OCR complete. PDF saved locally.');
      }
      if (pdfUri.isEmpty) throw StateError('PDF was not saved.');
    } catch (error) {
      if (mounted) _showMessage('Could not process document: $error');
    } finally {
      if (mounted) setState(() => _processing = false);
    }
  }

  Future<bool> _confirmIndraLicense() async {
    const acceptanceKey = 'indra_ocr_1_2_0_license_accepted';
    final preferences = await SharedPreferences.getInstance();
    if (preferences.getBool(acceptanceKey) == true) return true;
    final license = await rootBundle.loadString('assets/ocr/LICENSE');
    if (!mounted) return false;
    final accepted =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Indra OCR model license'),
            content: SizedBox(
              width: 560,
              height: 480,
              child: SingleChildScrollView(
                child: Text(
                  'The bundled Indra OCR model is distributed under a modified '
                  'OpenRAIL-M license with use restrictions. Read the terms '
                  'below and continue only if your use complies.\n\n$license',
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('I agree'),
              ),
            ],
          ),
        ) ??
        false;
    if (accepted) await preferences.setBool(acceptanceKey, true);
    return accepted;
  }

  Future<void> _openPdf(String uri) async {
    try {
      await widget.documentStore.openPdf(uri);
    } catch (error) {
      if (mounted) _showMessage('Could not open PDF: $error');
    }
  }

  Future<void> _rotate(LocalDocumentPage page) async {
    await widget.repository.updatePageRotation(
      page.id,
      page.rotationDegrees + 90,
    );
    await _load();
    await _refreshManifest();
  }

  Future<void> _crop(LocalDocumentPage page) async {
    try {
      final imageBytes = await widget.documentStore.readBytes(page.originalUri);
      if (!mounted) return;
      final cropped = await Navigator.of(context).push<CropPageEdit>(
        MaterialPageRoute<CropPageEdit>(
          builder: (_) => PageCropScreen(
            imageBytes: imageBytes,
            rotationDegrees: page.rotationDegrees,
            initialBounds: page.cropBounds,
          ),
        ),
      );
      if (cropped == null || !mounted) return;

      final editedUri = await widget.documentStore.saveEditedPage(
        documentId: widget.documentId,
        pageId: page.id,
        bytes: cropped.imageBytes,
      );
      await widget.repository.savePageEdit(
        page.id,
        editedUri,
        cropped.bounds,
        page.rotationDegrees,
      );
      await _load();
      await _refreshManifest();
      if (mounted) _showMessage('Crop saved. Original scan is unchanged.');
    } catch (error) {
      _showMessage('Could not save crop: $error');
    }
  }

  Future<void> _resetPage(LocalDocumentPage page) async {
    final editedUri = page.editedUri;
    if (editedUri == null) return;
    try {
      await widget.repository.resetPageEdit(page.id);
      await widget.documentStore.deleteFile(editedUri);
      await _load();
      await _refreshManifest();
      if (mounted) _showMessage('Page restored to the original scan.');
    } catch (error) {
      _showMessage('Could not restore the original page: $error');
    }
  }

  Future<void> _refreshManifest() async {
    try {
      await widget.documentStore.refreshManifest(widget.documentId);
    } catch (error) {
      if (mounted) _showMessage('Page saved; manifest update failed: $error');
    }
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    final pages = _detail?.pages;
    if (pages == null) return;
    final ids = pages.map((page) => page.id).toList();
    final moved = ids.removeAt(oldIndex);
    ids.insert(newIndex, moved);
    await widget.repository.reorderPages(widget.documentId, ids);
    await _load();
    await _refreshManifest();
  }

  void _showMessage(String message) {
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
                          tooltip: 'Save title',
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
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      alignment: WrapAlignment.center,
                      children: [
                        FilledButton.icon(
                          onPressed: _processing ? null : _processDocument,
                          icon: _processing
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.document_scanner_outlined),
                          label: Text(
                            _processing ? 'Processing…' : 'OCR + create PDF',
                          ),
                        ),
                        if (detail.document.pdfUri != null)
                          OutlinedButton.icon(
                            onPressed: () => _openPdf(detail.document.pdfUri!),
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            label: const Text('Open PDF'),
                          ),
                      ],
                    ),
                  ),
                  if (_processing)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Column(
                        children: [
                          LinearProgressIndicator(
                            value: _processingProgress.clamp(0, 1),
                          ),
                          const SizedBox(height: 4),
                          Text(_processingMessage),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Text('${detail.pages.length} pages'),
                        const Spacer(),
                        const Text('Drag to reorder · crop or rotate'),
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
                                          child: StoredDocumentImage(
                                            documentStore: widget.documentStore,
                                            uri: page.displayUri,
                                            fit: BoxFit.contain,
                                            width: double.infinity,
                                            height: 220,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Crop page',
                                    onPressed: () => _crop(page),
                                    icon: const Icon(Icons.crop),
                                  ),
                                  IconButton(
                                    tooltip: 'Rotate page clockwise',
                                    onPressed: () => _rotate(page),
                                    icon: const Icon(Icons.rotate_right),
                                  ),
                                  if (page.editedUri != null)
                                    IconButton(
                                      tooltip: 'Restore original page',
                                      onPressed: () => _resetPage(page),
                                      icon: const Icon(Icons.restore),
                                    ),
                                ],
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
