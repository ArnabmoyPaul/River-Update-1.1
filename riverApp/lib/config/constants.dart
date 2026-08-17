import 'dart:io';

/// Node.js API root, behind the nginx TLS load balancer (port 443). 10.0.2.2
/// is the host machine's loopback as seen from the Android emulator; point
/// this at the real server for release builds.
final apiBaseUrl =
    Platform.isAndroid ? 'https://10.0.2.2' : 'https://localhost';

/// SHA-256 of the backend's TLS certificate (DER bytes) — see
/// lib/core/pinned_http.dart. Regenerate (openssl x509 -fingerprint -sha256)
/// if the cert is ever reissued.
const serverCertSha256 =
    'c74a1a4fbf57ee74de292924afcf2841a0d37e61b83a3f286aea1db379e928d5';
