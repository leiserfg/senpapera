import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/external_document_store.dart';

class StoredDocumentImage extends StatefulWidget {
  const StoredDocumentImage({
    required this.documentStore,
    required this.uri,
    required this.fit,
    required this.width,
    required this.height,
    super.key,
  });

  final ExternalDocumentStore documentStore;
  final String? uri;
  final BoxFit fit;
  final double width;
  final double height;

  @override
  State<StoredDocumentImage> createState() => _StoredDocumentImageState();
}

class _StoredDocumentImageState extends State<StoredDocumentImage> {
  Future<Uint8List>? _bytesFuture;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant StoredDocumentImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uri != widget.uri) _load();
  }

  void _load() {
    final uri = widget.uri;
    _bytesFuture = uri == null ? null : widget.documentStore.readBytes(uri);
  }

  @override
  Widget build(BuildContext context) {
    final bytesFuture = _bytesFuture;
    if (bytesFuture == null) return _placeholder();
    return FutureBuilder<Uint8List>(
      future: bytesFuture,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) {
          return snapshot.hasError
              ? _placeholder(Icons.broken_image_outlined)
              : _placeholder(Icons.hourglass_empty);
        }
        return Image.memory(
          bytes,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          errorBuilder: (_, _, _) => _placeholder(Icons.broken_image_outlined),
        );
      },
    );
  }

  Widget _placeholder([IconData icon = Icons.description_outlined]) => SizedBox(
    width: widget.width,
    height: widget.height,
    child: Icon(icon, size: 36),
  );
}
