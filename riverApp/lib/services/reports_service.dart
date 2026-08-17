import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/constants.dart';
import 'auth_client.dart';

/// Edit/delete for already-submitted reports — see routes/reports.js's
/// PUT/DELETE /api/reports/:uuid (permission-checked server-side by
/// REPORT_EDIT/DELETE_OWN vs _ANY; this service just calls the endpoint).
class ReportsService {
  ReportsService({http.Client? client, String? baseUrl})
      : _client = client ?? AuthClient(),
        _baseUrl = baseUrl ?? apiBaseUrl;

  final http.Client _client;
  final String _baseUrl;

  Future<bool> updateComments(String reportUuid, String comments) async {
    final response = await _client
        .put(Uri.parse('$_baseUrl/api/reports/$reportUuid'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'comments': comments}))
        .timeout(const Duration(seconds: 30));
    return response.statusCode == 200;
  }

  Future<bool> delete(String reportUuid) async {
    final response = await _client
        .delete(Uri.parse('$_baseUrl/api/reports/$reportUuid'))
        .timeout(const Duration(seconds: 30));
    return response.statusCode == 200;
  }
}
