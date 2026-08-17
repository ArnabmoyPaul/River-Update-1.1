import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/local/dao/task_dao.dart';
import '../../data/models/task.dart';
import '../report_draft.dart';

part 'tasks_state.dart';

class TasksCubit extends Cubit<TasksState> {
  TasksCubit({TaskDao? dao})
      : _dao = dao ?? TaskDao(),
        super(const TasksState()) {
    _load();
  }

  final TaskDao _dao;

  Future<void> _load() async {
    try {
      final majors = await _dao.getAllMajorTasks();
      final counts = await _dao.getSubTaskCounts();

      // Restore a selection made earlier in this wizard run (back navigation).
      final draft = ReportDraft.instance;
      var selected = const <int, List<SubTask>>{};
      if (draft.majorTaskId != null) {
        final subs = await _dao.getSubTasksByMajor(draft.majorTaskId!);
        selected = {
          draft.majorTaskId!:
              subs.where((s) => draft.subTaskIds.contains(s.id)).toList(),
        };
      }
      emit(TasksState(
        isLoading: false,
        majorTasks: majors,
        subTaskCounts: counts,
        selectedMajorTaskId: draft.majorTaskId,
        selectedSubTasks: selected,
      ));
    } catch (e) {
      emit(TasksState(isLoading: false, error: '$e'));
    }
  }

  /// Sub-tasks of one major, for the selection dialog.
  Future<List<SubTask>> getSubTasks(int majorTaskId) =>
      _dao.getSubTasksByMajor(majorTaskId);

  /// Commit the dialog result; also switches the (single-select) major.
  void selectSubTasks(int majorTaskId, List<SubTask> subTasks) {
    emit(state.copyWith(
      selectedMajorTaskId: majorTaskId,
      selectedSubTasks: {majorTaskId: List.unmodifiable(subTasks)},
    ));
  }

  /// Chip X — may drop the selection below the 2-sub-task minimum, which
  /// disables >> until the user re-opens the dialog.
  void removeSubTask(int majorTaskId, int subTaskId) {
    final rest = state.selectedSubTasks[majorTaskId]
            ?.where((s) => s.id != subTaskId)
            .toList() ??
        const <SubTask>[];
    emit(state.copyWith(selectedSubTasks: {majorTaskId: rest}));
  }

  /// Persist into the cross-page draft; >> calls this before navigating
  /// to Comments.
  void saveToDraft() {
    ReportDraft.instance
      ..majorTaskId = state.selectedMajorTaskId
      ..subTaskIds.clear()
      ..subTaskIds.addAll(state.selectedForCurrent.map((s) => s.id));
  }
}
