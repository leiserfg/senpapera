import 'package:flutter_test/flutter_test.dart';
import 'package:senpapera/data/local_document_repository.dart';
import 'package:senpapera/main.dart';
import 'package:senpapera/models/local_document.dart';
import 'package:senpapera/services/scan_service.dart';

void main() {
  testWidgets('shows an offline local-documents screen', (tester) async {
    await tester.pumpWidget(
      SenpaperaApp(
        repository: _MemoryDocumentRepository(),
        scanService: _NoopScanService(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Senpapera'), findsOneWidget);
    expect(find.text('Offline ready'), findsOneWidget);
    expect(find.text('No local documents yet'), findsOneWidget);
    expect(find.text('Scan document'), findsOneWidget);
  });
}

class _NoopScanService implements ScanService {
  @override
  Future<String?> scanAndImport() async => null;
}

class _MemoryDocumentRepository implements LocalDocumentRepository {
  @override
  Future<List<LocalDocument>> listDocuments() async => const [];

  @override
  Future<LocalDocumentDetail?> getDocument(String id) async => null;

  @override
  Future<void> createDocument({
    required String id,
    required String title,
    required List<String> originalPagePaths,
  }) async {}

  @override
  Future<void> updateTitle(String id, String title) async {}

  @override
  Future<void> updatePageRotation(String pageId, int rotationDegrees) async {}

  @override
  Future<void> reorderPages(String documentId, List<String> pageIds) async {}
}
