import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../config/constants.dart';
import '../data/local/dao/photo_dao.dart';
import '../data/local/dao/report_dao.dart';
import '../data/local/dao/shelter_dao.dart';
import '../data/local/dao/task_dao.dart';
import '../data/models/report.dart';
import '../data/models/shelter.dart';
import '../data/models/task.dart';
import 'auth_client.dart';
import 'auth_service.dart';

/// Uploads queued reports as multipart POSTs matching the Node.js
/// /api/reports contract. Failures leave the report in the queue; the next
/// manual send or background sync retries it.
class SyncService {
  SyncService({http.Client? client, String? baseUrl})
      : _client = client ?? AuthClient(),
        _baseUrl = baseUrl ?? apiBaseUrl;

  final http.Client _client;
  final String _baseUrl;
  final _reports = ReportDao();
  final _photos = PhotoDao();

  /// Pulls master data (tasks from GET /api/tasks/all, shelters from
  /// GET /api/shelters) into sqflite. Local data is only replaced after a
  /// fully successful fetch+parse — a failed or empty payload wipes nothing.
  Future<bool> refreshTaskData() async {
    try {
      final response = await _client
          .get(Uri.parse('$_baseUrl/api/tasks/all'))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) return false;

      final majorTasks = <MajorTask>[];
      final subTasks = <SubTask>[];
      for (final m in jsonDecode(response.body) as List) {
        majorTasks.add(MajorTask.fromMap(m as Map<String, Object?>));
        for (final s in m['sub_tasks'] as List? ?? const []) {
          subTasks.add(SubTask.fromMap(s as Map<String, Object?>));
        }
      }
      if (majorTasks.isEmpty) return false; // never wipe local on empty payload

      final shelterResponse = await _client
          .get(Uri.parse('$_baseUrl/api/shelters'))
          .timeout(const Duration(seconds: 30));
      if (shelterResponse.statusCode != 200) return false;
      final shelters = [
        for (final s in jsonDecode(shelterResponse.body) as List)
          Shelter.fromMap(s as Map<String, Object?>)
      ];
      if (shelters.isEmpty) return false;

      await TaskDao().replaceAll(majorTasks, subTasks);
      await ShelterDao().replaceAll(shelters);
      return true;
    } on Exception {
      return false; // offline or bad payload — local data untouched
    }
  }

  /// Sends every pending report; returns how many succeeded.
  Future<int> syncPending() async {
    final pending = await _reports.getPending();
    var synced = 0;
    for (final report in pending) {
      if (await trySend(report)) synced++;
    }
    return synced;
  }

  Future<bool> trySend(Report report) async {
    try {
      final photos = await _photos.getByReport(report.uuid);
      final request =
          http.MultipartRequest('POST', Uri.parse('$_baseUrl/api/reports'))
            ..fields['report_uuid'] = report.uuid
            ..fields['user_id'] = report.userId
            ..fields['shelter_code'] = report.shelterCode
            ..fields['major_task_id'] = '${report.majorTaskId}'
            ..fields['comments'] = report.comments ?? ''
            ..fields['sub_task_ids'] = jsonEncode(report.subTaskIds)
            ..fields['device_info'] = Platform.operatingSystem
            // A hint only — the server forces FIELD/LAB by the caller's
            // role regardless (see resolveReportType in routes/reports.js).
            ..fields['report_type'] =
                AuthService.instance.roleCode == 'LAB_TECH' ? 'LAB' : 'FIELD';
      for (final (i, photo) in photos.indexed) {
        request.fields['caption_$i'] = photo.caption ?? '';
        request.files.add(await http.MultipartFile.fromPath(
            'photos', photo.localPath,
            filename: p.basename(photo.localPath)));
      }
      final response =
          await _client.send(request).timeout(const Duration(seconds: 60));
      if (response.statusCode != 200) return false;
      await _reports.markSynced(report.uuid);
      return true;
      // ponytail: a report whose photo file vanished retries forever; add a
      // skip-missing-files path if that ever happens in practice.
    } on Exception {
      return false; // offline or server error — stays queued
    }
  }
}
