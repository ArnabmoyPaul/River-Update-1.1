import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../config/routes.dart';
import '../../config/theme.dart';
import '../../data/models/task.dart';
import '../cubit/tasks_cubit.dart';
import '../widgets/step_scaffold.dart';

/// Spec'd green for this screen's chrome (deliberately differs from the
/// app's black global nav).
const _green = Color(0xFF006400);

class TasksPage extends StatelessWidget {
  const TasksPage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => TasksCubit(),
      child: const _TasksView(),
    );
  }
}

class _TasksView extends StatelessWidget {
  const _TasksView();

  Future<void> _pickSubTasks(BuildContext context, MajorTask task) async {
    final cubit = context.read<TasksCubit>();
    final subTasks = await cubit.getSubTasks(task.id);
    if (!context.mounted || subTasks.isEmpty) return;

    final alreadyPicked = task.id == cubit.state.selectedMajorTaskId
        ? {for (final s in cubit.state.selectedForCurrent) s.id}
        : const <int>{};
    final picked = await showDialog<List<SubTask>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SubTaskDialog(
        title: task.taskName,
        subTasks: subTasks,
        initiallySelected: alreadyPicked,
      ),
    );
    if (picked == null) return; // CANCEL
    cubit.selectSubTasks(task.id, picked);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return BlocBuilder<TasksCubit, TasksState>(
      builder: (context, state) {
        return StepScaffold(
          title: 'Major & Sub Tasks',
          appBarColor: _green,
          onNext: state.canProceed
              ? () {
                  context.read<TasksCubit>().saveToDraft();
                  Navigator.pushNamed(context, Routes.comments);
                }
              : null,
          body: Builder(builder: (context) {
            if (state.isLoading) {
              return const Center(child: CircularProgressIndicator());
            }
            if (state.error != null) {
              return Center(
                  child: Text('Failed to load tasks: ${state.error}',
                      style: text.bodyLarge));
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 8),
                  child: Text('Select major - tasks or activities in progress',
                      style: text.titleLarge),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: state.majorTasks.length,
                    itemBuilder: (context, i) =>
                        _majorTaskCard(context, state, state.majorTasks[i]),
                  ),
                ),
              ],
            );
          }),
        );
      },
    );
  }

  Widget _majorTaskCard(
      BuildContext context, TasksState state, MajorTask task) {
    final text = Theme.of(context).textTheme;
    final isSelected = task.id == state.selectedMajorTaskId;
    final subCount = state.subTaskCounts[task.id] ?? 0;
    // Strict rule: a report needs 2+ sub-tasks, so majors that can never
    // reach 2 are dead entries until the master data gives them sub-tasks.
    final selectable = subCount >= 2;
    final picked = isSelected ? state.selectedForCurrent : const <SubTask>[];

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
            color: isSelected ? _green : AppColors.hairline,
            width: isSelected ? 2 : 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            enabled: selectable,
            leading: Icon(
              isSelected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              color: !selectable
                  ? AppColors.dividerSoft
                  : isSelected
                      ? _green
                      : AppColors.inkMuted48,
            ),
            title: Text(task.taskName, style: text.bodyLarge),
            subtitle: selectable
                ? null
                : Text('No sub-tasks defined', style: text.bodySmall),
            onTap: selectable ? () => _pickSubTasks(context, task) : null,
          ),
          if (isSelected)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final s in picked)
                        InputChip(
                          label: Text(s.subTaskName,
                              overflow: TextOverflow.ellipsis),
                          labelStyle: text.bodyMedium,
                          onDeleted: () => context
                              .read<TasksCubit>()
                              .removeSubTask(task.id, s.id),
                        ),
                    ],
                  ),
                  if (picked.length < 2)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text('Select at least 2 sub-tasks',
                          style:
                              text.bodyMedium!.copyWith(color: Colors.red)),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SubTaskDialog extends StatefulWidget {
  const _SubTaskDialog({
    required this.title,
    required this.subTasks,
    required this.initiallySelected,
  });

  final String title;
  final List<SubTask> subTasks;
  final Set<int> initiallySelected;

  @override
  State<_SubTaskDialog> createState() => _SubTaskDialogState();
}

class _SubTaskDialogState extends State<_SubTaskDialog> {
  late final Set<int> _checked = {...widget.initiallySelected};

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: _green,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Text(
              widget.title,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w600),
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final s in widget.subTasks)
                  CheckboxListTile(
                    value: _checked.contains(s.id),
                    onChanged: (v) => setState(
                        () => v! ? _checked.add(s.id) : _checked.remove(s.id)),
                    title: Text(s.subTaskName, style: text.bodyLarge),
                    subtitle: s.requiresComment
                        ? const Text('Details required in Comments',
                            style:
                                TextStyle(color: Colors.orange, fontSize: 12))
                        : null,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: _green,
                    dense: true,
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
            child: Row(
              children: [
                Text('${_checked.length} selected', style: text.bodyMedium),
                const Spacer(),
                if (_checked.length < 2)
                  Flexible(
                    child: Text('Select at least 2 sub-tasks',
                        style: text.bodyMedium!.copyWith(color: Colors.red)),
                  ),
              ],
            ),
          ),
          OverflowBar(
            alignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('CANCEL'),
              ),
              TextButton(
                onPressed: _checked.length < 2
                    ? null
                    : () => Navigator.pop(
                        context,
                        widget.subTasks
                            .where((s) => _checked.contains(s.id))
                            .toList()),
                child: const Text('OK'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
