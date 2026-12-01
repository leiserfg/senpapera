import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/local_document.dart';
import 'local_document_repository.dart';

class SqfliteLocalDocumentRepository implements LocalDocumentRepository {
  SqfliteLocalDocumentRepository({
    DatabaseFactory? databaseFactory,
    this.databasePathProvider,
  }) : _databaseFactory = databaseFactory ?? databaseFactorySqflitePlugin;

  static const _databaseName = 'senpapera.db';
  static const _databaseVersion = 6;

  final DatabaseFactory _databaseFactory;
  final Future<String> Function()? databasePathProvider;
  Database? _database;

  Future<void> close() async {
    final database = _database;
    _database = null;
    await database?.close();
  }

  Future<Database> get _db async {
    if (_database != null) return _database!;
    final pathProvider = databasePathProvider;
    final path = pathProvider == null
        ? p.join((await getApplicationDocumentsDirectory()).path, _databaseName)
        : await pathProvider();
    _database = await _databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: _databaseVersion,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE documents (
              id TEXT PRIMARY KEY,
              title TEXT NOT NULL,
              created_at TEXT NOT NULL,
              updated_at TEXT NOT NULL,
              remote_id INTEGER,
              remote_task_id TEXT,
              remote_server_url TEXT,
              pdf_uri TEXT,
              tags TEXT NOT NULL DEFAULT '[]',
              sync_state TEXT NOT NULL DEFAULT 'localOnly'
            )
          ''');
          await db.execute('''
            CREATE TABLE document_pages (
              id TEXT PRIMARY KEY,
              document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
              sort_order INTEGER NOT NULL,
              original_path TEXT NOT NULL,
              rotation_degrees INTEGER NOT NULL DEFAULT 0,
              edited_path TEXT,
              crop_rect TEXT,
              ocr_lines TEXT
            )
          ''');
          await db.execute(
            'CREATE INDEX document_pages_document_order '
            'ON document_pages(document_id, sort_order)',
          );
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await db.execute(
              'ALTER TABLE document_pages ADD COLUMN edited_path TEXT',
            );
          }
          if (oldVersion < 3) {
            await db.execute(
              'ALTER TABLE document_pages ADD COLUMN crop_rect TEXT',
            );
          }
          if (oldVersion < 4) {
            await db.execute('ALTER TABLE documents ADD COLUMN pdf_uri TEXT');
            await db.execute(
              'ALTER TABLE document_pages ADD COLUMN ocr_lines TEXT',
            );
          }
          if (oldVersion < 5) {
            await db.execute(
              "ALTER TABLE documents ADD COLUMN tags TEXT NOT NULL DEFAULT '[]'",
            );
          }
          if (oldVersion < 6) {
            await db.execute(
              'ALTER TABLE documents ADD COLUMN remote_task_id TEXT',
            );
            await db.execute(
              'ALTER TABLE documents ADD COLUMN remote_server_url TEXT',
            );
          }
        },
      ),
    );
    return _database!;
  }

  @override
  Future<List<LocalDocument>> listDocuments() async {
    final db = await _db;
    final rows = await db.rawQuery('''
      SELECT documents.*,
        (SELECT COUNT(*) FROM document_pages
         WHERE document_pages.document_id = documents.id) AS page_count,
        (SELECT original_path FROM document_pages
         WHERE document_pages.document_id = documents.id
         ORDER BY sort_order LIMIT 1) AS preview_path
      FROM documents
      ORDER BY updated_at DESC
    ''');
    final documents = rows.map(_documentFromRow).toList(growable: false);
    if (documents.isEmpty) return documents;

    final textByDocument = <String, List<String>>{};
    for (var start = 0; start < documents.length; start += 400) {
      final batch = documents.skip(start).take(400).toList(growable: false);
      final ids = batch.map((document) => document.id).toList();
      final pageRows = await db.query(
        'document_pages',
        columns: ['document_id', 'ocr_lines'],
        where:
            'document_id IN (${List<String>.filled(ids.length, '?').join(',')}) AND ocr_lines IS NOT NULL',
        whereArgs: ids,
        orderBy: 'document_id, sort_order',
      );
      for (final row in pageRows) {
        final pageText = _ocrText(row['ocr_lines']);
        if (pageText.isEmpty) continue;
        textByDocument
            .putIfAbsent(row['document_id']! as String, () => [])
            .add(pageText);
      }
    }

    return documents
        .map(
          (document) => LocalDocument(
            id: document.id,
            title: document.title,
            createdAt: document.createdAt,
            updatedAt: document.updatedAt,
            pageCount: document.pageCount,
            previewUri: document.previewUri,
            pdfUri: document.pdfUri,
            remoteId: document.remoteId,
            remoteTaskId: document.remoteTaskId,
            remoteServerUrl: document.remoteServerUrl,
            tags: document.tags,
            ocrText: textByDocument[document.id]?.join('\n') ?? '',
            syncState: document.syncState,
          ),
        )
        .toList(growable: false);
  }

  String _ocrText(Object? encodedLines) {
    if (encodedLines is! String || encodedLines.isEmpty) return '';
    try {
      final decoded = jsonDecode(encodedLines);
      if (decoded is! List) return '';
      return decoded
          .whereType<Map>()
          .map((line) => line['text'])
          .whereType<String>()
          .where((text) => text.isNotEmpty)
          .join('\n');
    } on FormatException {
      return '';
    }
  }

  @override
  Future<LocalDocumentDetail?> getDocument(String id) async {
    final db = await _db;
    final rows = await db.rawQuery(
      '''
      SELECT documents.*,
        (SELECT COUNT(*) FROM document_pages
         WHERE document_pages.document_id = documents.id) AS page_count,
        (SELECT original_path FROM document_pages
         WHERE document_pages.document_id = documents.id
         ORDER BY sort_order LIMIT 1) AS preview_path
      FROM documents WHERE id = ?
      ''',
      [id],
    );
    if (rows.isEmpty) return null;
    final pageRows = await db.query(
      'document_pages',
      where: 'document_id = ?',
      whereArgs: [id],
      orderBy: 'sort_order',
    );
    return LocalDocumentDetail(
      document: _documentFromRow(rows.single),
      pages: pageRows.map(_pageFromRow).toList(growable: false),
    );
  }

  @override
  Future<void> deleteDocument(String id) async {
    final db = await _db;
    await db.delete('documents', where: 'id = ?', whereArgs: [id]);
  }

  @override
  Future<List<LocalDocument>> listPendingSyncDocuments() async {
    final documents = await listDocuments();
    return documents
        .where(
          (document) =>
              document.syncState == 'localOnly' ||
              document.syncState == 'pendingUpdate' ||
              document.syncState == 'uploading',
        )
        .toList(growable: false);
  }

  @override
  Future<void> setRemoteTaskId(
    String id,
    String? taskId, {
    String? serverUrl,
  }) async {
    final db = await _db;
    await db.update(
      'documents',
      {
        'remote_task_id': taskId,
        'remote_server_url': taskId == null ? null : serverUrl,
        'sync_state': taskId == null ? 'localOnly' : 'uploading',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  @override
  Future<void> setRemoteDocumentId(
    String id,
    int remoteId,
    String serverUrl,
  ) async {
    final db = await _db;
    await db.update(
      'documents',
      {
        'remote_id': remoteId,
        'remote_task_id': null,
        'remote_server_url': serverUrl,
        'sync_state': 'pendingUpdate',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  @override
  Future<void> markDocumentSynced(String id) async {
    final db = await _db;
    await db.update(
      'documents',
      {
        'sync_state': 'synced',
        'remote_task_id': null,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  @override
  Future<void> createDocument({
    required String id,
    required String title,
    required List<String> pageIds,
    required List<String> originalPageUris,
  }) async {
    if (originalPageUris.isEmpty || pageIds.length != originalPageUris.length) {
      throw ArgumentError('Every stored original image must have a page id.');
    }
    final db = await _db;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.transaction((txn) async {
      await txn.insert('documents', {
        'id': id,
        'title': title,
        'created_at': now,
        'updated_at': now,
        'sync_state': 'localOnly',
      });
      for (var index = 0; index < originalPageUris.length; index++) {
        await txn.insert('document_pages', {
          'id': pageIds[index],
          'document_id': id,
          'sort_order': index,
          'original_path': originalPageUris[index],
          'rotation_degrees': 0,
        });
      }
    });
  }

  @override
  Future<void> updateTitle(String id, String title) async {
    final normalizedTitle = title.trim().isEmpty
        ? 'Untitled document'
        : title.trim();
    final db = await _db;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'documents',
        columns: ['title'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty || rows.single['title'] == normalizedTitle) return;
      await txn.update(
        'documents',
        {
          'title': normalizedTitle,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      await _markEdited(txn, id);
    });
  }

  @override
  Future<void> updateTags(String id, List<String> tags) async {
    final normalizedTags = tags
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toSet()
        .toList(growable: false);
    final db = await _db;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'documents',
        columns: ['tags'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      final currentTags = rows.isEmpty || rows.single['tags'] == null
          ? const <String>[]
          : List<String>.from(
              jsonDecode(rows.single['tags']! as String) as List,
            );
      if (rows.isEmpty || _sameStrings(currentTags, normalizedTags)) return;
      await txn.update(
        'documents',
        {
          'tags': jsonEncode(normalizedTags),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      await txn.rawUpdate(
        '''
        UPDATE documents
        SET sync_state = CASE WHEN remote_id IS NULL THEN 'localOnly' ELSE 'pendingUpdate' END
        WHERE id = ?
        ''',
        [id],
      );
    });
  }

  @override
  Future<void> updatePageRotation(String pageId, int rotationDegrees) async {
    final db = await _db;
    final normalized = ((rotationDegrees % 360) + 360) % 360;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'document_pages',
        columns: ['document_id'],
        where: 'id = ?',
        whereArgs: [pageId],
        limit: 1,
      );
      if (rows.isEmpty) return;
      await txn.update(
        'document_pages',
        {'rotation_degrees': normalized},
        where: 'id = ?',
        whereArgs: [pageId],
      );
      await _markEdited(txn, rows.single['document_id']! as String);
    });
  }

  @override
  Future<void> savePageEdit(
    String pageId,
    String editedUri,
    CropBounds cropBounds,
    int rotationDegrees,
  ) async {
    await _updatePageEdit(
      pageId,
      editedUri: editedUri,
      cropBounds: cropBounds,
      rotationDegrees: rotationDegrees,
    );
  }

  @override
  Future<void> resetPageEdit(String pageId) async {
    await _updatePageEdit(
      pageId,
      editedUri: null,
      cropBounds: null,
      rotationDegrees: 0,
    );
  }

  Future<void> _updatePageEdit(
    String pageId, {
    required String? editedUri,
    required CropBounds? cropBounds,
    required int rotationDegrees,
  }) async {
    final db = await _db;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'document_pages',
        columns: ['document_id'],
        where: 'id = ?',
        whereArgs: [pageId],
        limit: 1,
      );
      if (rows.isEmpty) return;
      await txn.update(
        'document_pages',
        {
          'edited_path': editedUri,
          'crop_rect': cropBounds == null
              ? null
              : jsonEncode(cropBounds.toJson()),
          'rotation_degrees': rotationDegrees,
        },
        where: 'id = ?',
        whereArgs: [pageId],
      );
      await _markEdited(txn, rows.single['document_id']! as String);
    });
  }

  @override
  Future<void> savePageOcr(String pageId, List<OcrTextLine> lines) async {
    final db = await _db;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'document_pages',
        columns: ['document_id'],
        where: 'id = ?',
        whereArgs: [pageId],
        limit: 1,
      );
      if (rows.isEmpty) return;
      await txn.update(
        'document_pages',
        {'ocr_lines': jsonEncode(lines.map((line) => line.toJson()).toList())},
        where: 'id = ?',
        whereArgs: [pageId],
      );
      await _markEdited(txn, rows.single['document_id']! as String);
    });
  }

  @override
  Future<void> setDocumentPdfUri(String documentId, String? pdfUri) async {
    final db = await _db;
    await db.update(
      'documents',
      {
        'pdf_uri': pdfUri,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [documentId],
    );
  }

  @override
  Future<void> updatePageStorageUris({
    required String pageId,
    required String originalUri,
    String? editedUri,
  }) async {
    final db = await _db;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'document_pages',
        columns: ['document_id'],
        where: 'id = ?',
        whereArgs: [pageId],
        limit: 1,
      );
      if (rows.isEmpty) return;
      await txn.update(
        'document_pages',
        {'original_path': originalUri, 'edited_path': editedUri},
        where: 'id = ?',
        whereArgs: [pageId],
      );
      await _markEdited(txn, rows.single['document_id']! as String);
    });
  }

  @override
  Future<void> reorderPages(String documentId, List<String> pageIds) async {
    final db = await _db;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'document_pages',
        columns: ['id'],
        where: 'document_id = ?',
        whereArgs: [documentId],
      );
      final existing = rows.map((row) => row['id']! as String).toSet();
      final requested = pageIds.toSet();
      if (existing.length != pageIds.length ||
          requested.length != pageIds.length ||
          !existing.containsAll(requested)) {
        throw ArgumentError(
          'The page order must contain each document page once.',
        );
      }
      for (var index = 0; index < pageIds.length; index++) {
        await txn.update(
          'document_pages',
          {'sort_order': -index - 1},
          where: 'id = ?',
          whereArgs: [pageIds[index]],
        );
      }
      for (var index = 0; index < pageIds.length; index++) {
        await txn.update(
          'document_pages',
          {'sort_order': index},
          where: 'id = ?',
          whereArgs: [pageIds[index]],
        );
      }
      await _markEdited(txn, documentId);
    });
  }

  bool _sameStrings(List<String> first, List<String> second) {
    if (first.length != second.length) return false;
    for (var index = 0; index < first.length; index++) {
      if (first[index] != second[index]) return false;
    }
    return true;
  }

  Future<void> _markEdited(Transaction txn, String documentId) async {
    await txn.rawUpdate(
      '''
      UPDATE documents
      SET updated_at = ?,
          sync_state = CASE WHEN remote_id IS NULL THEN 'localOnly' ELSE 'pendingUpdate' END,
      pdf_uri = NULL
      WHERE id = ?
      ''',
      [DateTime.now().toUtc().toIso8601String(), documentId],
    );
  }

  LocalDocument _documentFromRow(Map<String, Object?> row) => LocalDocument(
    id: row['id']! as String,
    title: row['title']! as String,
    createdAt: DateTime.parse(row['created_at']! as String),
    updatedAt: DateTime.parse(row['updated_at']! as String),
    pageCount: row['page_count']! as int,
    previewUri: row['preview_path'] as String?,
    pdfUri: row['pdf_uri'] as String?,
    remoteId: row['remote_id'] as int?,
    remoteTaskId: row['remote_task_id'] as String?,
    remoteServerUrl: row['remote_server_url'] as String?,
    tags: row['tags'] == null
        ? const []
        : List<String>.from(jsonDecode(row['tags']! as String) as List),
    ocrText: row['ocr_text'] as String? ?? '',
    syncState: row['sync_state']! as String,
  );

  LocalDocumentPage _pageFromRow(Map<String, Object?> row) => LocalDocumentPage(
    id: row['id']! as String,
    documentId: row['document_id']! as String,
    sortOrder: row['sort_order']! as int,
    originalUri: row['original_path']! as String,
    rotationDegrees: row['rotation_degrees']! as int,
    editedUri: row['edited_path'] as String?,
    cropBounds: row['crop_rect'] == null
        ? null
        : CropBounds.fromJson(
            jsonDecode(row['crop_rect']! as String) as Map<String, dynamic>,
          ),
    ocrLines: row['ocr_lines'] == null
        ? const []
        : (jsonDecode(row['ocr_lines']! as String) as List<dynamic>)
              .map(
                (line) => OcrTextLine.fromJson(
                  Map<String, dynamic>.from(line as Map),
                ),
              )
              .toList(growable: false),
  );
}
