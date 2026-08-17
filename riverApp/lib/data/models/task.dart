class MajorTask {
  const MajorTask({
    required this.id,
    required this.taskName,
    this.taskCode,
    this.displayOrder = 0,
  });

  final int id;
  final String taskName;
  final String? taskCode;
  final int displayOrder;

  factory MajorTask.fromMap(Map<String, Object?> m) => MajorTask(
        id: m['id'] as int,
        taskName: m['task_name'] as String,
        taskCode: m['task_code'] as String?,
        displayOrder: m['display_order'] as int,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'task_name': taskName,
        'task_code': taskCode,
        'display_order': displayOrder,
      };
}

class SubTask {
  const SubTask({
    required this.id,
    required this.majorTaskId,
    required this.subTaskName,
    this.subTaskCode,
    this.displayOrder = 0,
    this.requiresComment = false,
  });

  final int id;
  final int majorTaskId;
  final String subTaskName;
  final String? subTaskCode;
  final int displayOrder;

  /// Selecting this sub-task obliges the user to explain in Comments.
  final bool requiresComment;

  factory SubTask.fromMap(Map<String, Object?> m) => SubTask(
        id: m['id'] as int,
        majorTaskId: m['major_task_id'] as int,
        subTaskName: m['sub_task_name'] as String,
        subTaskCode: m['sub_task_code'] as String?,
        displayOrder: m['display_order'] as int,
        requiresComment: (m['requires_comment'] as int? ?? 0) != 0,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'major_task_id': majorTaskId,
        'sub_task_name': subTaskName,
        'sub_task_code': subTaskCode,
        'display_order': displayOrder,
        'requires_comment': requiresComment ? 1 : 0,
      };
}
