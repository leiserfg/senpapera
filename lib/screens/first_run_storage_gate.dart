import 'package:flutter/material.dart';

import '../services/external_document_store.dart';

class FirstRunStorageGate extends StatefulWidget {
  const FirstRunStorageGate({
    required this.documentStore,
    required this.child,
    super.key,
  });

  final ExternalDocumentStore documentStore;
  final Widget child;

  @override
  State<FirstRunStorageGate> createState() => _FirstRunStorageGateState();
}

class _FirstRunStorageGateState extends State<FirstRunStorageGate> {
  bool _checking = true;
  bool _ready = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _prepareExistingStorage();
  }

  Future<void> _prepareExistingStorage() async {
    try {
      if (await widget.documentStore.hasSelectedFolder()) {
        await widget.documentStore.migrateLegacyDocuments();
        if (mounted) setState(() => _ready = true);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not open document storage: $error');
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _chooseFolder() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final selected = await widget.documentStore.chooseFolder();
      if (selected == null) return;
      await widget.documentStore.migrateLegacyDocuments();
      if (mounted) setState(() => _ready = true);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = 'Could not set up external document storage: $error',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_ready) return widget.child;

    return Scaffold(
      appBar: AppBar(title: const Text('Welcome to Senpapera')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.folder_open,
                    size: 72,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Choose your document folder',
                    style: Theme.of(context).textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Choose Documents. Senpapera will create Documents/Senpapera '
                    'and store your original scans and page edits there directly. '
                    'Only the document index stays in app-private storage. Android '
                    'will grant access in its folder picker; no broad storage '
                    'permission is needed.',
                    textAlign: TextAlign.center,
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 20),
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 28),
                  FilledButton.icon(
                    onPressed: _busy ? null : _chooseFolder,
                    icon: _busy
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.folder_open),
                    label: Text(
                      _busy ? 'Preparing folder…' : 'Choose Documents folder',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
