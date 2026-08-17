import 'dart:io';

import 'package:crypto/crypto.dart';

import '../config/constants.dart';

/// Pins the backend's TLS certificate by SHA-256 of its DER bytes, so a
/// MITM presenting a different (even CA-valid) cert is rejected. Install
/// once via HttpOverrides.global — see main.dart and
/// services/background_sync.dart (the workmanager isolate needs its own).
class PinnedHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.badCertificateCallback = (cert, host, port) =>
        sha256.convert(cert.der).toString() == serverCertSha256;
    return client;
  }
}
