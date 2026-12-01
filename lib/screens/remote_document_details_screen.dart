import 'package:flutter/material.dart';

import '../models/remote_document.dart';
import '../services/paperless/paperless_api_client.dart';
import '../services/paperless/paperless_connection_storage.dart';

class RemoteDocumentDetailsScreen extends StatefulWidget {
  const RemoteDocumentDetailsScreen({
    required this.connection,
    required this.document,
    super.key,
  });

  final PaperlessConnection connection;
  final RemoteDocument document;

  @override
  State<RemoteDocumentDetailsScreen> createState() =>
      _RemoteDocumentDetailsScreenState();
}

class _RemoteDocumentDetailsScreenState
    extends State<RemoteDocumentDetailsScreen> {
  late RemoteDocument _document = widget.document;
  List<String> _tagNames = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadDetails();
  }

  Future<void> _loadDetails() async {
    final client = PaperlessApiClient(
      serverUrl: widget.connection.serverUrl,
      token: widget.connection.token,
    );
    try {
      final results = await Future.wait([
        client.fetchDocumentDetails(widget.document.id),
        client.fetchAllTags(),
      ]);
      final detailedDocument = results[0] as RemoteDocument;
      final tags = results[1] as List<PaperlessTag>;
      final namesById = {for (final tag in tags) tag.id: tag.name};
      if (!mounted) return;
      setState(() {
        _document = detailedDocument;
        _tagNames = [
          for (final tagId in detailedDocument.tags)
            namesById[tagId] ?? 'Tag #$tagId',
        ];
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _tagNames = [for (final id in _document.tags) 'Tag #$id'];
          _error = '$error';
          _loading = false;
        });
      }
    } finally {
      client.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Remote document details')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            _document.title,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          Text('Paperless document #${_document.id}'),
          if (_document.createdDate != null) ...[
            const SizedBox(height: 4),
            Text(
              'Created ${_document.createdDate!.toLocal().toString().split(' ').first}',
            ),
          ],
          if (_loading) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              'Some details could not be loaded: $_error',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 20),
          Text('Tags', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          if (_tagNames.isEmpty)
            const Text('No tags')
          else
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [for (final tag in _tagNames) Chip(label: Text(tag))],
            ),
          const SizedBox(height: 20),
          Text('Content', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          SelectableText(
            _document.content.trim().isEmpty
                ? 'No searchable text content is available for this document.'
                : _document.content,
          ),
          if (_document.originalFileName != null) ...[
            const SizedBox(height: 20),
            Text(
              'Original filename',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            SelectableText(_document.originalFileName!),
          ],
        ],
      ),
    );
  }
}
