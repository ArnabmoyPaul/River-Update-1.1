# CMMS River

A shelter maintenance tracking system for flood shelter infrastructure —
an offline-first Flutter field app backed by a role-based Node/Express +
MySQL API. Field staff log inspection reports (with photos) from shelter
sites with unreliable connectivity; the reports sync to a central feed that
HQ staff, supervisors, and stakeholders view with permission-scoped access.

## Key features

- **Offline-first field reporting** — reports, photos, and task checklists
  are drafted and queued in local SQLite, then synced to the server when
  connectivity returns. A dev seed of 268 tasks/sub-tasks lets the field
  workflow run before the API is reachable at all.
- **Role-based access control** — 5 roles (System Admin, HQ User, Field
  Supervisor, Lab Technician, Stakeholder) mapped to a 16-permission matrix
  enforced server-side per route, not just hidden in the UI.
- **JWT auth with refresh rotation** — short-lived access tokens, rotating
  refresh tokens, and reuse detection (replaying a rotated-away refresh
  token is rejected, not silently accepted).
- **TLS certificate pinning** — the app pins the backend's certificate by
  SHA-256, rejecting a MITM presenting even a CA-valid substitute cert.
- **Redis-backed rate limiting with graceful degradation** — per-route
  limits (stricter on login) shared across load-balanced instances via
  Redis; falls back to per-instance memory counters if Redis is down
  instead of failing requests.
- **Photo-backed inspection reports** — multipart upload, per-shelter feed,
  threaded HQ comments, resolve/flag workflow.
- **Production topology** — 3 clustered PM2 instances behind an nginx
  TLS 1.3 load balancer, with an audit-log middleware on every API call.

## Architecture

```
Flutter app (Android/Windows)
  │  HTTPS, pinned cert
  ▼
nginx (TLS 1.3 termination, load balancing)
  │
  ▼
Node/Express API × 3 (pm2 cluster)
  │                  │
  ▼                  ▼
MySQL 8              Redis (rate-limit counters, optional)
```

- **`riverApp/`** — Flutter client. Local SQLite cache/queue, HTTP services,
  role-aware UI. See [`riverApp/README.md`](riverApp/README.md).
- **`riverBackend/`** — Express API, JWT auth, RBAC middleware, MySQL schema.
  See [`riverBackend/README.md`](riverBackend/README.md).

## Tech stack

| Layer | Tech |
|---|---|
| Mobile client | Flutter, sqflite (offline cache), Cubit |
| API | Node.js, Express, JWT (`jsonwebtoken`), `bcryptjs`, `helmet` |
| Data | MySQL 8, Redis (rate-limit store) |
| Infra | nginx (TLS termination), PM2 (clustering) |
| Testing | Node's built-in `node:test`, a live-server smoke test script |

## Getting started

```bash
# backend
cd riverBackend
npm install
cp .env.example .env        # fill in DB_PASSWORD, JWT_SECRET
mysql -u root -p < schema.sql
npm start

# frontend (separate terminal)
cd riverApp
flutter pub get
flutter run
```

Full setup detail (including the TLS cert-pinning step needed for the app
to actually connect) is in each subproject's README.

## Design reference

[`riverApp/DESIGN.md`](riverApp/DESIGN.md) — task list, roles/permissions,
screen-by-screen spec — is the source of truth for product behavior.
