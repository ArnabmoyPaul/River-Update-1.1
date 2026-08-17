import 'package:flutter/material.dart';

import '../../config/theme.dart';
import '../../core/relative_time.dart';
import '../../data/models/hq_comment.dart';
import '../../services/hq_service.dart';

/// Inbox of HQ comments on this user's reports. Opening it marks all as
/// read, which zeroes the home-page badge.
class HqCommentsPage extends StatefulWidget {
  const HqCommentsPage({super.key});

  @override
  State<HqCommentsPage> createState() => _HqCommentsPageState();
}

class _HqCommentsPageState extends State<HqCommentsPage> {
  final _hq = HqService();
  List<HqComment>? _comments; // null = loading
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _comments = null;
      _failed = false;
    });
    try {
      final (comments, unread) = await _hq.fetch();
      if (unread > 0) await _hq.markAllRead();
      if (!mounted) return;
      setState(() => _comments = comments);
    } on Exception {
      if (!mounted) return;
      setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: AppColors.parchment,
      appBar: AppBar(title: const Text('Comments from HQ')),
      body: _failed
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.cloud_off_outlined,
                      size: 48, color: AppColors.inkMuted48),
                  const SizedBox(height: 12),
                  Text('Can\'t reach the server',
                      style: text.bodyLarge!
                          .copyWith(color: AppColors.inkMuted48)),
                  const SizedBox(height: 8),
                  TextButton(onPressed: _load, child: const Text('Retry')),
                ],
              ),
            )
          : _comments == null
              ? const Center(child: CircularProgressIndicator())
              : _comments!.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.mark_chat_read_outlined,
                              size: 48, color: AppColors.inkMuted48),
                          const SizedBox(height: 12),
                          Text('No comments from HQ yet',
                              style: text.bodyLarge!
                                  .copyWith(color: AppColors.inkMuted48)),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(17),
                        children: [
                          for (final c in _comments!) _CommentCard(comment: c),
                        ],
                      ),
                    ),
    );
  }
}

class _CommentCard extends StatelessWidget {
  const _CommentCard({required this.comment});

  final HqComment comment;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 17),
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: AppColors.canvas,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
            color: comment.isRead ? AppColors.hairline : AppColors.primary),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (!comment.isRead)
                Container(
                  width: 8,
                  height: 8,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: const BoxDecoration(
                    color: AppColors.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              Expanded(
                child: Text(comment.commentedBy ?? 'HQ',
                    style: text.titleMedium),
              ),
              Text(relativeTime(comment.createdAt), style: text.bodySmall),
            ],
          ),
          const SizedBox(height: 8),
          Text(comment.comment, style: text.bodyMedium),
          const SizedBox(height: 8),
          Text('${comment.shelterCode} · ${comment.majorTaskName}',
              style: text.bodySmall!.copyWith(color: AppColors.inkMuted48)),
        ],
      ),
    );
  }
}
