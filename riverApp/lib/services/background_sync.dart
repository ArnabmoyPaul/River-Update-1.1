import 'dart:io';

import 'package:workmanager/workmanager.dart';

import '../core/pinned_http.dart';
import 'auth_service.dart';
import 'sync_service.dart';

/// Runs in a background isolate every ~15 minutes (Android WorkManager). A
/// fresh isolate has none of main()'s setup, so cert pinning and the auth
/// session both need to be (re)established here.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    HttpOverrides.global = PinnedHttpOverrides();
    await AuthService.instance.load();
    if (!AuthService.instance.isLoggedIn) return true; // nothing to sync
    await SyncService().syncPending();
    return true; // failed reports stay queued; next run retries
  });
}
