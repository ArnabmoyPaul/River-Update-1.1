# river-backend

Node/Express + MySQL API for the CMMS River Flutter app.

## Requirements

- Node.js >= 20.6 (uses `--env-file`, no `dotenv` dependency)
- MySQL 8.0
- Redis — optional. Rate limiting uses it to share counters across pm2
  instances; if it's unreachable at boot the server falls back to
  per-instance memory counters and keeps running.

## Setup

```bash
npm install
cp .env.example .env                     # fill in DB_PASSWORD and JWT_SECRET
mysql -u root -p < schema.sql             # creates the DB + task/report tables
node --env-file=.env tools/migrate_phase2.js   # creates roles/users/shelters/auth tables, seeds an admin account
node --env-file=.env tools/import_shelters.js  # populates the shelters table (tools/shelters_raw.txt)
npm start
```

The server listens on `PORT` (default 3000) and health-checks at `GET /health`.

All three setup scripts are idempotent (`IF NOT EXISTS` / `INSERT IGNORE`) —
safe to re-run. This exact sequence was verified end-to-end against a fresh,
empty database.

`migrate_phase2.js` prints the generated `admin.river` password to the
console on its first run only — it also writes it to a local, gitignored
`SECRETS.md`, since the console output scrolls away. Record it immediately;
it's a one-time password (`force_password_change` is set), so nothing in the
database recovers it after login.

## Connecting the Flutter app

The app talks to this API over HTTPS and pins the server's TLS certificate
by SHA-256 (`lib/core/pinned_http.dart` / `serverCertSha256` in
`lib/config/constants.dart` in the frontend repo). Plain local `npm start`
serves HTTP, so for the app to connect you need a TLS-terminating reverse
proxy in front (nginx + a local cert, e.g. via `mkcert`) and the app's
`serverCertSha256` updated to match:

```bash
openssl x509 -in <your-cert>.pem -noout -fingerprint -sha256
```

For production, `ecosystem.config.js` runs 3 pm2 instances behind nginx
(`least_conn`) — see the comments in that file.

## Database schema

16 tables across four areas. Everything is `IF NOT EXISTS`/idempotent —
built up by `schema.sql` (task/report tables) + `tools/migrate_phase2.js`
(identity/audit tables), see Setup above.

| Area | Tables |
|---|---|
| Identity & access | `users`, `roles`, `permissions`, `role_permissions`, `user_groups`, `user_shelter_assignments`, `refresh_tokens` |
| Shelters & tasks | `shelters`, `major_tasks`, `sub_tasks` |
| Reports & photos | `reports`, `report_sub_tasks`, `report_photos`, `hq_comments` |
| Audit & security | `login_audit_log`, `api_audit_log` |

Key relationships: `reports.user_id` → the submitting user's username (not a
numeric FK — reports must survive a deleted account); `report_photos` and
`report_sub_tasks` cascade-delete with their `reports` row; `users.role_id`
→ `roles`, and `role_permissions` is the many-to-many join that RBAC checks
run against at login (permissions are baked into the JWT, not re-queried per
request).

### Roles & permissions

| Permission | SYS_ADMIN | HQ_USER | FIELD_SUPERVISOR | LAB_TECH | STAKEHOLDER |
|---|:---:|:---:|:---:|:---:|:---:|
| REPORT_CREATE | ✓ | | ✓ | ✓ | |
| REPORT_EDIT_OWN | ✓ | | ✓ | ✓ | |
| REPORT_EDIT_ANY | ✓ | | | | |
| REPORT_DELETE_OWN | ✓ | | ✓ | ✓ | |
| REPORT_DELETE_ANY | ✓ | | | | |
| REPORT_VIEW_ALL | ✓ | ✓ | | | ✓ |
| REPORT_VIEW_ASSIGNED | | | ✓ | ✓ | |
| COMMENT_ADD | ✓ | ✓ | | | |
| COMMENT_EDIT_OWN | ✓ | ✓ | | | |
| COMMENT_DELETE_ANY | ✓ | | | | |
| USER_MANAGE | ✓ | | | | |
| ROLE_MANAGE | ✓ | | | | |
| SHELTER_MANAGE | ✓ | | | | |
| FEED_VIEW | ✓ | ✓ | ✓ | ✓ | ✓ |
| EXPORT_DATA | ✓ | ✓ | | | ✓ |
| SYSTEM_CONFIG | ✓ | | | | |

Enforced server-side in `middleware/auth.js` (`requirePermission`/`hasPerm`),
not just hidden in the UI — permissions ride inside the signed JWT access
token, refreshed at most every 15 minutes.

## API reference

Every route below requires `Authorization: Bearer <access_token>` except the
five under **Auth**. Report edit/delete are ownership-aware: a caller with
only the `_OWN` permission can act on their own report; `_ANY` is required
for someone else's.

| Method | Path | Permission | Notes |
|---|---|---|---|
| POST | `/api/auth/login` | — | `{username, password, device_id?}` → access + refresh token pair |
| POST | `/api/auth/refresh` | — | Rotates the refresh token; reuse of an already-rotated token revokes all sessions |
| POST | `/api/auth/logout` | — | Revokes one refresh token |
| POST | `/api/auth/logout-all` | auth | Revokes every session for the caller |
| POST | `/api/auth/verify-pin` | auth | App lock-screen PIN, issues a short-lived PIN token |
| POST | `/api/auth/change-password` | auth | Revokes other sessions, keeps the caller's own |
| GET | `/api/auth/me` | auth | Current user profile + permissions |
| GET | `/api/feed` | FEED_VIEW | Paginated report feed |
| GET | `/api/feed/districts` | FEED_VIEW | Distinct districts for the feed filter |
| GET | `/api/shelters` | auth | Shelter picker list |
| GET | `/api/major-tasks` | auth | Task master data |
| GET | `/api/sub-tasks/:majorTaskId` | auth | Sub-tasks for one major task |
| GET | `/api/tasks/all` | auth | Full task/sub-task tree |
| POST | `/api/reports` | REPORT_CREATE | Multipart; creates or overwrites by `report_uuid` (sync-safe resend) |
| PUT | `/api/reports/:uuid` | REPORT_EDIT_OWN/ANY | Text fields only — re-POST to change photos |
| DELETE | `/api/reports/:uuid` | REPORT_DELETE_OWN/ANY | Cascades sub-tasks/photos, best-effort unlinks files |
| GET | `/api/hq-comments` | auth | Caller's inbox, or `?report_uuid=` for one thread |
| POST | `/api/hq-comments/mark-read` | auth | Marks the caller's inbox read |
| POST | `/api/hq-comments` | COMMENT_ADD | Reply on a report's thread |
| GET | `/api/users` | USER_MANAGE | User list (admin screen) |
| POST | `/api/users` | USER_MANAGE | Create account (forces password change) |
| PATCH | `/api/users/:username` | USER_MANAGE | Activate/deactivate, reset password/PIN, change role |
| GET/POST/DELETE | `/api/users/:username/shelters` | USER_MANAGE | Shelter assignment backing `REPORT_VIEW_ASSIGNED` scoping |
| GET | `/health` | — | Liveness check, no auth |

## Tests

```bash
node --env-file=.env --test
```

(33 tests, hits the real DB configured in `.env` — no mocking layer.)

`tools/smoke.sh` runs a live end-to-end check (login, refresh, rate limits)
against a running HTTPS instance: `bash tools/smoke.sh <password>`.

## Project layout

- `server.js` — app entry point, middleware wiring
- `db.js` — MySQL pool (config via env vars only)
- `routes/` — one file per resource (`auth`, `feed`, `reports`, `shelters`, `tasks`, `users`, `hq_comments`)
- `middleware/` — auth (JWT), rate limiting, API audit log
- `tools/` — setup/maintenance scripts: `migrate_phase2.js` (identity/audit
  tables + seed data — despite the name, this is required setup, not an
  optional migration), `import_shelters.js`, `gen_tasks.js` (regenerates
  `schema.sql`'s task tables from the source spreadsheet — don't hand-edit
  the generated section), `set_pin.js`
- `schema.sql` — task/report tables, generated by `gen_tasks.js`, re-runnable
