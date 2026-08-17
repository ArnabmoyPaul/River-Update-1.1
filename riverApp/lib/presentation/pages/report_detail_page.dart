import 'package:flutter/material.dart';

import '../../config/constants.dart';
import '../../core/relative_time.dart';
import '../../data/models/feed_item.dart';
import '../../data/models/hq_comment.dart';
import '../../services/auth_service.dart';
import '../../services/hq_service.dart';
import '../../services/reports_service.dart';
import 'photo_gallery_page.dart';

const _feedGreen = Color(0xFF006400);

/// Full view of one feed report: everything the card shows, un-truncated,
/// with all photos full-width and captioned. Edit/delete and the HQ
/// comment composer are permission-gated (see AuthService.can).
class ReportDetailPage extends StatefulWidget {
  const ReportDetailPage({super.key, required this.item});

  final FeedItem item;

  @override
  State<ReportDetailPage> createState() => _ReportDetailPageState();
}

class _ReportDetailPageState extends State<ReportDetailPage> {
  late String? _comments = widget.item.comments;
  final _replyController = TextEditingController();
  bool _busy = false;
  bool _sendingReply = false;
  List<HqComment>? _hqComments; // null = loading

  @override
  void initState() {
    super.initState();
    _loadHqComments();
  }

  @override
  void dispose() {
    _replyController.dispose();
    super.dispose();
  }

  Future<void> _loadHqComments() async {
    try {
      final comments = await HqService().fetchForReport(widget.item.reportUuid);
      if (mounted) setState(() => _hqComments = comments);
    } on Exception {
      if (mounted) setState(() => _hqComments = const []);
    }
  }

  bool get _isOwner => widget.item.userId == AuthService.instance.userId;
  bool get _canEdit => AuthService.instance
      .can(_isOwner ? 'REPORT_EDIT_OWN' : 'REPORT_EDIT_ANY');
  bool get _canDelete => AuthService.instance
      .can(_isOwner ? 'REPORT_DELETE_OWN' : 'REPORT_DELETE_ANY');
  bool get _canComment => AuthService.instance.can('COMMENT_ADD');

  Future<void> _editComments() async {
    final controller = TextEditingController(text: _comments);
    final newValue = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit Comments'),
        content: TextField(controller: controller, maxLines: 4, autofocus: true),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('Save')),
        ],
      ),
    );
    if (newValue == null || !mounted) return;
    setState(() => _busy = true);
    final ok = await ReportsService()
        .updateComments(widget.item.reportUuid, newValue);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _comments = newValue;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok ? 'Comments updated.' : 'Update failed — try again.')));
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete report?'),
        content: const Text('This removes the report and its photos. This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
              child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    final ok = await ReportsService().delete(widget.item.reportUuid);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true); // tell the feed to refresh
      return;
    }
    setState(() => _busy = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Delete failed — try again.')));
  }

  Future<void> _sendReply() async {
    final comment = _replyController.text.trim();
    if (comment.isEmpty) return;
    setState(() => _sendingReply = true);
    final ok = await HqService().postComment(widget.item.reportUuid, comment);
    if (!mounted) return;
    setState(() => _sendingReply = false);
    if (ok) {
      _replyController.clear();
      _loadHqComments(); // so the poster sees their own comment immediately
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok ? 'Comment posted.' : 'Failed to post — try again.')));
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final name = item.userName ?? item.userId;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: const Color(0xFFF0F2F5),
      appBar: AppBar(
        backgroundColor: _feedGreen,
        foregroundColor: Colors.white,
        title: const Text('Report Details'),
        actions: [
          if (_busy)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white)),
            )
          else ...[
            if (_canEdit)
              IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: _editComments),
            if (_canDelete)
              IconButton(
                  icon: const Icon(Icons.delete_outline), onPressed: _delete),
          ],
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _Section(
            child: Row(children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: _feedGreen,
                child: name.isEmpty
                    ? const Icon(Icons.person, color: Colors.white)
                    : Text(name[0].toUpperCase(),
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                    Text(item.userId,
                        style: const TextStyle(color: Colors.grey)),
                    const SizedBox(height: 2),
                    Text(absoluteTime(item.uploadedAt),
                        style: const TextStyle(
                            fontSize: 12, color: Colors.grey)),
                  ],
                ),
              ),
            ]),
          ),
          _Section(
            title: 'Shelter',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Chip(
                    label: Text(item.shelterCode,
                        style: const TextStyle(color: Colors.white)),
                    backgroundColor: _feedGreen,
                    visualDensity: VisualDensity.compact,
                  ),
                ]),
                if (item.shelterName != null) Text(item.shelterName!),
                if (item.district != null)
                  Text('District: ${item.district}',
                      style:
                          const TextStyle(fontSize: 13, color: Colors.grey)),
                if (item.hasLocation)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(children: [
                      const Icon(Icons.location_on_outlined,
                          size: 16, color: _feedGreen),
                      const SizedBox(width: 4),
                      Text(
                          'X ${item.latitude!.toStringAsFixed(6)}  ·  '
                          'Y ${item.longitude!.toStringAsFixed(6)}',
                          style: const TextStyle(
                              fontSize: 12, color: Colors.grey)),
                    ]),
                  ),
              ],
            ),
          ),
          _Section(
            title: 'Task',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.majorTaskName,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final s in item.subTaskNames)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade200,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(s, style: const TextStyle(fontSize: 12)),
                      ),
                  ],
                ),
              ],
            ),
          ),
          _Section(
            title: 'Comments',
            child: (_comments?.isNotEmpty ?? false)
                ? Text(_comments!)
                : const Text('No comments',
                    style: TextStyle(
                        color: Colors.grey, fontStyle: FontStyle.italic)),
          ),
          if (item.photoUrls.isNotEmpty)
            _Section(
              title: 'Photos (${item.photoCount})',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, url) in item.photoUrls.indexed) ...[
                    if (i > 0) const SizedBox(height: 12),
                    GestureDetector(
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => PhotoGalleryPage(
                            urls: [
                              for (final u in item.photoUrls) '$apiBaseUrl$u'
                            ],
                            captions: item.photoCaptions,
                            initialIndex: i,
                          ),
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: AspectRatio(
                          aspectRatio: 16 / 9,
                          child: Image.network('$apiBaseUrl$url',
                              headers: AuthService.instance.authHeaders,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(
                                    color: Colors.grey.shade300,
                                    child: const Icon(Icons.broken_image,
                                        color: Colors.grey),
                                  )),
                        ),
                      ),
                    ),
                    if (item.captionAt(i).isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(item.captionAt(i),
                            style: text.bodySmall!
                                .copyWith(color: Colors.grey.shade700)),
                      ),
                  ],
                ],
              ),
            ),
          if (_hqComments == null)
            const _Section(
                title: 'HQ Comments',
                child: Center(child: CircularProgressIndicator()))
          else if (_hqComments!.isNotEmpty)
            _Section(
              title: 'HQ Comments',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (i, c) in _hqComments!.indexed) ...[
                    if (i > 0) const Divider(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: Text(c.commentedBy ?? 'HQ',
                              style: const TextStyle(fontWeight: FontWeight.bold)),
                        ),
                        Text(relativeTime(c.createdAt),
                            style: const TextStyle(fontSize: 12, color: Colors.grey)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(c.comment),
                  ],
                ],
              ),
            ),
          if (_canComment)
            _Section(
              title: 'Reply as HQ',
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _replyController,
                    minLines: 1,
                    maxLines: 3,
                    decoration: const InputDecoration(
                        hintText: 'Write a comment…', isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                _sendingReply
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : IconButton(
                        icon: const Icon(Icons.send, color: _feedGreen),
                        onPressed: _sendReply),
              ]),
            ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({this.title, required this.child});

  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 1,
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title != null) ...[
              Text(title!,
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey)),
              const SizedBox(height: 8),
            ],
            child,
          ],
        ),
      ),
    );
  }
}
