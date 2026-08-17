part of 'tasks_cubit.dart';

class TasksState {
  const TasksState({
    this.isLoading = true,
    this.error,
    this.majorTasks = const [],
    this.subTaskCounts = const {},
    this.selectedMajorTaskId,
    this.selectedSubTasks = const {},
  });

  final bool isLoading;
  final String? error;
  final List<MajorTask> majorTasks;

  /// majorTaskId → how many sub-tasks exist (absent = none). Majors with
  /// fewer than 2 can never satisfy the minimum and render disabled.
  final Map<int, int> subTaskCounts;

  final int? selectedMajorTaskId;

  /// majorTaskId → sub-tasks picked in the dialog. The major is
  /// single-select, so this holds at most one entry.
  final Map<int, List<SubTask>> selectedSubTasks;

  List<SubTask> get selectedForCurrent =>
      selectedSubTasks[selectedMajorTaskId] ?? const [];

  /// The >> gate: 1 major selected and at least 2 of its sub-tasks.
  bool get canProceed =>
      selectedMajorTaskId != null && selectedForCurrent.length >= 2;

  TasksState copyWith({
    bool? isLoading,
    String? error,
    List<MajorTask>? majorTasks,
    Map<int, int>? subTaskCounts,
    int? selectedMajorTaskId,
    Map<int, List<SubTask>>? selectedSubTasks,
  }) =>
      TasksState(
        isLoading: isLoading ?? this.isLoading,
        error: error ?? this.error,
        majorTasks: majorTasks ?? this.majorTasks,
        subTaskCounts: subTaskCounts ?? this.subTaskCounts,
        selectedMajorTaskId: selectedMajorTaskId ?? this.selectedMajorTaskId,
        selectedSubTasks: selectedSubTasks ?? this.selectedSubTasks,
      );
}
