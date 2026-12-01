class RemoteDocument {
  const RemoteDocument({
    required this.id,
    required this.title,
    this.created,
    this.createdDate,
    this.correspondent,
    this.documentType,
    this.tags = const [],
    this.originalFileName,
    this.content = '',
  });

  final int id;
  final String title;
  final DateTime? created;
  final DateTime? createdDate;
  final int? correspondent;
  final int? documentType;
  final List<int> tags;
  final String? originalFileName;
  final String content;

  factory RemoteDocument.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(Object? value) {
      if (value is! String || value.isEmpty) return null;
      return DateTime.tryParse(value);
    }

    return RemoteDocument(
      id: (json['id'] as num).toInt(),
      title: json['title'] as String? ?? 'Untitled document',
      created: parseDate(json['created']),
      createdDate: parseDate(json['created_date']),
      correspondent: (json['correspondent'] as num?)?.toInt(),
      documentType: (json['document_type'] as num?)?.toInt(),
      tags: (json['tags'] as List<dynamic>? ?? const [])
          .whereType<num>()
          .map((tag) => tag.toInt())
          .toList(growable: false),
      originalFileName: json['original_file_name'] as String?,
      content: json['content'] as String? ?? '',
    );
  }
}
