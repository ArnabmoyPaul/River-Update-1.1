# CMMS RIVER — Phase 2: Authentication System (Design)

Date: 2026-07-12
Status: approved sections 1–3 in conversation; this doc is the written record.
Supersedes: the auth/login/RBAC portions of `2026-07-09-security-rbac-design.md`
(Phase 1). Phase 1 infrastructure (nginx TLS 1.3 LB, Redis rate limiting, PM2
×3, cert pinning fingerprint) is unchanged and stays in service.

## Scope decisions (user-confirmed)

- **Full Phase 2 as written** — replace conflicting Phase 1 auth: 5-role
  model, username+password login (PIN demoted to app unlock), 15-min access +
  7-day rotating refresh tokens, audit logs, lockout, device tracking.
- **Build now** (matrix gaps): report edit/delete endpoints,
  assigned-shelters enforcement, lab-test report type.
- **Defer**: export endpoint (permission `EXPORT_DATA` seeded, nothing to
  gate), forgot-password (route returns 501), geo-ip `location` (NULL
  locally), `SYSTEM_CONFIG` (seeded, unused).
- **App serves all 5 roles** with permission-driven adaptive UI.

## 1. Database schema, migration & seeds

New tables, DDL exactly as the Phase 2 spec: `roles`, `user_groups`,
`permissions`, `role_permissions`, `refresh_tokens`, `login_audit_log`,
`api_audit_log`. Plus:

- `user_shelter_assignments(id, user_id FK users, shelter_code, assigned_by
  FK users, created_at, UNIQUE(user_id, shelter_code))` — backs
  `REPORT_VIEW_ASSIGNED`.
- `reports.report_type ENUM('FIELD','LAB') NOT NULL DEFAULT 'FIELD'`.

`users` is migrated **in place** (report history is keyed by username):

1. ALTER: add `email`, `phone`, `password_hash`, `role_id`, `group_id`,
   `failed_login_attempts`, `locked_until`, `last_login_at`,
   `last_login_ip`, `password_changed_at`, `force_password_change`,
   `device_id`, `fcm_token`, `is_verified`, `created_by`, `created_at`,
   `updated_at` + FKs and indexes per spec. `pin_hash` kept (app unlock).
2. Backfill `role_id`: `field_engineer`→FIELD_SUPERVISOR,
   `supervisor`→HQ_USER, `admin`→SYS_ADMIN.
3. Drop old `role` enum and `last_login`.

Seeds (idempotent):

- 5 roles + descriptions verbatim from spec.
- 16 permissions + `role_permissions` rows exactly per the matrix table.
- One `user_groups` row per type: D&SC, FUNDER, FIELD_USER, HQ, ADMIN.
- `admin.river` (SYS_ADMIN, ADMIN group): initial password generated and
  printed once by the migration tool, `force_password_change=TRUE`.
- `mis.river` → FIELD_SUPERVISOR, FIELD_USER group, initial password
  (force-change), keeps PIN 1234, **assigned all existing shelters** so the
  app keeps working when assigned-filtering turns on.

Mechanics: single idempotent `tools/migrate_phase2.js` (node + mysql2, no
framework), safe to re-run.

## 2. Backend — tokens, endpoints, enforcement

### Tokens

| Token | Form | TTL | Payload / storage |
|---|---|---|---|
| Access | JWT | 15 min | `{sub: username, user_id, username, role_code, permissions[], typ:'access'}` (`sub`=username keeps existing routes working) |
| Refresh | UUID (opaque) | 7 days | SHA-256 hash in `refresh_tokens` + device_id + ip; rotated on every /refresh |
| PIN | JWT | 8 h | `typ:'pin'`; gates the app lock screen client-side only |

- `/refresh` rotation: revoke presented token, issue new access+refresh pair.
- **Reuse detection**: presenting an already-revoked refresh token revokes
  ALL of that user's refresh tokens (theft signal).
- `requireAuth` rejects any JWT whose `typ !== 'access'` — a PIN token is
  never an API credential.

### Endpoints (`/api/auth/*`)

| Route | Behavior |
|---|---|
| POST /login | username+password (bcrypt rounds 12). Failure increments `failed_login_attempts`; 5th failure sets `locked_until = now+15min` + ACCOUNT_LOCKED audit. Wrong anything → generic 401. Locked + correct password → 423 `account locked`. Success resets counter, records last_login_at/ip + device_id, returns access+refresh+profile+permissions. |
| POST /refresh | rotate as above; TOKEN_REFRESH audit |
| POST /logout | revoke presented refresh token; LOGOUT audit |
| POST /logout-all | revoke all user's refresh tokens |
| POST /verify-pin | requires valid access token; bcrypt PIN check → 8 h PIN token |
| POST /change-password | verify current, set new (rounds 12), clear `force_password_change`, PASSWORD_CHANGE audit, revoke all refresh tokens except current session's |
| POST /forgot-password | 501 not implemented (spec: future) |
| GET /me | fresh profile + permissions from DB |

### Audit

- `login_audit_log`: row per auth action (enum per spec). `location` NULL
  locally; geo-ip is deploy-day.
- `api_audit_log` middleware: logs **all non-GET requests + everything under
  /api/auth**; fire-and-forget insert with execution_time_ms; bodies under
  `/api/auth/*` stored as `[REDACTED]`. GETs (feed polling) not logged by
  default — flip one condition if wanted.

### Enforcement

`requireRole` is replaced by `requirePermission(code)` reading the access
token's `permissions[]`.

| Surface | Rule |
|---|---|
| POST /api/reports | REPORT_CREATE; LAB_TECH only `LAB` type, FIELD_SUPERVISOR only `FIELD`, SYS_ADMIN either |
| PUT /api/reports/:id | REPORT_EDIT_OWN if owner else REPORT_EDIT_ANY |
| DELETE /api/reports/:id | REPORT_DELETE_OWN if owner else REPORT_DELETE_ANY |
| GET /api/feed, /api/reports | REPORT_VIEW_ALL → everything; else REPORT_VIEW_ASSIGNED → filtered via user_shelter_assignments |
| POST /api/hq-comments | COMMENT_ADD |
| PUT /api/hq-comments/:id | COMMENT_EDIT_OWN (own only) |
| DELETE /api/hq-comments/:id | COMMENT_DELETE_ANY |
| users create/deactivate/reset | USER_MANAGE |
| role change | ROLE_MANAGE |
| shelter-assignment endpoints (POST/DELETE /api/users/:username/shelters) | USER_MANAGE |
| shelter list replace | SHELTER_MANAGE |
| feed baseline | FEED_VIEW |
| EXPORT_DATA, SYSTEM_CONFIG | seeded, ungated (no feature yet) |

Rate limiting/nginx/PM2/Redis unchanged; the login limiter now guards a
password endpoint.

## 3. Flutter app

Dependencies added: `flutter_secure_storage`, `local_auth`, `crypto`.

- **AuthService** (singleton): tokens + profile + permissions in secure
  storage; `login`, `refreshTokens`, `verifyPin`, `logout`,
  `can('PERMISSION_CODE')`.
- **AuthClient** (`http.BaseClient`): Bearer injection; 401 → single-flight
  refresh → retry once → else logout + onSessionExpired to login. Default
  client in SyncService/HqService/FeedCubit. Client never sends `user_id`.
- **Launch/lock flow** (spec flowchart verbatim): no tokens → LoginPage;
  expired access → refresh; then LockPage (local_auth biometric, PIN
  fallback → server /verify-pin → 8 h PIN token) → Home. Background >5 min →
  re-lock. 30 min inactivity (last-activity updated on API calls + top-level
  tap listener) → full logout. `force_password_change` →
  ChangePasswordPage first.
- **Adaptive UI via `can()`** (never role names): report form with
  REPORT_CREATE (lab techs submit `report_type: LAB`); edit/delete buttons
  per _OWN/_ANY; comment composer with COMMENT_ADD; admin screen with
  USER_MANAGE (list/create/deactivate users, reset password & PIN, change
  role, assign shelters).
- **Cert pinning** (carried from Phase 1 plan): base URL `https://10.0.2.2`
  (emulator) / `https://localhost`; `PinnedHttpOverrides` comparing SHA-256
  of cert DER to
  `c74a1a4fbf57ee74de292924afcf2841a0d37e61b83a3f286aea1db379e928d5`;
  installed in `main()` AND the workmanager isolate; `Image.network` gets
  auth headers.

## 4. Testing & rollout

- node:test: lockout sequence, refresh rotation + reuse-revocation,
  requirePermission, lab-type rule, assigned-shelter filtering, PIN-token
  rejection as API credential.
- Flutter tests: AuthService storage/refresh, AuthClient 401-retry, lock
  timing rules.
- E2E: emulator drive per role (field submit, lab submit LAB, HQ comment,
  stakeholder read-only, admin user management), curl checks for 403s,
  smoke.sh rewritten against Phase 2 endpoints (`curl -k`; Schannel curl
  can't take the mkcert CA).
- Phase 1 T9 remainder (startup-script swap + reboot-equivalence) folds into
  this plan. Old plan tasks T10–T15 are superseded.

## Out of scope

Export endpoint, forgot-password email flow, FCM push (column stored only),
email/phone verification flows (`is_verified` stored only), geo-ip, web
dashboard.
