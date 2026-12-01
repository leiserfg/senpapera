import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../models/remote_document.dart';
import 'paperless_log.dart';

class PaperlessApiException implements Exception {
  const PaperlessApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class PaperlessTag {
  const PaperlessTag({required this.id, required this.name});

  final int id;
  final String name;

  factory PaperlessTag.fromJson(Map<String, dynamic> json) => PaperlessTag(
    id: (json['id'] as num).toInt(),
    name: json['name'] as String? ?? '',
  );
}

class RemoteDocumentsPage {
  const RemoteDocumentsPage({required this.documents, required this.nextPage});

  final List<RemoteDocument> documents;
  final Uri? nextPage;
}

class PaperlessUploadTask {
  const PaperlessUploadTask({
    required this.taskId,
    required this.status,
    this.relatedDocumentId,
    this.result,
  });

  final String taskId;
  final String status;
  final int? relatedDocumentId;
  final String? result;

  static int? _documentIdFromResult(String? result) {
    if (result == null) return null;
    final match = RegExp(
      r'(?:new\s+)?document\s+id\s+(\d+)',
      caseSensitive: false,
    ).firstMatch(result);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  factory PaperlessUploadTask.fromJson(Map<String, dynamic> json) {
    final related = json['related_document'];
    return PaperlessUploadTask(
      taskId: json['task_id'] as String? ?? '',
      status: json['status'] as String? ?? '',
      relatedDocumentId: related is num
          ? related.toInt()
          : int.tryParse(related?.toString() ?? '') ??
                _documentIdFromResult(json['result'] as String?),
      result: json['result'] as String?,
    );
  }
}

class PaperlessApiClient {
  PaperlessApiClient({
    required String serverUrl,
    required this.token,
    http.Client? httpClient,
  }) : _baseUri = _parseServerUrl(serverUrl),
       _httpClient = httpClient ?? http.Client();

  static const _requestTimeout = Duration(seconds: 30);

  final String token;
  final Uri _baseUri;
  final http.Client _httpClient;
  List<PaperlessTag>? _tagCache;

  static Uri _parseServerUrl(String value) {
    final parsed = Uri.tryParse(value.trim());
    if (parsed == null ||
        parsed.scheme != 'https' ||
        parsed.host.isEmpty ||
        parsed.userInfo.isNotEmpty ||
        parsed.hasQuery ||
        parsed.hasFragment) {
      throw const PaperlessApiException(
        'Enter a valid HTTPS Paperless server URL without credentials or query parameters.',
      );
    }
    final path = parsed.path.endsWith('/') ? parsed.path : '${parsed.path}/';
    return parsed.replace(path: path);
  }

  Uri get _apiRoot => _baseUri.resolve('api/');
  String get normalizedServerUrl => _baseUri.toString();

  static Future<String> authenticate({
    required String serverUrl,
    required String username,
    required String password,
    http.Client? httpClient,
  }) async {
    final baseUri = _parseServerUrl(serverUrl);
    final client = httpClient ?? http.Client();
    final uri = baseUri.resolve('api/token/');
    final stopwatch = Stopwatch()..start();
    PaperlessLog.info('POST /api/token/ started');
    try {
      final response = await client
          .post(
            uri,
            headers: const {
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'username': username, 'password': password}),
          )
          .timeout(_requestTimeout);
      PaperlessLog.info(
        'POST /api/token/ completed status=${response.statusCode} '
        'durationMs=${stopwatch.elapsedMilliseconds}',
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw PaperlessApiException(
          _authError(response.statusCode),
          statusCode: response.statusCode,
        );
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final token = body['token'];
      if (token is! String || token.isEmpty) {
        throw const PaperlessApiException(
          'The server did not return an API token.',
        );
      }
      return token;
    } on FormatException {
      throw const PaperlessApiException(
        'The server returned an invalid authentication response.',
      );
    } on TimeoutException {
      PaperlessLog.error('POST /api/token/ timed out');
      throw const PaperlessApiException('Paperless authentication timed out.');
    } on http.ClientException {
      PaperlessLog.error('POST /api/token/ network failure');
      throw const PaperlessApiException(
        'Could not reach the Paperless server. Check the URL and connection.',
      );
    } finally {
      if (httpClient == null) client.close();
    }
  }

  static String _authError(int statusCode) => switch (statusCode) {
    400 || 401 => 'Paperless rejected the username or password.',
    403 => 'This account is not permitted to access the Paperless API.',
    404 => 'Authentication endpoint not found. Check the server URL.',
    _ => 'Paperless authentication failed (HTTP $statusCode).',
  };

  Future<RemoteDocumentsPage> fetchDocumentsPage({
    Uri? nextPage,
    String? searchTerm,
    int pageSize = 50,
  }) async {
    final uri = nextPage == null
        ? _apiRoot
              .resolve('documents/')
              .replace(
                queryParameters: {
                  'page_size': '$pageSize',
                  if (searchTerm?.trim().isNotEmpty == true)
                    'text': searchTerm!.trim(),
                },
              )
        : _validatedNextUri(
            _apiRoot.resolve('documents/'),
            nextPage.toString(),
          );
    final json = _decodeJsonMap((await _get(uri)).body);
    final results = json['results'];
    if (results is! List) {
      throw const PaperlessApiException(
        'Paperless returned an invalid document list.',
      );
    }
    final documents = [
      for (final item in results)
        if (item is Map<String, dynamic>) RemoteDocument.fromJson(item),
    ];
    final nextValue = json['next'];
    final next = nextValue is String && nextValue.isNotEmpty
        ? _validatedNextUri(uri, nextValue)
        : null;
    return RemoteDocumentsPage(documents: documents, nextPage: next);
  }

  Future<List<RemoteDocument>> fetchAllDocuments({int? limit}) async {
    final documents = <RemoteDocument>[];
    Uri? next;
    var firstPage = true;
    while (firstPage ||
        (next != null && (limit == null || documents.length < limit))) {
      final page = await fetchDocumentsPage(nextPage: next, pageSize: 100);
      firstPage = false;
      documents.addAll(page.documents);
      next = page.nextPage;
    }
    if (limit != null && documents.length > limit) {
      return documents.take(limit).toList(growable: false);
    }
    return documents;
  }

  Future<RemoteDocument> fetchDocumentDetails(int documentId) async {
    final uri = _apiRoot.resolve('documents/$documentId/');
    final json = _decodeJsonMap((await _get(uri)).body);
    return RemoteDocument.fromJson(json);
  }

  Future<List<PaperlessTag>> fetchAllTags() async {
    final cached = _tagCache;
    if (cached != null) return cached;
    final tags = <PaperlessTag>[];
    Uri? next = _apiRoot.resolve('tags/');
    while (next != null) {
      final response = await _get(next);
      final json = _decodeJsonMap(response.body);
      final results = json['results'];
      if (results is! List) {
        throw const PaperlessApiException('Paperless returned invalid tags.');
      }
      for (final item in results) {
        if (item is Map<String, dynamic>) tags.add(PaperlessTag.fromJson(item));
      }
      final value = json['next'];
      next = value is String && value.isNotEmpty
          ? _validatedNextUri(next, value)
          : null;
    }
    _tagCache = tags;
    return tags;
  }

  Future<void> updateDocumentMetadata({
    required int documentId,
    required String title,
    required List<String> tagNames,
  }) async {
    final existingTags = await fetchAllTags();
    final ids = <int>[];
    for (final name
        in tagNames.map((value) => value.trim()).where((e) => e.isNotEmpty)) {
      PaperlessTag? tag;
      for (final candidate in existingTags) {
        if (candidate.name.toLowerCase() == name.toLowerCase()) {
          tag = candidate;
          break;
        }
      }
      if (tag == null) {
        tag = await _createTag(name);
        existingTags.add(tag);
      }
      ids.add(tag.id);
    }
    final uri = _apiRoot.resolve('documents/$documentId/');
    final current = _decodeJsonMap((await _get(uri)).body);
    final currentTitle = current['title'] as String? ?? '';
    final currentTagIds = (current['tags'] as List<dynamic>? ?? const [])
        .whereType<num>()
        .map((id) => id.toInt())
        .toSet();
    if (currentTitle == title && _sameIntSet(currentTagIds, ids.toSet())) {
      PaperlessLog.info(
        'Remote document metadata already matches local title/tags; PATCH skipped',
      );
      return;
    }
    PaperlessLog.info('PATCH ${_safePath(uri)} started');
    final response = await _httpClient
        .patch(
          uri,
          headers: {..._headers, 'Content-Type': 'application/json'},
          body: jsonEncode({'title': title, 'tags': ids}),
        )
        .timeout(_requestTimeout);
    PaperlessLog.info('PATCH ${_safePath(uri)} status=${response.statusCode}');
    _ensureSuccess(response);
  }

  Future<PaperlessTag> _createTag(String name) async {
    final uri = _apiRoot.resolve('tags/');
    PaperlessLog.info('POST /api/tags/ started');
    final response = await _httpClient
        .post(
          uri,
          headers: {..._headers, 'Content-Type': 'application/json'},
          body: jsonEncode({'name': name}),
        )
        .timeout(_requestTimeout);
    PaperlessLog.info('POST /api/tags/ status=${response.statusCode}');
    _ensureSuccess(response);
    return PaperlessTag.fromJson(_decodeJsonMap(response.body));
  }

  Future<String> uploadPdf({
    required Uint8List bytes,
    required String filename,
    required String title,
  }) async {
    final request =
        http.MultipartRequest(
            'POST',
            _apiRoot.resolve('documents/post_document/'),
          )
          ..headers.addAll(_headers)
          ..fields['title'] = title
          ..files.add(
            http.MultipartFile.fromBytes('document', bytes, filename: filename),
          );
    PaperlessLog.info('POST /api/documents/post_document/ started');
    final streamed = await _httpClient.send(request).timeout(_requestTimeout);
    final response = await http.Response.fromStream(streamed);
    PaperlessLog.info(
      'POST /api/documents/post_document/ status=${response.statusCode}',
    );
    _ensureSuccess(response);
    final body = response.body.trim();
    if (body.isEmpty) {
      throw const PaperlessApiException(
        'Paperless accepted the upload without returning a task id.',
      );
    }
    try {
      final decoded = jsonDecode(body);
      if (decoded is String && decoded.isNotEmpty) return decoded;
      if (decoded is Map<String, dynamic> && decoded['task_id'] is String) {
        return decoded['task_id'] as String;
      }
    } on FormatException {
      // Some Paperless versions return the UUID as plain text.
    }
    if (RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(body)) return body;
    throw const PaperlessApiException(
      'Paperless returned an invalid upload task id.',
    );
  }

  Future<PaperlessUploadTask?> fetchUploadTask(String taskId) async {
    final uri = _apiRoot
        .resolve('tasks/')
        .replace(queryParameters: {'task_id': taskId});
    final response = await _get(uri);
    final decoded = jsonDecode(response.body);
    final values = decoded is List
        ? decoded
        : decoded is Map<String, dynamic> && decoded['results'] is List
        ? decoded['results'] as List
        : decoded is Map<String, dynamic> && decoded.containsKey('task_id')
        ? [decoded]
        : const [];
    for (final value in values) {
      if (value is! Map<String, dynamic>) continue;
      if (value['task_id'] != taskId) continue;
      return PaperlessUploadTask.fromJson(value);
    }
    return null;
  }

  Future<Uint8List> fetchThumbnail(int documentId) async =>
      _getBytes(_apiRoot.resolve('documents/$documentId/thumb/'));

  /// This deliberately has no automatic caller: fetch a remote PDF only when
  /// the user explicitly opens that remote document.
  Future<Uint8List> fetchDocumentPdf(int documentId) async =>
      _getBytes(_apiRoot.resolve('documents/$documentId/download/'));

  bool _sameIntSet(Set<int> first, Set<int> second) =>
      first.length == second.length && first.containsAll(second);

  String _safePath(Uri uri) =>
      uri.path.replaceAll(RegExp(r'/\d+(?=/)'), '/{id}');

  void _ensureSuccess(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw PaperlessApiException(
        'Paperless request failed (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
  }

  Future<http.Response> _get(Uri uri) async {
    final path = _safePath(uri);
    final stopwatch = Stopwatch()..start();
    PaperlessLog.info('GET $path started');
    try {
      final response = await _httpClient
          .get(uri, headers: _headers)
          .timeout(_requestTimeout);
      PaperlessLog.info(
        'GET $path status=${response.statusCode} '
        'durationMs=${stopwatch.elapsedMilliseconds}',
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw PaperlessApiException(
          'Paperless request failed (HTTP ${response.statusCode}).',
          statusCode: response.statusCode,
        );
      }
      return response;
    } on TimeoutException {
      PaperlessLog.error('GET $path timed out');
      throw const PaperlessApiException('Paperless request timed out.');
    } on http.ClientException {
      PaperlessLog.error('GET $path network failure');
      throw const PaperlessApiException(
        'Could not reach the Paperless server. Check the connection.',
      );
    }
  }

  Future<Uint8List> _getBytes(Uri uri) async {
    final path = _safePath(uri);
    final stopwatch = Stopwatch()..start();
    PaperlessLog.info('GET $path started');
    try {
      final response = await _httpClient
          .get(uri, headers: _headers)
          .timeout(_requestTimeout);
      PaperlessLog.info(
        'GET $path status=${response.statusCode} '
        'durationMs=${stopwatch.elapsedMilliseconds}',
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw PaperlessApiException(
          'Paperless request failed (HTTP ${response.statusCode}).',
          statusCode: response.statusCode,
        );
      }
      return response.bodyBytes;
    } on TimeoutException {
      PaperlessLog.error('GET $path timed out');
      throw const PaperlessApiException('Paperless request timed out.');
    } on http.ClientException {
      PaperlessLog.error('GET $path network failure');
      throw const PaperlessApiException(
        'Could not reach the Paperless server. Check the connection.',
      );
    }
  }

  Map<String, String> get _headers => {
    'Accept': 'application/json',
    'Authorization': 'Token $token',
  };

  Uri _validatedNextUri(Uri current, String value) {
    final advertised = current.resolve(value);
    final currentSegments = current.path
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList();
    final apiIndex = currentSegments.indexOf('api');
    if (apiIndex < 0 || apiIndex + 1 >= currentSegments.length) {
      throw const PaperlessApiException(
        'Paperless returned an invalid pagination endpoint.',
      );
    }
    final expectedCollection = currentSegments[apiIndex + 1];
    final nextSegments = advertised.path
        .split('/')
        .where((segment) => segment.isNotEmpty)
        .toList();
    final nextApiIndex = nextSegments.indexOf('api');
    if (nextApiIndex < 0 ||
        nextApiIndex + 1 >= nextSegments.length ||
        nextSegments[nextApiIndex + 1] != expectedCollection) {
      throw const PaperlessApiException(
        'Paperless returned a pagination URL outside the requested API collection.',
      );
    }

    // Reverse proxies sometimes emit an internal HTTP hostname or omit their
    // configured path prefix. Keep the validated collection path and query,
    // but always send the token back to the user-configured HTTPS origin.
    final apiRelativePath = nextSegments.skip(nextApiIndex + 1).join('/');
    final withTrailingSlash = advertised.path.endsWith('/')
        ? '$apiRelativePath/'
        : apiRelativePath;
    return _apiRoot
        .resolve(withTrailingSlash)
        .replace(query: advertised.query.isEmpty ? null : advertised.query);
  }

  Map<String, dynamic> _decodeJsonMap(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // Report a safe, generic API error below.
    }
    throw const PaperlessApiException('Paperless returned invalid JSON.');
  }

  void close() => _httpClient.close();
}
