enum ReportStatus { draft, submitted, synced }

/// Enum ↔ TEXT via `.name`/`values.byName`; DateTime ↔ ISO-8601 TEXT.
class Report {
  const Report({
    required this.uuid,
    required this.userId,
    required this.shelterCode,
    required this.majorTaskId,
    this.subTaskIds = const [],
    this.comments,
    this.status = ReportStatus.draft,
    required this.createdAt,
    this.syncedAt,
  });

  final String uuid;
  final String userId;
  final String shelterCode;
  final int majorTaskId;

  /// Lives in the report_sub_tasks join table, not the reports row.
  final List<int> subTaskIds;
  final String? comments;
  final ReportStatus status;
  final DateTime createdAt;
  final DateTime? syncedAt;

  factory Report.fromMap(Map<String, Object?> m,
          {List<int> subTaskIds = const []}) =>
      Report(
        uuid: m['uuid'] as String,
        userId: m['user_id'] as String,
        shelterCode: m['shelter_code'] as String,
        majorTaskId: m['major_task_id'] as int,
        subTaskIds: subTaskIds,
        comments: m['comments'] as String?,
        status: ReportStatus.values.byName(m['status'] as String),
        createdAt: DateTime.parse(m['created_at'] as String),
        syncedAt: m['synced_at'] == null
            ? null
            : DateTime.parse(m['synced_at'] as String),
      );

  Map<String, Object?> toMap() => {
        'uuid': uuid,
        'user_id': userId,
        'shelter_code': shelterCode,
        'major_task_id': majorTaskId,
        'comments': comments,
        'status': status.name,
        'created_at': createdAt.toIso8601String(),
        'synced_at': syncedAt?.toIso8601String(),
      };
}
