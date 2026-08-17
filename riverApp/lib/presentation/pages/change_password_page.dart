import 'package:flutter/material.dart';

import '../../config/auth_routing.dart';
import '../../config/theme.dart';
import '../../services/auth_service.dart';

/// Forced gate when AuthService.instance.forcePasswordChange is true (new
/// admin-created accounts, or after an admin resets a password). No back
/// button — there's nowhere to go until this is done.
class ChangePasswordPage extends StatefulWidget {
  const ChangePasswordPage({super.key});

  @override
  State<ChangePasswordPage> createState() => _ChangePasswordPageState();
}

class _ChangePasswordPageState extends State<ChangePasswordPage> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_current.text.isEmpty || _next.text.isEmpty) {
      setState(() => _error = 'Fill in all fields.');
      return;
    }
    if (_next.text.length < 8) {
      setState(() => _error = 'New password must be at least 8 characters.');
      return;
    }
    if (_next.text != _confirm.text) {
      setState(() => _error = 'New passwords do not match.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    final ok =
        await AuthService.instance.changePassword(_current.text, _next.text);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _submitting = false;
        _error = 'Current password is incorrect.';
      });
      return;
    }
    Navigator.of(context)
        .pushNamedAndRemoveUntil(postAuthRoute(), (route) => false);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: AppColors.parchment,
      appBar: AppBar(
        title: const Text('Change Password'),
        automaticallyImplyLeading: false,
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('You must set a new password before continuing.',
                      style: text.bodyLarge, textAlign: TextAlign.center),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _current,
                    obscureText: true,
                    decoration: pillInputDecoration(hint: 'Current password'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _next,
                    obscureText: true,
                    decoration: pillInputDecoration(hint: 'New password'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _confirm,
                    obscureText: true,
                    onSubmitted: (_) => _submit(),
                    decoration:
                        pillInputDecoration(hint: 'Confirm new password'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!,
                        style: text.bodyMedium!.copyWith(color: Colors.red.shade700)),
                  ],
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _submitting ? null : _submit,
                    child: _submitting
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Text('Update Password'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
