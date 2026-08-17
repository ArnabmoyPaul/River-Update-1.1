import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/constants.dart';
import 'auth_client.dart';

/// The 5 fixed system roles (see tools/migrate_phase2.js ROLES) — a stable
/// enum on the backend, so a hardcoded list here beats a network round trip
/// just to populate a dropdown.
const kRoleCodes = [
  'SYS_ADMIN',
  'HQ_USER',
  'FIELD_SUPERVISOR',
  'LAB_TECH',
  'STAKEHOLDER',
];

class AdminUser {
  const AdminUser({
    required this.username,
    required this.fullName,
    required this.roleCode,
    required this.isActive,
    required this.forcePasswordChange,
  });

  factory AdminUser.fromJson(Map<String, Object?> json) => AdminUser(
        username: json['username'] as String,
        fullName: json['full_name'] as String,
        roleCode: json['role_code'] as String,
        isActive: json['is_active'] == 1 || json['is_active'] == true,
        forcePasswordChange: json['force_password_change'] == 1 ||
            json['force_password_change'] == true,
      );

  final String username;
  final String fullName;
  final String roleCode;
  final bool isActive;
  final bool forcePasswordChange;
}

/// User + shelter-assignment management — SYS_ADMIN only (USER_MANAGE).
/// See routes/users.js.
class AdminService {
  AdminService({http.Client? client, String? baseUrl})
      : _client = client ?? AuthClient(),
        _baseUrl = baseUrl ?? apiBaseUrl;

  final http.Client _client;
  final String _baseUrl;

  Future<List<AdminUser>> listUsers() async {
    final response = await _client
        .get(Uri.parse('$_baseUrl/api/users'))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}');
    }
    return [
      for (final u in jsonDecode(response.body) as List)
        AdminUser.fromJson(u as Map<String, Object?>)
    ];
  }

  Future<bool> createUser({
    required String username,
    required String fullName,
    required String roleCode,
    required String password,
    String? pin,
  }) async {
    final response = await _client
        .post(Uri.parse('$_baseUrl/api/users'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'username': username,
              'full_name': fullName,
              'role_code': roleCode,
              'password': password,
              if (pin != null && pin.isNotEmpty) 'pin': pin,
            }))
        .timeout(const Duration(seconds: 30));
    return response.statusCode == 200;
  }

  Future<bool> setActive(String username, bool active) =>
      _patch(username, {'is_active': active});
  Future<bool> resetPassword(String username, String password) =>
      _patch(username, {'password': password});
  Future<bool> resetPin(String username, String pin) =>
      _patch(username, {'pin': pin});
  Future<bool> changeRole(String username, String roleCode) =>
      _patch(username, {'role_code': roleCode});

  Future<bool> _patch(String username, Map<String, Object?> body) async {
    final response = await _client
        .patch(Uri.parse('$_baseUrl/api/users/$username'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body))
        .timeout(const Duration(seconds: 30));
    return response.statusCode == 200;
  }

  Future<List<String>> listShelters(String username) async {
    final response = await _client
        .get(Uri.parse('$_baseUrl/api/users/$username/shelters'))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}');
    }
    return [for (final s in jsonDecode(response.body) as List) '$s'];
  }

  Future<bool> assignShelters(String username, List<String> shelterCodes) async {
    final response = await _client
        .post(Uri.parse('$_baseUrl/api/users/$username/shelters'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'shelter_codes': shelterCodes}))
        .timeout(const Duration(seconds: 30));
    return response.statusCode == 200;
  }

  Future<bool> unassignShelter(String username, String shelterCode) async {
    final response = await _client
        .delete(Uri.parse('$_baseUrl/api/users/$username/shelters/$shelterCode'))
        .timeout(const Duration(seconds: 30));
    return response.statusCode == 200;
  }
}
