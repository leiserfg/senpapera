import 'package:flutter/material.dart';

import '../data/local_document_repository.dart';
import '../services/external_document_store.dart';
import '../services/paperless/paperless_api_client.dart';
import '../services/paperless/paperless_connection_storage.dart';
import 'remote_documents_screen.dart';

class PaperlessConnectionScreen extends StatefulWidget {
  const PaperlessConnectionScreen({
    required this.storage,
    required this.documentStore,
    required this.repository,
    this.openRemoteAfterConnect = true,
    super.key,
  });

  final PaperlessConnectionStorage storage;
  final ExternalDocumentStore documentStore;
  final LocalDocumentRepository repository;
  final bool openRemoteAfterConnect;

  @override
  State<PaperlessConnectionScreen> createState() =>
      _PaperlessConnectionScreenState();
}

class _PaperlessConnectionScreenState extends State<PaperlessConnectionScreen> {
  final _serverController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  PaperlessConnection? _connection;
  bool _loading = true;
  bool _connecting = false;
  bool _reenterCredentials = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadConnection();
  }

  @override
  void dispose() {
    _serverController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _loadConnection() async {
    try {
      final connection = await widget.storage.read();
      if (!mounted) return;
      setState(() {
        _connection = connection;
        _serverController.text = connection?.serverUrl ?? '';
        _usernameController.text = connection?.username ?? '';
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Could not read the saved connection: $error';
        });
      }
    }
  }

  Future<void> _connect() async {
    final serverUrl = _serverController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    if (serverUrl.isEmpty || username.isEmpty || password.isEmpty) {
      setState(() => _error = 'Enter the server URL, username, and password.');
      return;
    }
    setState(() {
      _connecting = true;
      _error = null;
    });
    try {
      final token = await PaperlessApiClient.authenticate(
        serverUrl: serverUrl,
        username: username,
        password: password,
      );
      final connection = PaperlessConnection(
        serverUrl: serverUrl,
        token: token,
        username: username,
        password: password,
      );
      // Verify that the token can access the API before persisting it.
      final client = PaperlessApiClient(serverUrl: serverUrl, token: token);
      try {
        await client.fetchAllDocuments(limit: 1);
      } finally {
        client.close();
      }
      await widget.storage.save(connection);
      if (!mounted) return;
      setState(() {
        _connection = connection;
        _reenterCredentials = false;
      });
      _passwordController.clear();
      if (widget.openRemoteAfterConnect) {
        await _openRemoteDocuments(connection);
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  Future<void> _signOut() async {
    try {
      await widget.storage.clear();
      if (!mounted) return;
      setState(() {
        _connection = null;
        _passwordController.clear();
      });
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not sign out: $error');
    }
  }

  Future<void> _openRemoteDocuments(PaperlessConnection connection) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RemoteDocumentsScreen(
          connection: connection,
          documentStore: widget.documentStore,
          repository: widget.repository,
          storage: widget.storage,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final connection = _connection;
    return Scaffold(
      appBar: AppBar(title: const Text('Paperless connection')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const Text(
                  'Connect only when you choose to. Senpapera uses HTTPS and '
                  'stores the API token and reconnect credentials in Android '
                  'secure storage.',
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: _serverController,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Paperless server URL',
                    hintText: 'https://paperless.example.com',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (connection == null || _reenterCredentials) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _usernameController,
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Username',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passwordController,
                    obscureText: true,
                    onSubmitted: (_) => _connecting ? null : _connect(),
                    decoration: const InputDecoration(
                      labelText: 'Password',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _connecting ? null : _connect,
                    icon: _connecting
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.link),
                    label: Text(
                      _connecting
                          ? 'Connecting…'
                          : connection == null
                          ? 'Connect'
                          : 'Reconnect and update credentials',
                    ),
                  ),
                ],
                if (connection != null && !_reenterCredentials) ...[
                  const SizedBox(height: 16),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.cloud_done_outlined),
                      title: const Text('Connected'),
                      subtitle: Text(connection.serverUrl),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () => _openRemoteDocuments(connection),
                    icon: const Icon(Icons.cloud_sync_outlined),
                    label: const Text('Browse remote documents'),
                  ),
                  TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _reenterCredentials = true;
                        _usernameController.text = connection.username ?? '';
                        _passwordController.clear();
                      });
                    },
                    icon: const Icon(Icons.lock_reset_outlined),
                    label: const Text('Re-enter credentials'),
                  ),
                  TextButton.icon(
                    onPressed: _signOut,
                    icon: const Icon(Icons.logout),
                    label: const Text('Sign out'),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}
