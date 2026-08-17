# cmms_river (Flutter app)

Field reporting app for flood shelter infrastructure. Offline-first: reports
are drafted and queued locally (SQLite) and synced to the backend when
online.

## Setup

```bash
flutter pub get
flutter run
```

Targets Android and Windows (see `android/`, `windows/`).

## Backend connection

`lib/config/constants.dart` points at the API and pins its TLS certificate:

```dart
final apiBaseUrl = Platform.isAndroid ? 'https://10.0.2.2' : 'https://localhost';
const serverCertSha256 = '...';
```

- `10.0.2.2` is the Android emulator's alias for the host machine; point it
  at your real server for anything other than local emulator testing.
- The app refuses to connect to a server whose cert doesn't match
  `serverCertSha256` (certificate pinning, see `lib/core/pinned_http.dart`).
  Stand up `riverBackend` first (its README covers the TLS reverse-proxy
  requirement), then regenerate this fingerprint for your cert and update
  both constants.

## Structure

- `lib/data/local/` — SQLite (drift-less, raw `sqflite`) DAOs and schema
- `lib/services/` — HTTP clients + sync
- `lib/presentation/` — pages, widgets, cubits
- `lib/config/` — routing, theme, constants
- `DESIGN.md` — task list, roles/permissions, screen-by-screen spec (source of truth for product behavior)
