/// One HQ comment on this user's report, as served by GET /api/hq-comments.
class HqComment {
  const HqComment({
    required this.comment,
    this.commentedBy,
    required this.createdAt,
    required this.isRead,
    required this.shelterCode,
    required this.majorTaskName,
  });

  factory HqComment.fromJson(Map<String, Object?> json) => HqComment(
        comment: json['comment'] as String? ?? '',
        commentedBy: json['commented_by'] as String?,
        createdAt: DateTime.tryParse('${json['created_at']}') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        isRead: json['is_read'] == 1 || json['is_read'] == true,
        shelterCode: json['shelter_code'] as String? ?? '',
        majorTaskName: json['major_task_name'] as String? ?? 'Unknown task',
      );

  final String comment;
  final String? commentedBy;
  final DateTime createdAt;
  final bool isRead;
  final String shelterCode;
  final String majorTaskName;
}
