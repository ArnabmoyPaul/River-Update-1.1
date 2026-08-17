import 'package:flutter/material.dart';

import '../../../config/theme.dart';
import '../../../data/local/dao/shelter_dao.dart';
import '../../../services/admin_service.dart';

/// SYS_ADMIN screen (USER_MANAGE): list/create/deactivate users, reset
/// password/PIN, change role, assign shelters. Reached from HomePage's
/// "Manage Users" item, which is itself gated on can('USER_MANAGE') — the
/// server re-checks every call regardless (see routes/users.js).
class UserManagementPage extends StatefulWidget {
  const UserManagementPage({super.key});

  @override
  State<UserManagementPage> createState() => _UserManagementPageState();
}

class _UserManagementPageState extends State<UserManagementPage> {
  final _admin = AdminService();
  late Future<List<AdminUser>> _users = _admin.listUsers();

  void _reload() => setState(() => _users = _admin.listUsers());

  Future<void> _openActions(AdminUser user) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _UserActionsSheet(admin: _admin, user: user),
    );
    _reload();
  }

  Future<void> _create() async {
    final created = await showDialog<bool>(
      context: context,
      builder: (_) => _CreateUserDialog(admin: _admin),
    );
    if (created == true) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.parchment,
      appBar: AppBar(title: const Text('Manage Users')),
      floatingActionButton: FloatingActionButton(
        onPressed: _create,
        child: const Icon(Icons.person_add_alt),
      ),
      body: FutureBuilder<List<AdminUser>>(
        future: _users,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('Failed to load users — pull to retry.'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final users = snapshot.data!;
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: users.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final user = users[i];
                return ListTile(
                  leading: CircleAvatar(
                    backgroundColor:
                        user.isActive ? AppColors.primary : AppColors.inkMuted48,
                    child: Text(user.fullName.isEmpty
                        ? '?'
                        : user.fullName[0].toUpperCase()),
                  ),
                  title: Text(user.fullName),
                  subtitle: Text('${user.username} · ${user.roleCode}'
                      '${user.isActive ? '' : ' · deactivated'}'),
                  trailing: user.forcePasswordChange
                      ? const Icon(Icons.hourglass_empty, size: 18, color: AppColors.inkMuted48)
                      : null,
                  onTap: () => _openActions(user),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _CreateUserDialog extends StatefulWidget {
  const _CreateUserDialog({required this.admin});
  final AdminService admin;

  @override
  State<_CreateUserDialog> createState() => _CreateUserDialogState();
}

class _CreateUserDialogState extends State<_CreateUserDialog> {
  final _username = TextEditingController();
  final _fullName = TextEditingController();
  final _password = TextEditingController();
  final _pin = TextEditingController();
  String _role = kRoleCodes.first;
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _username.dispose();
    _fullName.dispose();
    _password.dispose();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_username.text.trim().isEmpty ||
        _fullName.text.trim().isEmpty ||
        _password.text.length < 8) {
      setState(() => _error = 'Username, full name, and an 8+ char password are required.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final ok = await widget.admin.createUser(
      username: _username.text.trim(),
      fullName: _fullName.text.trim(),
      roleCode: _role,
      password: _password.text,
      pin: _pin.text.trim(),
    );
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _submitting = false;
        _error = 'Failed — username may already be taken.';
      });
      return;
    }
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New User'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
                controller: _username,
                decoration: const InputDecoration(labelText: 'Username')),
            TextField(
                controller: _fullName,
                decoration: const InputDecoration(labelText: 'Full name')),
            DropdownButtonFormField<String>(
              initialValue: _role,
              decoration: const InputDecoration(labelText: 'Role'),
              items: [
                for (final r in kRoleCodes) DropdownMenuItem(value: r, child: Text(r))
              ],
              onChanged: (v) => setState(() => _role = v!),
            ),
            TextField(
                controller: _password,
                obscureText: true,
                decoration: const InputDecoration(
                    labelText: 'Initial password (8+ chars)')),
            TextField(
                controller: _pin,
                keyboardType: TextInputType.number,
                maxLength: 6,
                decoration: const InputDecoration(labelText: 'PIN (optional)')),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(_error!, style: TextStyle(color: Colors.red.shade700)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Create'),
        ),
      ],
    );
  }
}

class _UserActionsSheet extends StatefulWidget {
  const _UserActionsSheet({required this.admin, required this.user});
  final AdminService admin;
  final AdminUser user;

  @override
  State<_UserActionsSheet> createState() => _UserActionsSheetState();
}

class _UserActionsSheetState extends State<_UserActionsSheet> {
  bool _busy = false;

  Future<void> _run(Future<bool> Function() action, String successMessage) async {
    setState(() => _busy = true);
    final ok = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ok ? successMessage : 'Failed — try again.')));
    if (ok) Navigator.pop(context);
  }

  Future<void> _toggleActive() => _run(
      () => widget.admin.setActive(widget.user.username, !widget.user.isActive),
      widget.user.isActive ? 'User deactivated.' : 'User reactivated.');

  Future<void> _promptAndRun({
    required String title,
    required String label,
    required Future<bool> Function(String value) action,
    required String successMessage,
    bool numeric = false,
  }) async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: !numeric,
          keyboardType: numeric ? TextInputType.number : TextInputType.text,
          decoration: InputDecoration(labelText: label),
        ),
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
    if (value == null || value.isEmpty || !mounted) return;
    await _run(() => action(value), successMessage);
  }

  Future<void> _changeRole() async {
    final role = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Change role'),
        children: [
          for (final r in kRoleCodes)
            SimpleDialogOption(
                onPressed: () => Navigator.pop(context, r), child: Text(r)),
        ],
      ),
    );
    if (role == null || !mounted) return;
    await _run(() => widget.admin.changeRole(widget.user.username, role),
        'Role updated.');
  }

  Future<void> _assignShelters() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _ShelterAssignmentSheet(
          admin: widget.admin, username: widget.user.username),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    return SafeArea(
      child: _busy
          ? const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()))
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(user.fullName,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text('${user.username} · ${user.roleCode}'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(user.isActive ? Icons.block : Icons.check_circle_outline),
                  title: Text(user.isActive ? 'Deactivate' : 'Reactivate'),
                  onTap: _toggleActive,
                ),
                ListTile(
                  leading: const Icon(Icons.password_outlined),
                  title: const Text('Reset password'),
                  onTap: () => _promptAndRun(
                    title: 'Reset password',
                    label: 'New password (8+ chars)',
                    action: (v) => widget.admin.resetPassword(user.username, v),
                    successMessage: 'Password reset.',
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.pin_outlined),
                  title: const Text('Reset PIN'),
                  onTap: () => _promptAndRun(
                    title: 'Reset PIN',
                    label: 'New 4-6 digit PIN',
                    numeric: true,
                    action: (v) => widget.admin.resetPin(user.username, v),
                    successMessage: 'PIN reset.',
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.swap_horiz),
                  title: const Text('Change role'),
                  onTap: _changeRole,
                ),
                ListTile(
                  leading: const Icon(Icons.map_outlined),
                  title: const Text('Assign shelters'),
                  onTap: _assignShelters,
                ),
              ],
            ),
    );
  }
}

class _ShelterAssignmentSheet extends StatefulWidget {
  const _ShelterAssignmentSheet({required this.admin, required this.username});
  final AdminService admin;
  final String username;

  @override
  State<_ShelterAssignmentSheet> createState() => _ShelterAssignmentSheetState();
}

class _ShelterAssignmentSheetState extends State<_ShelterAssignmentSheet> {
  final _dao = ShelterDao();
  List<String> _assigned = [];
  String _query = '';
  var _results = const <(String, String?)>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final assigned = await widget.admin.listShelters(widget.username);
    if (!mounted) return;
    setState(() {
      _assigned = assigned;
      _loading = false;
    });
    _search('');
  }

  Future<void> _search(String query) async {
    _query = query;
    final results = await _dao.search(query);
    if (!mounted || query != _query) return;
    setState(() => _results = [for (final s in results) (s.shelterCode, s.shelterName)]);
  }

  Future<void> _add(String code) async {
    final ok = await widget.admin.assignShelters(widget.username, [code]);
    if (ok && mounted) setState(() => _assigned = [..._assigned, code]);
  }

  Future<void> _remove(String code) async {
    final ok = await widget.admin.unassignShelter(widget.username, code);
    if (ok && mounted) setState(() => _assigned = _assigned.where((c) => c != code).toList());
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(17),
                    child: TextField(
                      autofocus: true,
                      decoration: pillInputDecoration(
                          hint: 'Search shelter code',
                          prefixIcon: const Icon(Icons.search, size: 20)),
                      onChanged: _search,
                    ),
                  ),
                  if (_assigned.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 17),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final code in _assigned)
                            InputChip(
                                label: Text(code), onDeleted: () => _remove(code)),
                        ],
                      ),
                    ),
                  const Divider(),
                  Expanded(
                    child: ListView.builder(
                      itemCount: _results.length,
                      itemBuilder: (context, i) {
                        final (code, name) = _results[i];
                        final already = _assigned.contains(code);
                        return ListTile(
                          title: Text(code),
                          subtitle: name == null ? null : Text(name),
                          trailing: already
                              ? const Icon(Icons.check, color: AppColors.primary)
                              : const Icon(Icons.add),
                          onTap: already ? null : () => _add(code),
                        );
                      },
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
