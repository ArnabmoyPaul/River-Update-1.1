import 'package:flutter/material.dart';

import '../../config/routes.dart';
import '../../config/theme.dart';
import '../report_draft.dart';
import '../widgets/step_scaffold.dart';

class CommentsPage extends StatefulWidget {
  const CommentsPage({super.key});

  @override
  State<CommentsPage> createState() => _CommentsPageState();
}

class _CommentsPageState extends State<CommentsPage> {
  late final _controller =
      TextEditingController(text: ReportDraft.instance.comments);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return StepScaffold(
      title: 'Task Related Comments',
      onNext: () => Navigator.pushNamed(context, Routes.photos),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Task Related Comments', style: theme.textTheme.titleLarge),
            const SizedBox(height: 24),
            TextField(
              controller: _controller,
              onChanged: (v) => ReportDraft.instance.comments = v,
              maxLength: 250,
              minLines: 3,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              style: theme.textTheme.bodyLarge,
              decoration: InputDecoration(
                hintText: 'Write your comment…',
                hintStyle: theme.textTheme.bodyLarge!
                    .copyWith(color: AppColors.inkMuted48),
                // ponytail: mic is a placeholder; voice-to-text comes later.
                suffixIcon:
                    const Icon(Icons.mic_none, color: AppColors.primary),
                enabledBorder: const UnderlineInputBorder(
                    borderSide: BorderSide(color: AppColors.hairline)),
                focusedBorder: const UnderlineInputBorder(
                    borderSide:
                        BorderSide(color: AppColors.primaryFocus, width: 2)),
              ),
              buildCounter: (context,
                      {required currentLength,
                      required isFocused,
                      maxLength}) =>
                  Text(
                '$currentLength/$maxLength',
                style: theme.textTheme.bodySmall!.copyWith(
                  color: currentLength >= (maxLength ?? 0)
                      ? theme.colorScheme.error
                      : AppColors.inkMuted48,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
