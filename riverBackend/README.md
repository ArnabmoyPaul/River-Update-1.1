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
cp .env.example .env   # fill in DB_PASSWORD and JWT_SECRET
mysql -u root -p < schema.sql   # creates the cmms_river DB + tables, safe to re-run
npm start
```

The server listens on `PORT` (default 3000) and health-checks at `GET /health`.

`schema.sql` creates `cmms_river` and its tables but no `users` rows — create
an admin account directly in MySQL, or run `node tools/migrate_phase2.js`
(writes initial credentials to a local, gitignored `SECRETS.md`).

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

## Tests

```bash
node --test tests/
```

`tools/smoke.sh` runs a live end-to-end check (login, refresh, rate limits)
against a running HTTPS instance: `bash tools/smoke.sh <password>`.

## Project layout

- `server.js` — app entry point, middleware wiring
- `db.js` — MySQL pool (config via env vars only)
- `routes/` — one file per resource (`auth`, `feed`, `reports`, `shelters`, `tasks`, `users`, `hq_comments`)
- `middleware/` — auth (JWT), rate limiting, API audit log
- `tools/` — one-off scripts (task-seed generation, shelter import, phase-2 auth migration, PIN reset)
- `schema.sql` — full DB schema, re-runnable
