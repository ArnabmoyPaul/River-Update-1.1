import 'package:flutter/material.dart';

import '../../config/theme.dart';
import '../../data/local/dao/photo_dao.dart';
import '../../data/local/dao/report_dao.dart';
import '../../data/local/dao/task_dao.dart';
import '../../data/models/report.dart';
import '../../services/sync_service.dart';
import '../widgets/step_scaffold.dart';

class SyncPage extends StatefulWidget {
  const SyncPage({super.key});

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  final _reportDao = ReportDao();
  final _photoDao = PhotoDao();
  final _sync = SyncService();

  List<Report> _pending = const [];
  Map<int, String> _taskNames = const {};
  Map<String, int> _photoCounts = const {};
  final Set<String> _sending = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final pending = await _reportDao.getPending();
    final tasks = await TaskDao().getAllMajorTasks();
    final counts = <String, int>{
      for (final r in pending)
        r.uuid: (await _photoDao.getByReport(r.uuid)).length,
    };
    if (!mounted) return;
    setState(() {
      _pending = pending;
      _taskNames = {for (final t in tasks) t.id: t.taskName};
      _photoCounts = counts;
    });
  }

  Future<void> _send(Report report) async {
    setState(() => _sending.add(report.uuid));
    final ok = await _sync.trySend(report);
    if (!mounted) return;
    setState(() => _sending.remove(report.uuid));
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Sync failed — report stays queued. Check connection and retry.')));
    }
    await _load();
  }

  Future<void> _sendAll() async {
    final total = _pending.length;
    setState(() => _sending.addAll(_pending.map((r) => r.uuid)));
    final synced = await _sync.syncPending();
    if (!mounted) return;
    _sending.clear();
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Synced $synced of $total reports.')));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return StepScaffold(
      title: 'Send Reports to Server',
      floatingActionButton: _pending.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: _sending.isEmpty ? _sendAll : null,
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: const StadiumBorder(),
              icon: const Icon(Icons.cloud_upload_outlined),
              label: const Text('Send All'),
            ),
      body: _pending.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.inbox_outlined,
                      size: 48, color: AppColors.inkMuted48),
                  const SizedBox(height: 12),
                  Text('No pending reports',
                      style:
                          text.bodyLarge!.copyWith(color: AppColors.inkMuted48)),
                ],
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(17),
              children: [
                for (final report in _pending)
                  _ReportCard(
                    report: report,
                    taskName:
                        _taskNames[report.majorTaskId] ?? 'Unknown task',
                    photoCount: _photoCounts[report.uuid] ?? 0,
                    sending: _sending.contains(report.uuid),
                    onSend: () => _send(report),
                  ),
              ],
            ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({
    required this.report,
    required this.taskName,
    required this.photoCount,
    required this.sending,
    required this.onSend,
  });

  final Report report;
  final String taskName;
  final int photoCount;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final comment = report.comments ?? '';
    final preview =
        comment.length > 30 ? '${comment.substring(0, 30)}…' : comment;
    return Container(
      margin: const EdgeInsets.only(bottom: 17),
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: AppColors.canvas,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(report.shelterCode, style: text.titleMedium)),
              Text(
                MaterialLocalizations.of(context)
                    .formatShortDate(report.createdAt),
                style: text.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(taskName, style: text.bodyMedium),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.photo_camera_outlined,
                  size: 16, color: AppColors.inkMuted48),
              const SizedBox(width: 4),
              Text('$photoCount', style: text.bodySmall),
              const SizedBox(width: 12),
              Expanded(
                child: Text(preview,
                    overflow: TextOverflow.ellipsis,
                    style:
                        text.bodySmall!.copyWith(color: AppColors.inkMuted48)),
              ),
              sending
                  ? const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : FilledButton(onPressed: onSend, child: const Text('Send')),
            ],
          ),
        ],
      ),
    );
  }
}
