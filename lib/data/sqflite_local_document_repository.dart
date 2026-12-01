import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/local_document.dart';
import 'local_document_repository.dart';

class SqfliteLocalDocumentRepository implements LocalDocumentRepository {
  SqfliteLocalDocumentRepository();

  static const _databaseName = 'senpapera.db';
  static const _databaseVersion = 1;

  Database? _database;

  Future<Database> get _db async {
    if (_database != null) return _database!;
    final directory = await getApplicationDocumentsDirectory();
    final path = p.join(directory.path, _databaseName);
    _database = await openDatabase(
      path,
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
              sync_state TEXT NOT NULL DEFAULT 'localOnly'
            )
          ''');
        await db.execute('''
            CREATE TABLE document_pages (
              id TEXT PRIMARY KEY,
              document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
              sort_order INTEGER NOT NULL,
              original_path TEXT NOT NULL,
              rotation_degrees INTEGER NOT NULL DEFAULT 0
            )
          ''');
        await db.execute(
          'CREATE INDEX document_pages_document_order '
          'ON document_pages(document_id, sort_order)',
        );
      },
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
    return rows.map(_documentFromRow).toList(growable: false);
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
  Future<void> createDocument({
    required String id,
    required String title,
    required List<String> originalPagePaths,
  }) async {
    if (originalPagePaths.isEmpty) {
      throw ArgumentError.value(originalPagePaths, 'originalPagePaths');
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
      for (var index = 0; index < originalPagePaths.length; index++) {
        await txn.insert('document_pages', {
          'id': const Uuid().v4(),
          'document_id': id,
          'sort_order': index,
          'original_path': originalPagePaths[index],
          'rotation_degrees': 0,
        });
      }
    });
  }

  @override
  Future<void> updateTitle(String id, String title) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.update(
        'documents',
        {
          'title': title.trim().isEmpty ? 'Untitled document' : title.trim(),
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      await _markEdited(txn, id);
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
      if (existing.length != pageIds.length || !existing.containsAll(pageIds)) {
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

  Future<void> _markEdited(Transaction txn, String documentId) async {
    await txn.rawUpdate(
      '''
      UPDATE documents
      SET updated_at = ?,
          sync_state = CASE WHEN remote_id IS NULL THEN 'localOnly' ELSE 'pendingUpdate' END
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
    previewPath: row['preview_path'] as String?,
    remoteId: row['remote_id'] as int?,
    syncState: row['sync_state']! as String,
  );

  LocalDocumentPage _pageFromRow(Map<String, Object?> row) => LocalDocumentPage(
    id: row['id']! as String,
    documentId: row['document_id']! as String,
    sortOrder: row['sort_order']! as int,
    originalPath: row['original_path']! as String,
    rotationDegrees: row['rotation_degrees']! as int,
  );
}
