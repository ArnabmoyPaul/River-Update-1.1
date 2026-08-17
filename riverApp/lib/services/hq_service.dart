import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/constants.dart';
import '../data/models/hq_comment.dart';
import 'auth_client.dart';

/// HQ comments inbox: list + unread count, and mark-read on open. Always
/// the caller's own inbox — the server derives the owner from the access
/// token (see routes/hq_comments.js's `ownerFor`).
class HqService {
  HqService({http.Client? client, String? baseUrl})
      : _client = client ?? AuthClient(),
        _baseUrl = baseUrl ?? apiBaseUrl;

  final http.Client _client;
  final String _baseUrl;

  /// Comments on the current user's reports, newest first, with the
  /// server's unread count. Throws on network/server failure.
  Future<(List<HqComment>, int)> fetch() async {
    final uri = Uri.parse('$_baseUrl/api/hq-comments');
    final response =
        await _client.get(uri).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}');
    }
    final body = jsonDecode(response.body) as Map<String, Object?>;
    final comments = [
      for (final c in body['comments'] as List? ?? const [])
        HqComment.fromJson(c as Map<String, Object?>)
    ];
    return (comments, (body['unread'] as num?)?.toInt() ?? 0);
  }

  /// Unread count for the home badge; null when the server is unreachable
  /// (badge hides rather than lying with a stale number).
  Future<int?> unreadCount() async {
    try {
      final (_, unread) = await fetch();
      return unread;
    } on Exception {
      return null;
    }
  }

  Future<void> markAllRead() async {
    await _client.post(
      Uri.parse('$_baseUrl/api/hq-comments/mark-read'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(const {}),
    ).timeout(const Duration(seconds: 30));
  }

  /// Reply to a report as HQ — requires COMMENT_ADD (see report_detail_page).
  Future<bool> postComment(String reportUuid, String comment) async {
    final response = await _client
        .post(Uri.parse('$_baseUrl/api/hq-comments'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'report_uuid': reportUuid, 'comment': comment}))
        .timeout(const Duration(seconds: 30));
    return response.statusCode == 200;
  }

  /// The full comment thread on one report, oldest first — unlike [fetch],
  /// this also shows comments the caller posted themselves (those never
  /// land in their own inbox, since they don't own the report).
  Future<List<HqComment>> fetchForReport(String reportUuid) async {
    final uri = Uri.parse('$_baseUrl/api/hq-comments')
        .replace(queryParameters: {'report_uuid': reportUuid});
    final response =
        await _client.get(uri).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}');
    }
    final body = jsonDecode(response.body) as Map<String, Object?>;
    return [
      for (final c in body['comments'] as List? ?? const [])
        HqComment.fromJson(c as Map<String, Object?>)
    ];
  }
}
