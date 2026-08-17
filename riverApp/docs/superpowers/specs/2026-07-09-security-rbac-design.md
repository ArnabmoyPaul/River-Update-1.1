# CMMS RIVER — Security & RBAC Design

Date: 2026-07-09. Status: approved by user (three sections approved in conversation).
Scope: full "Phase 1" infrastructure locally (user's explicit choice) + the auth/RBAC
core the spec's title requires. Deployment target for now: the local Windows dev box;
everything is built so nothing is thrown away when a public server exists.

## 1. Current state

- Backend: Express 4 + mysql2 + multer, single Node process on port 3000, started by
  a Startup-folder vbs. No auth anywhere.
- App: Flutter, `currentUserId = 'mis.river'` hardcoded, plain HTTP to
  `http://10.0.2.2:3000`.
- DB is already auth-ready: `users(username, pin_hash bcrypt, role
  enum('field_engineer','supervisor','admin'), is_active, last_login)` with one row
  (mis.river, field_engineer). Nobody knows the PIN behind the existing hash.
- Neither repo is a git repository.

## 2. Approved role matrix

| Action                          | field_engineer | supervisor | admin |
|---------------------------------|:---:|:---:|:---:|
| Log in / view feed & filters    | yes | yes | yes |
| Submit reports + photos         | yes | yes | yes |
| See HQ comments on OWN reports  | yes | yes | yes |
| Post HQ comments (any report)   |  –  | yes | yes |
| View any user's reports/detail  |  –  | yes | yes |
| Create / deactivate users       |  –  |  –  | yes |
| Reset a user's PIN              |  –  |  –  | yes |
| Replace shelter / task lists    |  –  |  –  | yes |

Note: the feed already shows everyone's reports to everyone; that stays. "View any
user's" applies to user-scoped endpoints (HQ comments inbox).

## 3. Infrastructure topology

```
Flutter app (emulator)
  → https://10.0.2.2      nginx for Windows, port 443, TLS 1.3 only
                          port 80 → 301 redirect to https
    → upstream least_conn → 127.0.0.1:3001 / 3002 / 3003 (Node under PM2)
        → shared MySQL (cmms_river), shared uploads\, shared Redis (rate limits)
```

- **PM2**, fork mode, 3 apps from one `ecosystem.config.js` (`PORT=3001..3003`).
  Restarts crashes; graceful stop drains in-flight requests. Scaling to 10 is a
  one-number edit here plus upstream lines in nginx.conf.
- **Redis** (Windows build) stores rate-limit counters so all instances share one
  view. JWTs are stateless — any instance can serve any user.
- **nginx**: TLS 1.3 only; gzip for JSON; security headers (HSTS,
  X-Frame-Options DENY, X-Content-Type-Options nosniff, CSP `default-src 'none'` —
  it's a JSON API); per-IP rate zones; passive failover `max_fails=1
  fail_timeout=5s` (≈5 s recovery when an instance dies).
- **Startup**: replace `river-backend.vbs` with one Startup-folder script that
  brings up Redis, `pm2 resurrect`, and nginx at logon.

### Documented substitutions (spec items impossible on a local box)

1. **Let's Encrypt + OCSP stapling** require a public domain. Local substitute:
   mkcert local CA + cert. nginx.conf ships with the Let's Encrypt/OCSP lines
   present but commented for deploy day.
2. **CPU-based autoscale 3→10** requires an orchestrator; nginx cannot spawn
   processes. Substitute: fixed 3 instances, documented manual scale-up.
3. **Active health checks** are nginx Plus (paid). Substitute: passive failover
   as above.

## 4. Backend: login, RBAC, rate limiting

New deps: `jsonwebtoken`, `bcryptjs`, `express-rate-limit`, `rate-limit-redis`,
`redis`, `helmet`. New `.env` keys: `JWT_SECRET` (random 64 hex), `REDIS_URL`,
`JWT_TTL=30d`.

### Auth

- `POST /api/auth/login {username, pin}` → `is_active` check, bcrypt compare,
  update `last_login`, return `{token, user:{user_id, full_name, role}}`. JWT
  payload `{sub: username, uid, role, name}`, 30-day expiry. All failures return
  the same generic 401.
- `tools/set_pin.js <username> <pin>` CLI (re)sets a PIN — bootstraps mis.river
  (current hash's PIN unknown) and doubles as the admin reset tool. No UI.
- `GET /health` (no auth) for nginx/PM2.

### RBAC middleware

`requireAuth` (verify Bearer JWT → `req.user`, else 401) and
`requireRole(...roles)` (else 403). Applied:

- Everything under `/api` and `/uploads` requires auth except `/api/auth/login`
  and `/health`.
- `POST /api/reports`: `user_id` taken from the token, never from the form.
- HQ comments: field_engineer reads own only (user scoping from token, not query
  param); supervisor/admin may read any user's. **New** `POST /api/hq-comments`
  (supervisor/admin) — first real write path for HQ.
- `POST /api/users`, `PATCH /api/users/:id` (deactivate, role change): admin only.
- Shelter/task list replacement stays a server-side script (direct DB access);
  the read endpoints (`GET /api/shelters`, `/api/tasks/all`) are auth-only.

### Rate limiting (two layers)

Spec conflict resolved: 1.1 says 100 req/min per IP, 1.2 says 100 req/15 min —
we take 1.1 (100/15min would break normal use; one feed screen loads dozens of
photos).

- **nginx per-IP**: 100 r/min, burst 20; login location stricter.
- **Express per-user (Redis, shared across instances)**: general 1000/min;
  feed 30/min; report upload 10/hour; login 5 attempts/15 min per IP.
- `/uploads` (photo serving) exempt from the per-user JSON limiter — covered by
  the nginx IP zone.
- 429 responses carry `Retry-After`; the app surfaces "Too many requests".
- `helmet` on Express as a second header layer (covers direct-to-:3001 access).

## 5. Flutter app

- **Login page** (username + numeric PIN pad) whenever no valid token. First
  login needs network; afterwards offline works for the token's 30 days.
- **flutter_secure_storage** (new dep) holds the JWT + user info. Hardcoded
  `currentUserId` deleted; report creation, HQ inbox, everything reads the
  logged-in user.
- **HTTPS + pinning**: `apiBaseUrl = 'https://10.0.2.2'`. The mkcert cert's
  SHA-256 fingerprint is pinned via global `HttpOverrides` (covers http package,
  `Image.network`, and the workmanager isolate — set overrides in `main()` and in
  the background callback). Any other cert is refused. Regenerating the cert
  requires an app rebuild with the new fingerprint (documented trade-off).
- **Auth header everywhere**: thin wrapper client for SyncService/feed/HQ;
  `Image.network(headers:)` for photos.
- **401 anywhere** → clear storage, route to login; queued reports stay queued.
- **Role-aware UI**: report detail page shows a comment composer for
  supervisor/admin wired to `POST /api/hq-comments`. Nothing else changes shape.

## 6. Testing

- Flutter: `auth_service_test` (login stores token, wrong PIN fails, logout
  clears, 401 resets); sync/feed tests updated to assert the Authorization
  header. MockClient pattern as today.
- Backend: `node --test` units for JWT/role middleware; a curl smoke script
  through nginx: login → feed 200 → no token 401 → field engineer posting HQ
  comment 403 → 6th login attempt 429.
- Emulator end-to-end: set PIN via CLI, log in as mis.river, submit report,
  browse feed over HTTPS.

## 7. Deploy-day notes (kept in nginx.conf comments)

Real domain → uncomment Let's Encrypt cert paths + OCSP stapling; keep TLS 1.3
only; swap the pinned fingerprint in the app (or drop pinning for public CA);
move Redis/MySQL off localhost binds as needed; raise instance count in
ecosystem.config.js and the upstream block together.
