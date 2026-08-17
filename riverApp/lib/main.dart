import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:workmanager/workmanager.dart';

import 'app.dart';
import 'config/auth_routing.dart';
import 'config/routes.dart';
import 'core/pinned_http.dart';
import 'services/auth_client.dart';
import 'services/auth_service.dart';
import 'services/background_sync.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = PinnedHttpOverrides();
  AuthClient.globalOnSessionExpired = () => navigatorKey.currentState
      ?.pushNamedAndRemoveUntil(Routes.login, (route) => false);

  // sqflite has no native Windows/Linux implementation; route it through FFI.
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux)) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  // Background sync every ~15 min when online (Android WorkManager).
  if (!kIsWeb && Platform.isAndroid) {
    Workmanager().initialize(callbackDispatcher);
    Workmanager().registerPeriodicTask(
      'sync-reports',
      'syncReports',
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  }

  runApp(CmmsRiverApp(initialRoute: await _resolveInitialRoute()));
}

/// No tokens -> login. Has tokens -> always refresh once at cold start
/// (simpler than decoding the access JWT's exp client-side, and it's what
/// the token needs regardless of whether it still had a few minutes left).
/// Refresh failure means the session is actually dead -> login.
Future<String> _resolveInitialRoute() async {
  await AuthService.instance.load();
  if (!AuthService.instance.isLoggedIn) return Routes.login;
  if (!await AuthService.instance.refreshTokens()) {
    await AuthService.instance.logout();
    return Routes.login;
  }
  return postAuthRoute();
}
