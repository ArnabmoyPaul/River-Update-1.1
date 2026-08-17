import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';

import '../../config/routes.dart';
import '../../config/theme.dart';
import '../../services/auth_service.dart';

/// Shown whenever AuthService.instance.pinLockActive is true (cold start,
/// or resumed from background after the lock timeout — see app.dart).
/// Tries biometrics first, falls back to the 4-6 digit PIN either way.
class LockPage extends StatefulWidget {
  const LockPage({super.key});

  @override
  State<LockPage> createState() => _LockPageState();
}

class _LockPageState extends State<LockPage> {
  final _localAuth = LocalAuthentication();
  final _pin = TextEditingController();
  bool _checkingBiometrics = true;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tryBiometric();
  }

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _tryBiometric() async {
    try {
      if (await _localAuth.isDeviceSupported()) {
        final ok = await _localAuth.authenticate(
          localizedReason: 'Unlock CMMS RIVER',
          persistAcrossBackgrounding: true,
        );
        if (ok) {
          AuthService.instance.markUnlockedByBiometrics();
          _goHome();
          return;
        }
      }
    } on Exception {
      // No biometrics available/enrolled/cancelled — fall through to PIN.
    }
    if (mounted) setState(() => _checkingBiometrics = false);
  }

  void _goHome() {
    if (!mounted) return;
    Navigator.of(context)
        .pushNamedAndRemoveUntil(Routes.home, (route) => false);
  }

  Future<void> _submitPin() async {
    final pin = _pin.text.trim();
    if (pin.isEmpty) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    final ok = await AuthService.instance.verifyPin(pin);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _submitting = false;
        _error = 'Incorrect PIN.';
        _pin.clear();
      });
      return;
    }
    _goHome();
  }

  Future<void> _logout() async {
    await AuthService.instance.logout();
    if (mounted) {
      Navigator.of(context)
          .pushNamedAndRemoveUntil(Routes.login, (route) => false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: AppColors.parchment,
      body: SafeArea(
        child: Center(
          child: _checkingBiometrics
              ? const CircularProgressIndicator()
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Icon(Icons.lock_outline,
                            size: 48, color: AppColors.primary),
                        const SizedBox(height: 16),
                        Text('Enter your PIN',
                            style: text.titleLarge, textAlign: TextAlign.center),
                        Text(
                          'Welcome back, ${AuthService.instance.fullName ?? ''}',
                          style: text.bodyMedium!
                              .copyWith(color: AppColors.inkMuted48),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 24),
                        TextField(
                          controller: _pin,
                          obscureText: true,
                          keyboardType: TextInputType.number,
                          maxLength: 6,
                          textAlign: TextAlign.center,
                          onSubmitted: (_) => _submitPin(),
                          decoration:
                              pillInputDecoration(hint: 'PIN').copyWith(counterText: ''),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 8),
                          Text(_error!,
                              style: text.bodyMedium!
                                  .copyWith(color: Colors.red.shade700),
                              textAlign: TextAlign.center),
                        ],
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _submitting ? null : _submitPin,
                          child: _submitting
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white))
                              : const Text('Unlock'),
                        ),
                        const SizedBox(height: 12),
                        TextButton(onPressed: _logout, child: const Text('Log out')),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
