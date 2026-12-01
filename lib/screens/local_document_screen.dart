import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/local_document_repository.dart';
import '../models/local_document.dart';
import '../services/document_processing_service.dart';
import '../services/external_document_store.dart';
import '../widgets/stored_document_image.dart';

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
  late final TextEditingController _tagsController;
  bool _loading = true;
  bool _savingMetadata = false;
  bool _processing = false;
  bool _processingError = false;
  String _processingMessage = '';
  double _processingProgress = 0;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController();
    _tagsController = TextEditingController();
    _load().then((_) => _processIfNeeded());
  }

  @override
  void dispose() {
    _titleController.dispose();
    _tagsController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final detail = await widget.repository.getDocument(widget.documentId);
    if (!mounted) return;
    setState(() {
      _detail = detail;
      _loading = false;
      if (detail != null) {
        _titleController.text = detail.document.title;
        _tagsController.text = detail.document.tags.join(', ');
      }
    });
  }

  Future<void> _saveMetadata() async {
    final current = _detail;
    if (current == null) return;
    final title = _titleController.text.trim().isEmpty
        ? 'Untitled document'
        : _titleController.text.trim();
    final tags = _tagsController.text
        .split(',')
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toSet()
        .toList(growable: false);
    final titleChanged = title != current.document.title;
    final tagsChanged = !listEquals(tags, current.document.tags);
    if (!titleChanged && !tagsChanged) {
      _showMessage('No document details changed.');
      return;
    }

    setState(() => _savingMetadata = true);
    try {
      if (titleChanged) {
        await widget.repository.updateTitle(widget.documentId, title);
      }
      if (tagsChanged) {
        await widget.repository.updateTags(widget.documentId, tags);
      }
      await _load();
      await _refreshManifest();
      if (titleChanged || current.document.pdfUri == null) {
        await _processDocument(runOcr: false);
      }
      if (mounted) _showMessage('Title and tags saved.');
    } catch (error) {
      _showMessage('Could not save document details: $error');
    } finally {
      if (mounted) setState(() => _savingMetadata = false);
    }
  }

  Future<void> _processIfNeeded() async {
    final detail = _detail;
    if (detail == null ||
        detail.pages.isEmpty ||
        detail.document.pdfUri != null) {
      return;
    }
    await _processDocument();
  }

  Future<void> _processDocument({bool runOcr = true}) async {
    if (_processing) return;
    final performOcr =
        runOcr || (_detail?.pages.any((page) => page.ocrLines.isEmpty) ?? true);
    if (performOcr && !await _confirmIndraLicense()) {
      if (mounted) {
        setState(() {
          _processingError = true;
          _processingMessage = 'OCR is waiting for license acknowledgement.';
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _processing = true;
      _processingError = false;
      _processingMessage = performOcr ? 'Starting local OCR…' : 'Updating PDF…';
      _processingProgress = 0;
    });
    try {
      void onProgress(String message, double progress) {
        if (mounted) {
          setState(() {
            _processingMessage = message;
            _processingProgress = progress;
          });
        }
      }

      final pdfUri = performOcr
          ? await widget.processingService.runOcrAndCreatePdf(
              widget.documentId,
              onProgress: onProgress,
            )
          : await widget.processingService.createPdfFromStoredOcr(
              widget.documentId,
              onProgress: onProgress,
            );
      if (pdfUri.isEmpty) throw StateError('PDF was not saved.');
      await _load();
      if (mounted) _showMessage('PDF saved locally.');
    } catch (error) {
      if (mounted) {
        setState(() {
          _processingError = true;
          _processingMessage = 'Processing failed: $error';
        });
        _showMessage('Could not process document: $error');
      }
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

  Future<void> _refreshManifest() async {
    try {
      await widget.documentStore.refreshManifest(widget.documentId);
    } catch (error) {
      if (mounted) _showMessage('Page saved; manifest update failed: $error');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final ocrText =
        detail?.pages
            .expand((page) => page.ocrLines.map((line) => line.text))
            .where((text) => text.trim().isNotEmpty)
            .join('\n') ??
        '';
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
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Column(
                      children: [
                        TextField(
                          controller: _titleController,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Document title',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _tagsController,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _saveMetadata(),
                          decoration: const InputDecoration(
                            labelText: 'Tags',
                            hintText: 'Separate tags with commas',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.icon(
                            onPressed: _savingMetadata ? null : _saveMetadata,
                            icon: _savingMetadata
                                ? const SizedBox.square(
                                    dimension: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.save_outlined),
                            label: const Text('Save details'),
                          ),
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
                        if (_processingError)
                          OutlinedButton.icon(
                            onPressed: _processing
                                ? null
                                : () => _processDocument(),
                            icon: const Icon(Icons.refresh),
                            label: const Text('Retry OCR + PDF'),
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
                        const Text('Scanned pages'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      itemCount:
                          detail.pages.length + (ocrText.isEmpty ? 0 : 1),
                      itemBuilder: (context, index) {
                        if (ocrText.isNotEmpty && index == 0) {
                          final preview = ocrText.replaceAll(
                            RegExp(r'\s+'),
                            ' ',
                          );
                          return Card(
                            child: ExpansionTile(
                              title: const Text('Recognized text'),
                              subtitle: Text(
                                preview,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              children: [
                                Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: SelectableText(ocrText),
                                ),
                              ],
                            ),
                          );
                        }
                        final pageIndex = index - (ocrText.isEmpty ? 0 : 1);
                        final page = detail.pages[pageIndex];
                        return Card(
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
