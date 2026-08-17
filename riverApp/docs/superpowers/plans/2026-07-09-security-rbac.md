# CMMS RIVER Security & RBAC Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** PIN/JWT login with role-based access control across the backend and Flutter app, behind a local nginx TLS 1.3 load balancer with 3 PM2-managed Node instances and Redis-shared rate limiting.

**Architecture:** JWTs are stateless so any of the 3 Node instances (ports 3001–3003) can serve any user; nginx (port 443, TLS 1.3 only, mkcert cert) does least_conn balancing, security headers, gzip, and per-IP rate zones; Redis shares per-user rate-limit counters between instances. The app pins the server cert fingerprint, stores the JWT in flutter_secure_storage, and sends it on every request including photo loads and background sync.

**Tech Stack:** Express 4, jsonwebtoken, bcryptjs, express-rate-limit + rate-limit-redis, helmet, PM2, nginx for Windows, Redis (tporadowski Windows build), mkcert; Flutter with flutter_secure_storage + crypto.

**Spec:** `D:\riverApp\docs\superpowers\specs\2026-07-09-security-rbac-design.md`

## Global Constraints

- **No git**: neither `D:\riverApp` nor `D:\riverBackend` is a git repository. Skip every commit step; a task is "done" when its verify step passes.
- Three roots: backend `D:\riverBackend`, app `D:\riverApp`, new infra `D:\riverInfra`.
- Windows 11; commands are PowerShell unless a step says bash. Never redirect binary output with PowerShell `>`.
- Node v25.6.0 with `--env-file=.env` — **no dotenv**. Express **4** (do not upgrade to 5).
- `.env` in D:\riverBackend is the only credential store (DB password lives there). `JWT_SECRET` goes there, never in code.
- Roles enum (exact strings): `field_engineer`, `supervisor`, `admin`. Existing user: `mis.river` / Arnob Moy Paul / field_engineer.
- JWT payload shape (exact keys): `{ sub: username, uid: id, role, name: full_name }`, TTL from `JWT_TTL` env (default `30d`).
- Rate limits (spec-resolved): nginx per-IP 100 r/min burst 20 (429, not 503); express per-user general 1000/min, feed 30/min, report upload 10/hour; login 5/15min per IP. `/uploads` exempt from per-user limiters.
- The multipart `POST /api/reports` contract stays byte-compatible except `user_id` is now taken from the token server-side (the app may keep sending the field; the server ignores it).
- Mark deliberate simplifications with `// ponytail:` comments (existing codebase convention).
- Flutter checks after every app task: `flutter analyze` clean + `flutter test` all green (16 tests exist today; count grows).
- During backend tasks the old app build will start getting 401s — expected; queued reports stay queued and sync after the app tasks land.

---

### Task 1: Backend auth middleware (deps, .env, JWT sign/verify, role gate)

**Files:**
- Modify: `D:\riverBackend\.env` (add JWT_SECRET, JWT_TTL, REDIS_URL)
- Create: `D:\riverBackend\middleware\auth.js`
- Test: `D:\riverBackend\tests\auth.test.js`

**Interfaces:**
- Consumes: nothing (foundation task).
- Produces: `signToken(user) -> string` (user = mysql row with id, username, role, full_name); `requireAuth(req,res,next)` (401 or sets `req.user = {sub, uid, role, name}`); `requireRole(...roles) -> middleware` (403 unless `req.user.role` listed). All exported from `middleware/auth.js`.

- [ ] **Step 1: Install deps**

```powershell
Set-Location D:\riverBackend; npm install jsonwebtoken bcryptjs express-rate-limit rate-limit-redis redis helmet
```
Expected: added to package.json, no errors.

- [ ] **Step 2: Extend .env**

Generate a secret and append (keep all existing lines):

```powershell
Set-Location D:\riverBackend; node -e "console.log('JWT_SECRET=' + require('crypto').randomBytes(32).toString('hex'))" | Add-Content -Encoding ascii .env; Add-Content -Encoding ascii .env "JWT_TTL=30d"; Add-Content -Encoding ascii .env "REDIS_URL=redis://127.0.0.1:6379"
```

Verify with the Read tool that `.env` now has PORT, DB_*, JWT_SECRET (64 hex), JWT_TTL, REDIS_URL.

- [ ] **Step 3: Write the failing test** — `D:\riverBackend\tests\auth.test.js`:

```js
const test = require('node:test');
const assert = require('node:assert');

process.env.JWT_SECRET = 'test-secret';
process.env.JWT_TTL = '30d';

const jwt = require('jsonwebtoken');
const { signToken, requireAuth, requireRole } = require('../middleware/auth');

// Runs an express-style middleware against a fake req; resolves with the
// status code it answered (200 = called next()).
const run = (mw, req) => new Promise((resolve) => {
  const res = {
    status(c) { this.code = c; return this; },
    json() { resolve({ req, code: this.code }); },
  };
  mw(req, res, () => resolve({ req, code: 200 }));
});

test('requireAuth rejects missing and garbage tokens', async () => {
  assert.equal((await run(requireAuth, { headers: {} })).code, 401);
  assert.equal((await run(requireAuth,
    { headers: { authorization: 'Bearer nope' } })).code, 401);
});

test('requireAuth accepts a signed token and attaches req.user', async () => {
  const token = signToken({
    id: 1, username: 'mis.river', role: 'field_engineer', full_name: 'Arnob',
  });
  const out = await run(requireAuth,
    { headers: { authorization: `Bearer ${token}` } });
  assert.equal(out.code, 200);
  assert.equal(out.req.user.sub, 'mis.river');
  assert.equal(out.req.user.uid, 1);
  assert.equal(out.req.user.role, 'field_engineer');
  assert.equal(out.req.user.name, 'Arnob');
});

test('requireAuth rejects expired tokens', async () => {
  const token = jwt.sign({ sub: 'x' }, 'test-secret', { expiresIn: '-1s' });
  assert.equal((await run(requireAuth,
    { headers: { authorization: `Bearer ${token}` } })).code, 401);
});

test('requireRole gates by role', async () => {
  const mw = requireRole('supervisor', 'admin');
  assert.equal((await run(mw, { user: { role: 'field_engineer' } })).code, 403);
  assert.equal((await run(mw, { user: { role: 'supervisor' } })).code, 200);
  assert.equal((await run(mw, { user: { role: 'admin' } })).code, 200);
  assert.equal((await run(mw, {})).code, 403); // no req.user at all
});
```

- [ ] **Step 4: Run test to verify it fails**

```powershell
Set-Location D:\riverBackend; node --test tests/
```
Expected: FAIL — `Cannot find module '../middleware/auth'`.

- [ ] **Step 5: Implement** — `D:\riverBackend\middleware\auth.js`:

```js
const jwt = require('jsonwebtoken');

const signToken = (user) => jwt.sign(
  { sub: user.username, uid: user.id, role: user.role, name: user.full_name },
  process.env.JWT_SECRET,
  { expiresIn: process.env.JWT_TTL || '30d' });

// 401 unless a valid Bearer JWT is presented; attaches the payload as req.user.
function requireAuth(req, res, next) {
  const token = (req.headers.authorization || '').replace(/^Bearer /, '');
  try {
    req.user = jwt.verify(token, process.env.JWT_SECRET);
    next();
  } catch {
    res.status(401).json({ error: 'unauthorized' });
  }
}

const requireRole = (...roles) => (req, res, next) => (
  roles.includes(req.user?.role)
    ? next()
    : res.status(403).json({ error: 'forbidden' }));

module.exports = { signToken, requireAuth, requireRole };
```

- [ ] **Step 6: Run tests to verify they pass**

```powershell
Set-Location D:\riverBackend; node --test tests/
```
Expected: 4 pass, 0 fail.

---

### Task 2: Login route + set_pin CLI

**Files:**
- Create: `D:\riverBackend\routes\auth.js`
- Create: `D:\riverBackend\tools\set_pin.js`
- Modify: `D:\riverBackend\server.js` (mount auth route only — full guard wiring is Task 3)

**Interfaces:**
- Consumes: `signToken` from `middleware/auth.js`; `db` pool from `D:\riverBackend\db.js` (existing, `require('../db')`, mysql2/promise pool).
- Produces: `POST /api/auth/login {username, pin}` → 200 `{token, user:{user_id, full_name, role}}` or generic 401 `{error:'invalid credentials'}`; CLI `node --env-file=.env tools/set_pin.js <username> <pin>`.

- [ ] **Step 1: Write the login route** — `D:\riverBackend\routes\auth.js`:

```js
const router = require('express').Router();
const bcrypt = require('bcryptjs');
const db = require('../db');
const { signToken } = require('../middleware/auth');

// POST /api/auth/login {username, pin}. Every failure returns the same
// generic 401 so the response never reveals whether the username exists.
router.post('/auth/login', async (req, res, next) => {
  try {
    const { username, pin } = req.body || {};
    if (!username || !pin) {
      return res.status(401).json({ error: 'invalid credentials' });
    }
    const [rows] = await db.query(
      'SELECT * FROM users WHERE username = ? AND is_active = 1', [username]);
    const user = rows[0];
    if (!user || !(await bcrypt.compare(String(pin), user.pin_hash))) {
      return res.status(401).json({ error: 'invalid credentials' });
    }
    await db.query(
      'UPDATE users SET last_login = NOW() WHERE id = ?', [user.id]);
    res.json({
      token: signToken(user),
      user: {
        user_id: user.username,
        full_name: user.full_name,
        role: user.role,
      },
    });
  } catch (err) {
    next(err);
  }
});

module.exports = router;
```

- [ ] **Step 2: Write the PIN CLI** — `D:\riverBackend\tools\set_pin.js`:

```js
// node --env-file=.env tools/set_pin.js <username> <pin>
// Bootstraps/resets a user's PIN (the admin "reset PIN" tool — no UI).
const bcrypt = require('bcryptjs');
const db = require('../db');

(async () => {
  const [username, pin] = process.argv.slice(2);
  if (!username || !pin) {
    console.error('usage: node tools/set_pin.js <username> <pin>');
    process.exit(1);
  }
  const [r] = await db.query(
    'UPDATE users SET pin_hash = ? WHERE username = ?',
    [await bcrypt.hash(String(pin), 10), username]);
  console.log(r.affectedRows
    ? `PIN updated for ${username}` : `no such user: ${username}`);
  process.exit(0);
})();
```

- [ ] **Step 3: Mount the route** — in `D:\riverBackend\server.js`, after `app.use(express.json());` add:

```js
app.use('/api', require('./routes/auth'));
```

- [ ] **Step 4: Set a known PIN and restart the server**

```powershell
Set-Location D:\riverBackend; node --env-file=.env tools/set_pin.js mis.river 1234
```
Expected: `PIN updated for mis.river`.

Restart the running :3000 server (kill owner of port 3000, relaunch the startup vbs):

```powershell
Get-NetTCPConnection -LocalPort 3000 -State Listen -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.OwningProcess -Force }; Start-Process wscript.exe "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup\river-backend.vbs"
```

- [ ] **Step 5: Verify with curl** (bash tool):

```bash
curl -s -X POST http://localhost:3000/api/auth/login -H 'Content-Type: application/json' -d '{"username":"mis.river","pin":"1234"}'
# expect: {"token":"eyJ...","user":{"user_id":"mis.river","full_name":"Arnob Moy Paul","role":"field_engineer"}}
curl -s -o /dev/null -w '%{http_code}\n' -X POST http://localhost:3000/api/auth/login -H 'Content-Type: application/json' -d '{"username":"mis.river","pin":"9999"}'
# expect: 401
curl -s -o /dev/null -w '%{http_code}\n' -X POST http://localhost:3000/api/auth/login -H 'Content-Type: application/json' -d '{"username":"ghost","pin":"1234"}'
# expect: 401 (same shape — no username enumeration)
```

---

### Task 3: RBAC wiring — guards on every route, token identity, HQ comment write, admin user routes

**Files:**
- Modify: `D:\riverBackend\server.js` (full rewrite below)
- Modify: `D:\riverBackend\routes\reports.js:27-50` (user_id from token)
- Modify: `D:\riverBackend\routes\hq_comments.js` (token scoping + new POST)
- Create: `D:\riverBackend\routes\users.js`

**Interfaces:**
- Consumes: `requireAuth`, `requireRole` from Task 1; `buildLimiters` does NOT exist yet — server.js in this task mounts routes WITHOUT limiters; Task 5 adds them.
- Produces: every `/api/*` and `/uploads/*` path 401s without a token except `/api/auth/login` and `/health`; `POST /api/hq-comments {report_uuid, comment}` (supervisor/admin); `POST /api/users {username, full_name, role, pin}` and `PATCH /api/users/:username {is_active?, pin?, role?}` (admin); `GET /health` → `{ok:true}`.

- [ ] **Step 1: Rewrite server.js** — replace the whole file with:

```js
const path = require('path');
const express = require('express');
const helmet = require('helmet');
const { requireAuth } = require('./middleware/auth');

const app = express();
app.set('trust proxy', 1); // nginx sits in front; req.ip = X-Forwarded-For
app.use(helmet());
app.use(express.json());

app.get('/health', (req, res) => res.json({ ok: true }));

// Login is the only open API route.
app.use('/api', require('./routes/auth'));

// Everything below needs a valid token.
app.use('/api', requireAuth);
app.use('/uploads', requireAuth,
  express.static(path.join(__dirname, 'uploads')));

app.use('/api', require('./routes/tasks'));
app.use('/api', require('./routes/reports'));
app.use('/api', require('./routes/feed'));
app.use('/api', require('./routes/hq_comments'));
app.use('/api', require('./routes/users'));
app.use('/api', require('./routes/shelters'));

app.use((err, req, res, next) => {
  console.error(err);
  res.status(500).json({ error: 'internal server error' });
});

const port = process.env.PORT || 3000;
const server = app.listen(port,
  () => console.log(`river-backend listening on :${port}`));
// pm2 stop/reload: stop accepting new connections, drain, then exit.
process.on('SIGINT', () => server.close(() => process.exit(0)));
```

- [ ] **Step 2: Take report identity from the token** — in `D:\riverBackend\routes\reports.js`:

Replace:
```js
  const f = req.body;
  if (!f.report_uuid || !f.user_id || !f.shelter_code || !f.major_task_id) {
    return res.status(400).json({ error: 'missing required fields' });
  }
```
with:
```js
  const f = req.body;
  // user_id comes from the verified token — a client can't submit as
  // someone else, whatever it puts in the form.
  if (!f.report_uuid || !f.shelter_code || !f.major_task_id) {
    return res.status(400).json({ error: 'missing required fields' });
  }
```
and in the INSERT parameters replace `[f.report_uuid, f.user_id, f.shelter_code, ...` with `[f.report_uuid, req.user.sub, f.shelter_code, ...` (rest unchanged).

- [ ] **Step 3: Rewrite hq_comments.js** — replace the whole file with:

```js
const router = require('express').Router();
const db = require('../db');
const { requireRole } = require('../middleware/auth');

// Field engineers are locked to their own inbox; supervisors/admins may
// pass user_id to read anyone's (default: their own).
const GET_SQL = `SELECT c.id, c.report_uuid, c.comment, c.commented_by,
        c.created_at, c.is_read, r.shelter_code,
        m.task_name AS major_task_name
   FROM hq_comments c
   JOIN reports r ON r.uuid = c.report_uuid
   LEFT JOIN major_tasks m ON m.id = r.major_task_id
  WHERE r.user_id = ?
  ORDER BY c.created_at DESC, c.id DESC`;

router.get('/hq-comments', async (req, res, next) => {
  try {
    const owner = req.user.role === 'field_engineer'
      ? req.user.sub : (req.query.user_id || req.user.sub);
    const [rows] = await db.query(GET_SQL, [owner]);
    res.json({
      comments: rows,
      unread: rows.filter((c) => !c.is_read).length,
    });
  } catch (err) {
    next(err);
  }
});

// The user opened their inbox; everything addressed to them is now read.
router.post('/hq-comments/mark-read', async (req, res, next) => {
  try {
    const owner = req.user.role === 'field_engineer'
      ? req.user.sub : (req.body.user_id || req.user.sub);
    await db.query(
      `UPDATE hq_comments c
         JOIN reports r ON r.uuid = c.report_uuid
          SET c.is_read = 1
        WHERE r.user_id = ? AND c.is_read = 0`,
      [owner]);
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
});

// POST /api/hq-comments {report_uuid, comment} — HQ replies from the app.
router.post('/hq-comments', requireRole('supervisor', 'admin'),
  async (req, res, next) => {
    try {
      const { report_uuid, comment } = req.body || {};
      if (!report_uuid || !comment) {
        return res.status(400)
          .json({ error: 'report_uuid and comment required' });
      }
      const [r] = await db.query(
        'SELECT uuid FROM reports WHERE uuid = ?', [report_uuid]);
      if (!r.length) return res.status(404).json({ error: 'no such report' });
      await db.query(
        `INSERT INTO hq_comments (report_uuid, comment, commented_by, is_read)
          VALUES (?, ?, ?, 0)`,
        [report_uuid, comment, req.user.name]);
      res.json({ ok: true });
    } catch (err) {
      next(err);
    }
  });

module.exports = router;
```

- [ ] **Step 4: Create admin user routes** — `D:\riverBackend\routes\users.js`:

```js
const router = require('express').Router();
const bcrypt = require('bcryptjs');
const db = require('../db');
const { requireRole } = require('../middleware/auth');

const ROLES = ['field_engineer', 'supervisor', 'admin'];

// POST /api/users {username, full_name, role, pin} — admin only.
router.post('/users', requireRole('admin'), async (req, res, next) => {
  try {
    const { username, full_name: fullName, role, pin } = req.body || {};
    if (!username || !fullName || !ROLES.includes(role) || !pin) {
      return res.status(400)
        .json({ error: 'username, full_name, role, pin required' });
    }
    await db.query(
      `INSERT INTO users (username, full_name, role, pin_hash, is_active)
        VALUES (?, ?, ?, ?, 1)`,
      [username, fullName, role, await bcrypt.hash(String(pin), 10)]);
    res.json({ ok: true });
  } catch (err) {
    if (err.code === 'ER_DUP_ENTRY') {
      return res.status(409).json({ error: 'username taken' });
    }
    next(err);
  }
});

// PATCH /api/users/:username {is_active?, pin?, role?} — admin only.
// Deactivate = {is_active: false}; reset PIN = {pin: '1234'}.
router.patch('/users/:username', requireRole('admin'),
  async (req, res, next) => {
    try {
      const sets = [];
      const args = [];
      if (req.body.is_active !== undefined) {
        sets.push('is_active = ?');
        args.push(req.body.is_active ? 1 : 0);
      }
      if (req.body.pin) {
        sets.push('pin_hash = ?');
        args.push(await bcrypt.hash(String(req.body.pin), 10));
      }
      if (req.body.role) {
        if (!ROLES.includes(req.body.role)) {
          return res.status(400).json({ error: 'bad role' });
        }
        sets.push('role = ?');
        args.push(req.body.role);
      }
      if (!sets.length) {
        return res.status(400).json({ error: 'nothing to update' });
      }
      const [r] = await db.query(
        `UPDATE users SET ${sets.join(', ')} WHERE username = ?`,
        [...args, req.params.username]);
      if (!r.affectedRows) {
        return res.status(404).json({ error: 'no such user' });
      }
      res.json({ ok: true });
    } catch (err) {
      next(err);
    }
  });

module.exports = router;
```

- [ ] **Step 5: Restart :3000 and verify the full RBAC surface** (bash tool; restart command same as Task 2 Step 4):

```bash
B=http://localhost:3000
TOKEN=$(curl -s -X POST $B/api/auth/login -H 'Content-Type: application/json' -d '{"username":"mis.river","pin":"1234"}' | node -pe 'JSON.parse(require("fs").readFileSync(0)).token')

curl -s -o /dev/null -w '%{http_code}\n' $B/api/feed                                  # 401 no token
curl -s -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $TOKEN" $B/api/feed  # 200
curl -s -o /dev/null -w '%{http_code}\n' $B/health                                    # 200 open
curl -s -H "Authorization: Bearer $TOKEN" $B/api/hq-comments                          # own comments, no user_id param needed
curl -s -o /dev/null -w '%{http_code}\n' -X POST $B/api/hq-comments -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d '{"report_uuid":"x","comment":"y"}'   # 403 field engineer
curl -s -o /dev/null -w '%{http_code}\n' -X POST $B/api/users -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d '{"username":"t","full_name":"T","role":"admin","pin":"1"}'  # 403 field engineer
# uploads now guarded: pick any file that exists in D:\riverBackend\uploads
F=$(ls /d/riverBackend/uploads | head -1)
curl -s -o /dev/null -w '%{http_code}\n' $B/uploads/$F                                # 401
curl -s -o /dev/null -w '%{http_code}\n' -H "Authorization: Bearer $TOKEN" $B/uploads/$F  # 200
```

Expected codes in order: 401, 200, 200, JSON, 403, 403, 401, 200.

- [ ] **Step 6: Run backend unit tests still green**

```powershell
Set-Location D:\riverBackend; node --test tests/
```
Expected: 4 pass.

---

### Task 4: Redis on the machine

**Files:**
- Create: `D:\riverInfra\redis\` (unzipped binaries)
- Create: `D:\riverInfra\redis\river-redis.conf`

**Interfaces:**
- Produces: Redis listening on `127.0.0.1:6379`, no persistence (counters only). Task 5 and the startup script (Task 9) depend on this path: `D:\riverInfra\redis\redis-server.exe D:\riverInfra\redis\river-redis.conf`.

- [ ] **Step 1: Download and unzip** (bash tool):

```bash
mkdir -p /d/riverInfra/redis
curl -sL -o /d/riverInfra/redis.zip https://github.com/tporadowski/redis/releases/download/v5.0.14.1/Redis-x64-5.0.14.1.zip
```
Then: `Expand-Archive D:\riverInfra\redis.zip -DestinationPath D:\riverInfra\redis -Force; Remove-Item D:\riverInfra\redis.zip` (PowerShell). Confirm `D:\riverInfra\redis\redis-server.exe` exists.

- [ ] **Step 2: Write config** — `D:\riverInfra\redis\river-redis.conf`:

```
# Rate-limit counters only — nothing worth persisting.
bind 127.0.0.1
port 6379
maxmemory 64mb
maxmemory-policy allkeys-lru
save ""
```

- [ ] **Step 3: Start and verify**

```powershell
Start-Process -WindowStyle Hidden D:\riverInfra\redis\redis-server.exe D:\riverInfra\redis\river-redis.conf; Start-Sleep 2; D:\riverInfra\redis\redis-cli.exe ping
```
Expected: `PONG`.

---

### Task 5: Redis-backed rate limiters

**Files:**
- Create: `D:\riverBackend\middleware\rate_limits.js`
- Modify: `D:\riverBackend\server.js` (insert limiter mounts)

**Interfaces:**
- Consumes: Redis from Task 4; `req.user` set by `requireAuth` (Task 1).
- Produces: `buildLimiters() -> Promise<{login, general, feed, upload}>` express middlewares. server.js becomes an async IIFE.

- [ ] **Step 1: Write the limiter factory** — `D:\riverBackend\middleware\rate_limits.js`:

```js
const { rateLimit } = require('express-rate-limit');
const { RedisStore } = require('rate-limit-redis');
const { createClient } = require('redis');

// requireAuth runs before the per-user limiters, so req.user is always set
// on those paths; login is keyed by IP (the default).
const byUser = (req) => req.user?.sub ?? 'anon';

const make = (opts) => rateLimit({
  standardHeaders: true, // RateLimit-* headers + Retry-After on the 429
  legacyHeaders: false,
  passOnStoreError: true, // redis dying mid-run must not 500 every request
  ...opts,
});

// Counters live in redis so all pm2 instances share one view. If redis is
// down at boot we fail open to per-instance memory counters.
// ponytail: memory fallback makes limits ~3x looser (one counter per
// instance); fine until redis is back — pm2 restart re-attaches it.
async function buildLimiters() {
  let store;
  try {
    const client = createClient({
      url: process.env.REDIS_URL || 'redis://127.0.0.1:6379',
      socket: { connectTimeout: 2000 },
    });
    client.on('error', (e) => console.warn('redis:', e.message));
    await client.connect();
    store = (prefix) => new RedisStore({
      prefix, sendCommand: (...args) => client.sendCommand(args),
    });
    console.log('rate limits: redis-backed');
  } catch {
    console.warn('rate limits: redis unreachable — per-instance memory');
  }
  const s = (prefix) => (store ? { store: store(prefix) } : {});
  return {
    login: make({ windowMs: 15 * 60_000, limit: 5, ...s('rl:login:') }),
    general: make({ windowMs: 60_000, limit: 1000,
      keyGenerator: byUser, ...s('rl:gen:') }),
    feed: make({ windowMs: 60_000, limit: 30,
      keyGenerator: byUser, ...s('rl:feed:') }),
    upload: make({ windowMs: 60 * 60_000, limit: 10,
      keyGenerator: byUser, ...s('rl:up:') }),
  };
}

module.exports = { buildLimiters };
```

- [ ] **Step 2: Wire into server.js** — wrap the existing body in an async IIFE and mount the limiters. The full file becomes:

```js
const path = require('path');
const express = require('express');
const helmet = require('helmet');
const { requireAuth } = require('./middleware/auth');
const { buildLimiters } = require('./middleware/rate_limits');

(async () => {
  const app = express();
  app.set('trust proxy', 1); // nginx sits in front; req.ip = X-Forwarded-For
  app.use(helmet());
  app.use(express.json());

  const rl = await buildLimiters();

  app.get('/health', (req, res) => res.json({ ok: true }));

  // Login: only open API route, brute-force limited by IP.
  app.use('/api/auth', rl.login);
  app.use('/api', require('./routes/auth'));

  // Everything below needs a valid token; per-user limits after auth.
  app.use('/api', requireAuth, rl.general);
  app.use('/api/feed', rl.feed);
  app.use('/api/reports', rl.upload);
  // /uploads is exempt from per-user JSON limits (a feed screen loads
  // dozens of photos) — nginx's per-IP zone still covers it.
  app.use('/uploads', requireAuth,
    express.static(path.join(__dirname, 'uploads')));

  app.use('/api', require('./routes/tasks'));
  app.use('/api', require('./routes/reports'));
  app.use('/api', require('./routes/feed'));
  app.use('/api', require('./routes/hq_comments'));
  app.use('/api', require('./routes/users'));
  app.use('/api', require('./routes/shelters'));

  app.use((err, req, res, next) => {
    console.error(err);
    res.status(500).json({ error: 'internal server error' });
  });

  const port = process.env.PORT || 3000;
  const server = app.listen(port,
    () => console.log(`river-backend listening on :${port}`));
  // pm2 stop/reload: stop accepting new connections, drain, then exit.
  process.on('SIGINT', () => server.close(() => process.exit(0)));
})();
```

- [ ] **Step 3: Restart :3000, verify 429 on the 6th bad login, then flush** (bash tool):

```bash
B=http://localhost:3000
for i in 1 2 3 4 5 6; do
  CODE=$(curl -s -o /dev/null -w '%{http_code}' -X POST $B/api/auth/login -H 'Content-Type: application/json' -d '{"username":"mis.river","pin":"0000"}')
  echo "attempt $i -> $CODE"
done
# expect: attempts 1-5 -> 401, attempt 6 -> 429
```
Then clear the counter so the real user isn't locked out (PowerShell):
```powershell
D:\riverInfra\redis\redis-cli.exe flushdb
```
Also check the boot log said `rate limits: redis-backed` (PM2 later: `pm2 logs`; for the vbs process check D:\riverBackend\server.log).

- [ ] **Step 4: Backend tests still green** — `node --test tests/` → 4 pass.

---

### Task 6: PM2 — three instances, graceful drain

**Files:**
- Create: `D:\riverBackend\ecosystem.config.js`

**Interfaces:**
- Consumes: server.js from Task 5 (PORT from env beats .env — Node `--env-file` never overrides already-set variables).
- Produces: instances `river-1/2/3` on 3001/3002/3003, saved for `pm2 resurrect`. nginx (Task 8) upstreams to these ports.

- [ ] **Step 1: Install PM2**

```powershell
npm install -g pm2; pm2 -v
```
Expected: a version number prints.

- [ ] **Step 2: Write ecosystem config** — `D:\riverBackend\ecosystem.config.js`:

```js
// 3 instances behind nginx least_conn. Scale-up = raise the loop bound
// AND add matching server lines to the nginx upstream block.
const mk = (n) => ({
  name: `river-${n}`,
  script: 'server.js',
  cwd: __dirname,
  node_args: '--env-file=.env',
  env: { PORT: 3000 + n },
  kill_timeout: 10000, // let server.close() drain in-flight requests
});

module.exports = { apps: [1, 2, 3].map(mk) };
```

- [ ] **Step 3: Start and save**

```powershell
Set-Location D:\riverBackend; pm2 start ecosystem.config.js; pm2 save
```
Expected: `pm2 list` shows river-1, river-2, river-3 all `online`.

- [ ] **Step 4: Verify all three ports + failover behavior** (bash tool):

```bash
for p in 3001 3002 3003; do curl -s http://localhost:$p/health; echo " :$p"; done
# expect {"ok":true} three times
```
Kill one instance and confirm PM2 revives it:
```powershell
pm2 stop river-2; pm2 start river-2; pm2 list
```

- [ ] **Step 5: Retire the old :3000 process** (the vbs autostart file itself is replaced in Task 9; the app still points at :3000 until Task 13 — from here until then the emulator app is expected to be broken):

```powershell
Get-NetTCPConnection -LocalPort 3000 -State Listen -ErrorAction SilentlyContinue | ForEach-Object { Stop-Process -Id $_.OwningProcess -Force }
```

---

### Task 7: mkcert certificate + pinned fingerprint

**Files:**
- Create: `D:\riverInfra\mkcert.exe`, `D:\riverInfra\ca\` (CAROOT), `D:\riverInfra\certs\river.pem`, `D:\riverInfra\certs\river-key.pem`

**Interfaces:**
- Produces: cert (SANs: 10.0.2.2, localhost, 127.0.0.1) + key for nginx (Task 8); CA pem for curl smoke tests (Task 9); **SHA-256 DER fingerprint** (lowercase hex, no colons) pasted into the app in Task 13. Record the fingerprint in this plan file when generated (edit the line at the end of this task).

- [ ] **Step 1: Download mkcert** (bash tool):

```bash
mkdir -p /d/riverInfra/certs /d/riverInfra/ca
curl -sL -o /d/riverInfra/mkcert.exe https://github.com/FiloSottile/mkcert/releases/download/v1.4.4/mkcert-v1.4.4-windows-amd64.exe
```

- [ ] **Step 2: Generate CA + cert** (no `-install` — nothing on the machine needs to trust it; the app pins the fingerprint and curl gets `--cacert`):

```powershell
$env:CAROOT = 'D:\riverInfra\ca'; D:\riverInfra\mkcert.exe -cert-file D:\riverInfra\certs\river.pem -key-file D:\riverInfra\certs\river-key.pem 10.0.2.2 localhost 127.0.0.1
```
Expected: "Created a new certificate valid for ... 10.0.2.2, localhost, 127.0.0.1".

- [ ] **Step 3: Compute the pin**

```powershell
node -e "const {X509Certificate} = require('crypto'); const c = new X509Certificate(require('fs').readFileSync('D:/riverInfra/certs/river.pem')); console.log(c.fingerprint256.replace(/:/g, '').toLowerCase())"
```
Expected: 64 hex chars. **Write the value here in the plan file:**

`SERVER_CERT_SHA256 = c74a1a4fbf57ee74de292924afcf2841a0d37e61b83a3f286aea1db379e928d5`

---

### Task 8: nginx — TLS 1.3, least_conn upstream, headers, per-IP zones

**Files:**
- Create: `D:\riverInfra\nginx\nginx-1.26.3\` (unzipped; if the 1.26.3 URL 404s use https://nginx.org/download/nginx-1.26.2.zip and adjust paths)
- Modify: `D:\riverInfra\nginx\nginx-1.26.3\conf\nginx.conf` (replace entirely)

**Interfaces:**
- Consumes: cert/key from Task 7; upstreams 3001–3003 from Task 6.
- Produces: `https://localhost` / `https://10.0.2.2` (from emulator) → balanced API; port 80 → 301. The app (Task 13) and smoke tests (Task 9) talk to this.

- [ ] **Step 1: Download and unzip** (bash tool):

```bash
curl -sL -o /d/riverInfra/nginx.zip https://nginx.org/download/nginx-1.26.3.zip
```
```powershell
Expand-Archive D:\riverInfra\nginx.zip -DestinationPath D:\riverInfra\nginx -Force; Remove-Item D:\riverInfra\nginx.zip; Test-Path D:\riverInfra\nginx\nginx-1.26.3\nginx.exe
```
Expected: True.

- [ ] **Step 2: Replace conf\nginx.conf entirely with:**

```nginx
worker_processes  2;

events { worker_connections 2048; }

http {
    include       mime.types;
    default_type  application/octet-stream;

    # Per-IP zones (spec 1.1: 100 r/min + burst 20; login stricter).
    # ponytail: locally ALL traffic (emulator + curl) is one IP — if normal
    # feed browsing ever 429s, raise api_ip; per-user limits live in express.
    limit_req_zone  $binary_remote_addr zone=api_ip:10m   rate=100r/m;
    limit_req_zone  $binary_remote_addr zone=login_ip:1m  rate=5r/m;
    limit_conn_zone $binary_remote_addr zone=conn_ip:10m;
    limit_req_status  429;
    limit_conn_status 429;

    gzip on;
    gzip_types application/json;

    upstream river {
        least_conn;
        server 127.0.0.1:3001 max_fails=1 fail_timeout=5s;
        server 127.0.0.1:3002 max_fails=1 fail_timeout=5s;
        server 127.0.0.1:3003 max_fails=1 fail_timeout=5s;
        # scale-up: add :3004.. here AND in ecosystem.config.js
    }

    server {
        listen 80;
        return 301 https://$host$request_uri;
    }

    server {
        listen 443 ssl;
        http2 on;

        ssl_certificate     D:/riverInfra/certs/river.pem;
        ssl_certificate_key D:/riverInfra/certs/river-key.pem;
        ssl_protocols       TLSv1.3;   # 1.0/1.1/1.2 rejected

        # deploy day (public domain): swap certs + enable stapling
        # ssl_certificate     /etc/letsencrypt/live/DOMAIN/fullchain.pem;
        # ssl_certificate_key /etc/letsencrypt/live/DOMAIN/privkey.pem;
        # ssl_stapling on;  ssl_stapling_verify on;   # needs a public CA

        add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;
        add_header X-Frame-Options DENY always;
        add_header X-Content-Type-Options nosniff always;
        add_header Content-Security-Policy "default-src 'none'" always;

        client_max_body_size 30m;      # multipart report photos
        limit_conn conn_ip 1000;

        location /api/auth/ {
            limit_req zone=login_ip burst=5 nodelay;
            proxy_pass http://river;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header Host $host;
        }

        location / {
            limit_req zone=api_ip burst=20 nodelay;
            proxy_pass http://river;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header Host $host;
        }
    }
}
```

- [ ] **Step 3: Start nginx**

```powershell
Set-Location D:\riverInfra\nginx\nginx-1.26.3; .\nginx.exe -t; if ($?) { Start-Process .\nginx.exe }
```
Expected: `nginx.exe -t` prints "syntax is ok / test is successful".

- [ ] **Step 4: Verify TLS, redirect, headers, balancing** (bash tool):

```bash
CA=/d/riverInfra/ca/rootCA.pem
curl -s -o /dev/null -w '%{http_code}\n' http://localhost/health           # 301
curl -s --cacert $CA https://localhost/health                              # {"ok":true}
curl -s --cacert $CA -D - -o /dev/null https://localhost/health | grep -iE 'strict-transport|x-frame|x-content-type|content-security'   # all 4 headers
curl -s -o /dev/null --tls-max 1.2 --cacert $CA https://localhost/health -w '%{http_code}' || echo "TLS1.2 rejected (expected)"
```
Failover check: `pm2 stop river-1`, curl /health 5x (all 200), `pm2 start river-1`.

---

### Task 9: Startup script swap + end-to-end smoke script

**Files:**
- Create: `D:\riverBackend\tools\smoke.sh`
- Create: `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\river-stack.vbs`
- Delete: `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\river-backend.vbs`

**Interfaces:**
- Consumes: everything from Tasks 1–8.
- Produces: full stack at logon; `bash tools/smoke.sh <pin>` proves auth/RBAC/rate-limits through nginx.

- [ ] **Step 1: Write the startup script** — `river-stack.vbs` in the Startup folder:

```vb
' CMMS RIVER stack: redis -> node instances (pm2) -> nginx. All hidden.
Set sh = CreateObject("Wscript.Shell")
sh.Run "cmd /c D:\riverInfra\redis\redis-server.exe D:\riverInfra\redis\river-redis.conf", 0
WScript.Sleep 2000
sh.Run "cmd /c pm2 resurrect", 0
WScript.Sleep 3000
sh.Run "cmd /c cd /d D:\riverInfra\nginx\nginx-1.26.3 && start /b nginx.exe", 0
```

Then delete the old one:
```powershell
Remove-Item "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup\river-backend.vbs"
```

- [ ] **Step 2: Write the smoke script** — `D:\riverBackend\tools\smoke.sh`:

```bash
#!/usr/bin/env bash
# End-to-end smoke through nginx: usage  bash tools/smoke.sh <mis.river PIN>
# Order matters: the lockout test is LAST and flushes redis afterwards so
# it never locks out a real login from this same IP.
set -e
B=https://localhost
CA=D:/riverInfra/ca/rootCA.pem
PIN=${1:?usage: bash tools/smoke.sh <pin>}
fail() { echo "FAIL: $1"; exit 1; }

code() { curl -s --cacert $CA -o /dev/null -w '%{http_code}' "$@"; }

[ "$(code $B/api/feed)" = 401 ] || fail "no-token feed should 401"
[ "$(curl -s -o /dev/null -w '%{http_code}' http://localhost/health)" = 301 ] || fail "http should 301"

TOKEN=$(curl -s --cacert $CA -X POST $B/api/auth/login \
  -H 'Content-Type: application/json' \
  -d "{\"username\":\"mis.river\",\"pin\":\"$PIN\"}" \
  | node -pe 'JSON.parse(require("fs").readFileSync(0)).token')
[ -n "$TOKEN" ] || fail "login returned no token"

[ "$(code -H "Authorization: Bearer $TOKEN" $B/api/feed)" = 200 ] || fail "feed with token should 200"
[ "$(code -X POST -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d '{"report_uuid":"x","comment":"y"}' $B/api/hq-comments)" = 403 ] || fail "field engineer HQ post should 403"
[ "$(code -X POST -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' -d '{"username":"t","full_name":"T","role":"admin","pin":"1"}' $B/api/users)" = 403 ] || fail "field engineer user-create should 403"

for i in 1 2 3 4 5 6; do
  LAST=$(code -X POST -H 'Content-Type: application/json' -d '{"username":"mis.river","pin":"0000"}' $B/api/auth/login)
done
[ "$LAST" = 429 ] || fail "6th bad login should 429 (got $LAST)"
D:/riverInfra/redis/redis-cli.exe flushdb > /dev/null

echo "ALL SMOKE CHECKS PASSED"
```

- [ ] **Step 3: Run it**

```bash
cd /d/riverBackend && bash tools/smoke.sh 1234
```
Expected: `ALL SMOKE CHECKS PASSED`.

- [ ] **Step 4: Reboot-equivalence check** — kill everything and run the vbs once, then smoke again:

```powershell
Get-Process nginx, redis-server -ErrorAction SilentlyContinue | Stop-Process -Force; pm2 kill; Start-Process wscript.exe "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup\river-stack.vbs"; Start-Sleep 10
```
Then `bash tools/smoke.sh 1234` → all pass.

---

### Task 10: Flutter — AuthService + secure storage

**Files:**
- Modify: `D:\riverApp\pubspec.yaml` (add flutter_secure_storage, crypto)
- Create: `D:\riverApp\lib\services\auth_service.dart`
- Test: `D:\riverApp\test\auth_service_test.dart`

**Interfaces:**
- Consumes: `apiBaseUrl` from `lib/config/constants.dart`.
- Produces: singleton `AuthService.instance` with `Future<void> load()`, `Future<String?> login(String username, String pin, {http.Client? client, String? baseUrl})` (null = success, else user-facing message), `Future<void> logout()`, `bool isLoggedIn`, `String userId`, `String fullName`, `String role`, `Map<String,String> headers`, and `void Function()? onSessionExpired` (set by app.dart, fired by AuthClient in Task 11).

- [ ] **Step 1: Add deps** — in `pubspec.yaml` dependencies (after `flutter_bloc: ^9.1.0`):

```yaml
  # Auth: encrypted JWT storage + cert-pin hashing
  flutter_secure_storage: ^9.2.0
  crypto: ^3.0.3
```
Run `flutter pub get`.

- [ ] **Step 2: Write the failing test** — `D:\riverApp\test\auth_service_test.dart`:

```dart
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:cmms_river/services/auth_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await AuthService.instance.logout(); // reset singleton between tests
  });

  MockClient loginServer() => MockClient((request) async {
        expect(request.url.path, '/api/auth/login');
        final body = jsonDecode(request.body) as Map<String, Object?>;
        if (body['pin'] == '1234') {
          return http.Response(
              jsonEncode({
                'token': 'jwt-abc',
                'user': {
                  'user_id': 'mis.river',
                  'full_name': 'Arnob Moy Paul',
                  'role': 'field_engineer',
                },
              }),
              200);
        }
        return http.Response('{"error":"invalid credentials"}', 401);
      });

  test('successful login stores token and user', () async {
    final error = await AuthService.instance.login('mis.river', '1234',
        client: loginServer(), baseUrl: 'http://api.test');
    expect(error, isNull);
    expect(AuthService.instance.isLoggedIn, isTrue);
    expect(AuthService.instance.userId, 'mis.river');
    expect(AuthService.instance.role, 'field_engineer');
    expect(AuthService.instance.headers['Authorization'], 'Bearer jwt-abc');
  });

  test('wrong PIN returns a message and stays logged out', () async {
    final error = await AuthService.instance.login('mis.river', '9999',
        client: loginServer(), baseUrl: 'http://api.test');
    expect(error, 'Wrong username or PIN');
    expect(AuthService.instance.isLoggedIn, isFalse);
  });

  test('429 maps to a lockout message', () async {
    final error = await AuthService.instance.login('mis.river', '1234',
        client: MockClient((_) async => http.Response('rate', 429)),
        baseUrl: 'http://api.test');
    expect(error, contains('Too many attempts'));
  });

  test('network failure maps to a connectivity message', () async {
    final error = await AuthService.instance.login('mis.river', '1234',
        client: MockClient((_) async => throw http.ClientException('down')),
        baseUrl: 'http://api.test');
    expect(error, contains('Cannot reach the server'));
  });

  test('load() restores a stored session; logout clears it', () async {
    FlutterSecureStorage.setMockInitialValues({
      'jwt': 'stored-token',
      'user': jsonEncode({
        'user_id': 'mis.river',
        'full_name': 'Arnob Moy Paul',
        'role': 'supervisor',
      }),
    });
    await AuthService.instance.load();
    expect(AuthService.instance.isLoggedIn, isTrue);
    expect(AuthService.instance.role, 'supervisor');

    await AuthService.instance.logout();
    expect(AuthService.instance.isLoggedIn, isFalse);
    await AuthService.instance.load();
    expect(AuthService.instance.isLoggedIn, isFalse); // storage wiped too
  });
}
```

- [ ] **Step 3: Run to verify it fails**

```powershell
Set-Location D:\riverApp; flutter test test/auth_service_test.dart
```
Expected: FAIL — auth_service.dart doesn't exist.

- [ ] **Step 4: Implement** — `D:\riverApp\lib\services\auth_service.dart`:

```dart
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../config/constants.dart';

/// Login state: JWT + user info in encrypted storage. load() once at app
/// start (and in the background isolate); everything else reads memory.
class AuthService {
  AuthService._();
  static final AuthService instance = AuthService._();

  static const _storage = FlutterSecureStorage();
  String? _token;
  Map<String, Object?> _user = const {};

  /// Set by app.dart; fired by AuthClient when the server says 401.
  void Function()? onSessionExpired;

  bool get isLoggedIn => _token != null;
  String get userId => _user['user_id'] as String? ?? '';
  String get fullName => _user['full_name'] as String? ?? '';
  String get role => _user['role'] as String? ?? 'field_engineer';
  Map<String, String> get headers =>
      _token == null ? const {} : {'Authorization': 'Bearer $_token'};

  Future<void> load() async {
    _token = await _storage.read(key: 'jwt');
    final user = await _storage.read(key: 'user');
    _user = user == null
        ? const {}
        : jsonDecode(user) as Map<String, Object?>;
  }

  /// Returns null on success, a user-facing message on failure.
  Future<String?> login(String username, String pin,
      {http.Client? client, String? baseUrl}) async {
    final c = client ?? http.Client();
    try {
      final response = await c
          .post(Uri.parse('${baseUrl ?? apiBaseUrl}/api/auth/login'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'username': username, 'pin': pin}))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode == 401) return 'Wrong username or PIN';
      if (response.statusCode == 429) {
        return 'Too many attempts — try again in 15 minutes';
      }
      if (response.statusCode != 200) return 'Server error — try again';
      final body = jsonDecode(response.body) as Map<String, Object?>;
      _token = body['token'] as String;
      _user = body['user'] as Map<String, Object?>;
      await _storage.write(key: 'jwt', value: _token);
      await _storage.write(key: 'user', value: jsonEncode(_user));
      return null;
    } on Exception {
      return 'Cannot reach the server — check your connection';
    }
  }

  Future<void> logout() async {
    _token = null;
    _user = const {};
    await _storage.deleteAll();
  }
}
```

- [ ] **Step 5: Run tests to verify they pass**

```powershell
Set-Location D:\riverApp; flutter test test/auth_service_test.dart; flutter analyze
```
Expected: 5 pass, analyze clean.

---

### Task 11: AuthClient — token on every request, 401 handling, service wiring

**Files:**
- Create: `D:\riverApp\lib\services\auth_client.dart`
- Modify: `D:\riverApp\lib\services\sync_service.dart:20-22` (default client)
- Modify: `D:\riverApp\lib\services\hq_service.dart` (default client, drop user_id params)
- Modify: `D:\riverApp\lib\presentation\cubit\feed_cubit.dart:13-15` (default client)
- Test: `D:\riverApp\test\sync_service_test.dart` (header assertion)

**Interfaces:**
- Consumes: `AuthService.instance.headers`, `.logout()`, `.onSessionExpired` (Task 10).
- Produces: `AuthClient({http.Client? inner})` extends `http.BaseClient` — services default to it: `_client = client ?? AuthClient()`.

- [ ] **Step 1: Write AuthClient** — `D:\riverApp\lib\services\auth_client.dart`:

```dart
import 'package:http/http.dart' as http;

import 'auth_service.dart';

/// http.Client that sends the Bearer token on every request. A 401 reply
/// means the token is dead (expired/revoked): wipe it and tell the app to
/// return to the login page.
class AuthClient extends http.BaseClient {
  AuthClient({http.Client? inner}) : _inner = inner ?? http.Client();

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    request.headers.addAll(AuthService.instance.headers);
    final response = await _inner.send(request);
    if (response.statusCode == 401 && AuthService.instance.isLoggedIn) {
      await AuthService.instance.logout();
      AuthService.instance.onSessionExpired?.call();
    }
    return response;
  }
}
```

- [ ] **Step 2: Default the services to it**

In `sync_service.dart` add `import 'auth_client.dart';` and change the constructor line `: _client = client ?? http.Client(),` to `: _client = client ?? AuthClient(),`.

In `feed_cubit.dart` add `import '../../services/auth_client.dart';` and change `: _client = client ?? http.Client(),` to `: _client = client ?? AuthClient(),`.

In `hq_service.dart`: same client change, plus remove the `user_id` request parameters (the server scopes by token now) and drop the now-unused constants import. `fetch()` becomes:

```dart
  Future<(List<HqComment>, int)> fetch() async {
    final uri = Uri.parse('$_baseUrl/api/hq-comments');
    final response =
        await _client.get(uri).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}');
    }
    final body = jsonDecode(response.body) as Map<String, Object?>;
    final comments = [
      for (final c in body['comments'] as List? ?? const [])
        HqComment.fromJson(c as Map<String, Object?>)
    ];
    return (comments, (body['unread'] as num?)?.toInt() ?? 0);
  }
```
and `markAllRead()`:
```dart
  Future<void> markAllRead() async {
    await _client.post(
      Uri.parse('$_baseUrl/api/hq-comments/mark-read'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(const <String, Object?>{}),
    ).timeout(const Duration(seconds: 30));
  }
```
(`import '../config/constants.dart';` stays — `apiBaseUrl` still comes from there. Only the `currentUserId` references go.)

- [ ] **Step 3: Prove the header rides along** — in `test/sync_service_test.dart`:

Add imports:
```dart
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:cmms_river/services/auth_client.dart';
import 'package:cmms_river/services/auth_service.dart';
```
Extend `setUpAll` (keep existing lines):
```dart
  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    AppDatabase.overridePath = inMemoryDatabasePath;
    TestWidgetsFlutterBinding.ensureInitialized();
    FlutterSecureStorage.setMockInitialValues({
      'jwt': 'test-token',
      'user': '{"user_id":"mis.river","full_name":"Arnob","role":"field_engineer"}',
    });
    await AuthService.instance.load();
  });
```
In the first test (`trySend posts the multipart contract...`) wrap the client: `client: AuthClient(inner: MockClient((request) async {...}))` and add after the existing content-type assertion:
```dart
    expect(captured.headers['authorization'], 'Bearer test-token');
```

- [ ] **Step 4: Run the whole suite**

```powershell
Set-Location D:\riverApp; flutter test; flutter analyze
```
Expected: all pass (17+), analyze clean. (`http/testing`'s MockClient ignores unknown headers, so the other tests that inject MockClient directly are unaffected.)

---

### Task 12: Login page, routing, logout, delete currentUserId

**Files:**
- Create: `D:\riverApp\lib\presentation\pages\login_page.dart`
- Modify: `D:\riverApp\lib\config\routes.dart` (add login)
- Modify: `D:\riverApp\lib\app.dart` (navigatorKey, initialRoute, onSessionExpired, login route)
- Modify: `D:\riverApp\lib\main.dart` (await AuthService.load())
- Modify: `D:\riverApp\lib\config\constants.dart` (delete currentUserId)
- Modify: every `currentUserId` call site (find with grep — report creation, home page greeting if any)
- Modify: `D:\riverApp\lib\presentation\pages\home_page.dart` (logout action)

**Interfaces:**
- Consumes: `AuthService.instance` (Task 10).
- Produces: `Routes.login = '/login'`; app opens on login when logged out; logout from home AppBar.

- [ ] **Step 1: Add the route constant** — in `routes.dart` add `static const login = '/login';`.

- [ ] **Step 2: Login page** — `D:\riverApp\lib\presentation\pages\login_page.dart`:

```dart
import 'package:flutter/material.dart';

import '../../config/routes.dart';
import '../../config/theme.dart';
import '../../services/auth_service.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _username = TextEditingController();
  final _pin = TextEditingController();
  String? _error;
  bool _busy = false;

  Future<void> _login() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await AuthService.instance
        .login(_username.text.trim(), _pin.text.trim());
    if (!mounted) return;
    if (error != null) {
      setState(() {
        _busy = false;
        _error = error;
      });
      return;
    }
    Navigator.pushNamedAndRemoveUntil(context, Routes.home, (_) => false);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('CMMS RIVER',
                    textAlign: TextAlign.center, style: text.headlineMedium),
                const SizedBox(height: 8),
                Text('Sign in to continue',
                    textAlign: TextAlign.center, style: text.bodyMedium),
                const SizedBox(height: 32),
                TextField(
                  controller: _username,
                  autofocus: true,
                  decoration: pillInputDecoration(hint: 'Username'),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _pin,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: pillInputDecoration(hint: 'PIN'),
                  onSubmitted: (_) => _busy ? null : _login(),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(_error!,
                      textAlign: TextAlign.center,
                      style: text.bodyMedium!.copyWith(
                          color: Theme.of(context).colorScheme.error)),
                ],
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _busy ? null : _login,
                  child: _busy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Log In'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
```
(`pillInputDecoration` already exists in `lib/config/theme.dart` — same helper the shelter picker uses. If its signature differs, match the existing call sites.)

- [ ] **Step 3: app.dart** — add the navigator key, session-expiry hook, login route, and auth-aware initial route:

```dart
import 'package:flutter/material.dart';

import 'config/routes.dart';
import 'config/theme.dart';
import 'presentation/pages/comments_page.dart';
import 'presentation/pages/feed_page.dart';
import 'presentation/pages/home_page.dart';
import 'presentation/pages/hq_comments_page.dart';
import 'presentation/pages/login_page.dart';
import 'presentation/pages/photos_page.dart';
import 'presentation/pages/shelter_code_page.dart';
import 'presentation/pages/sync_page.dart';
import 'presentation/pages/tasks_page.dart';
import 'services/auth_service.dart';

final navigatorKey = GlobalKey<NavigatorState>();

class CmmsRiverApp extends StatelessWidget {
  const CmmsRiverApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Dead token (expired/revoked, server said 401) → back to login.
    AuthService.instance.onSessionExpired = () => navigatorKey.currentState
        ?.pushNamedAndRemoveUntil(Routes.login, (_) => false);
    return MaterialApp(
      title: 'CMMS RIVER',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      theme: AppTheme.theme,
      initialRoute:
          AuthService.instance.isLoggedIn ? Routes.home : Routes.login,
      routes: {
        Routes.login: (_) => const LoginPage(),
        Routes.home: (_) => const HomePage(),
        Routes.shelter: (_) => const ShelterCodePage(),
        Routes.tasks: (_) => const TasksPage(),
        Routes.comments: (_) => const CommentsPage(),
        Routes.photos: (_) => const PhotosPage(),
        Routes.sync: (_) => const SyncPage(),
        Routes.feed: (_) => const FeedPage(),
        Routes.hqComments: (_) => const HqCommentsPage(),
      },
    );
  }
}
```

- [ ] **Step 4: main.dart** — make main async and load the session before runApp (keep everything else):

```dart
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
  await AuthService.instance.load();
  runApp(const CmmsRiverApp());
}
```
(add `import 'services/auth_service.dart';`)

- [ ] **Step 5: Delete currentUserId and fix all call sites**

```powershell
Set-Location D:\riverApp; Select-String -Path lib\**\*.dart, test\**\*.dart -Pattern 'currentUserId'
```
Remove the const from `constants.dart` (and its `ponytail:` comment). Replace each `currentUserId` usage in lib/ with `AuthService.instance.userId` (adding the import). Expected call sites: the page that constructs the `Report` draft (grep shows it — likely photos_page.dart or sync_page.dart) and hq_service.dart if any reference survived Task 11. Test files construct their own literals ('mis.river') — leave tests alone.

- [ ] **Step 6: Logout from home** — in `home_page.dart`'s AppBar `actions`, next to the existing refresh IconButton, add:

```dart
IconButton(
  icon: const Icon(Icons.logout),
  tooltip: 'Log out',
  onPressed: () async {
    await AuthService.instance.logout();
    if (!context.mounted) return;
    Navigator.pushNamedAndRemoveUntil(context, Routes.login, (_) => false);
  },
),
```
If the home page greets the user by a hardcoded name (grep for `'Arnob'`), replace it with `AuthService.instance.fullName`.

- [ ] **Step 7: Verify**

```powershell
Set-Location D:\riverApp; flutter analyze; flutter test
```
Expected: clean + all pass.

---

### Task 13: HTTPS + certificate pinning + photo auth headers

**Files:**
- Modify: `D:\riverApp\lib\config\constants.dart` (https base, fingerprint)
- Create: `D:\riverApp\lib\core\pinned_http.dart`
- Modify: `D:\riverApp\lib\main.dart` (HttpOverrides.global)
- Modify: `D:\riverApp\lib\services\background_sync.dart` (overrides + session in the isolate)
- Modify: photo loads in `lib\presentation\pages\feed_page.dart`, `report_detail_page.dart`, `photo_gallery_page.dart` (auth headers)

**Interfaces:**
- Consumes: fingerprint recorded in Task 7 (`SERVER_CERT_SHA256`); nginx from Task 8.
- Produces: `PinnedHttpOverrides` (class, no params); `serverCertSha256` const.

- [ ] **Step 1: constants.dart** — replace the file with:

```dart
import 'dart:io';

/// nginx TLS endpoint. 10.0.2.2 is the host machine's loopback as seen
/// from the Android emulator; point at the real server for release builds.
final apiBaseUrl =
    Platform.isAndroid ? 'https://10.0.2.2' : 'https://localhost';

/// SHA-256 of the server certificate's DER bytes (lowercase hex, no
/// colons). Recompute after regenerating the cert (see
/// docs/superpowers/plans/2026-07-09-security-rbac.md Task 7) and rebuild.
const serverCertSha256 = '<PASTE SERVER_CERT_SHA256 FROM TASK 7 HERE>';
```
**Paste the actual fingerprint** recorded in Task 7 — the placeholder must not survive this step.

- [ ] **Step 2: PinnedHttpOverrides** — `D:\riverApp\lib\core\pinned_http.dart`:

```dart
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../config/constants.dart';

/// Trust exactly one certificate: ours. Android doesn't trust the local
/// mkcert CA, so every connection to the server hits
/// badCertificateCallback — accept only the pinned DER fingerprint.
/// ponytail: publicly-trusted certs never reach this callback; when the
/// backend moves behind a real CA, enforce pinning per-connection instead.
class PinnedHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..badCertificateCallback = (cert, host, port) =>
            sha256.convert(cert.der).toString() == serverCertSha256;
}
```

- [ ] **Step 3: Activate in main()** — in `main.dart` add `import 'dart:io';` (already there), `import 'core/pinned_http.dart';`, and as the first line after `WidgetsFlutterBinding.ensureInitialized();`:

```dart
  HttpOverrides.global = PinnedHttpOverrides();
```

- [ ] **Step 4: Background isolate** — `background_sync.dart` becomes:

```dart
import 'dart:io';

import 'package:workmanager/workmanager.dart';

import '../core/pinned_http.dart';
import 'auth_service.dart';
import 'sync_service.dart';

/// Runs in a background isolate every ~15 minutes (Android WorkManager).
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    HttpOverrides.global = PinnedHttpOverrides();
    await AuthService.instance.load(); // fresh isolate — token from storage
    if (!AuthService.instance.isLoggedIn) return true; // nothing to send as
    await SyncService().syncPending();
    return true; // failed reports stay queued; next run retries
  });
}
```

- [ ] **Step 5: Photo headers** — grep for `Image.network(` in `lib/presentation/pages/` (feed_page.dart, report_detail_page.dart, photo_gallery_page.dart). Each becomes:

```dart
Image.network(url, headers: AuthService.instance.headers, /* existing args unchanged */)
```
(add the auth_service import to each file).

- [ ] **Step 6: Verify**

```powershell
Set-Location D:\riverApp; flutter analyze; flutter test
```
Expected: clean + all pass. (Real TLS/pinning is exercised on the emulator in Task 15 — unit tests can't handshake.)

---

### Task 14: Supervisor comment composer

**Files:**
- Modify: `D:\riverApp\lib\services\hq_service.dart` (postComment)
- Modify: `D:\riverApp\lib\presentation\pages\report_detail_page.dart` (composer for supervisor/admin)
- Test: `D:\riverApp\test\hq_service_test.dart` (new)

**Interfaces:**
- Consumes: `AuthService.instance.role`; `POST /api/hq-comments` from Task 3; the report's uuid field on the detail page's `FeedItem` (grep `report_detail_page.dart` for how it names the report — use its existing accessor).
- Produces: `HqService.postComment(String reportUuid, String comment) -> Future<void>` (throws on non-200).

- [ ] **Step 1: Failing test** — `D:\riverApp\test\hq_service_test.dart`:

```dart
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:cmms_river/services/hq_service.dart';

void main() {
  test('postComment posts the JSON contract', () async {
    late http.Request captured;
    final service = HqService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        captured = request;
        return http.Response('{"ok":true}', 200);
      }),
    );
    await service.postComment('r-1', 'Looks good, proceed');
    expect(captured.url.toString(), 'http://api.test/api/hq-comments');
    final body = jsonDecode(captured.body) as Map<String, Object?>;
    expect(body['report_uuid'], 'r-1');
    expect(body['comment'], 'Looks good, proceed');
  });

  test('postComment throws on 403', () async {
    final service = HqService(
      baseUrl: 'http://api.test',
      client: MockClient((_) async => http.Response('forbidden', 403)),
    );
    expect(service.postComment('r-1', 'x'), throwsException);
  });
}
```
Run `flutter test test/hq_service_test.dart` → FAIL (postComment undefined).

- [ ] **Step 2: Implement postComment** — add to `hq_service.dart`:

```dart
  /// Supervisor/admin only (server-enforced). Throws on failure so the UI
  /// can show why the comment didn't post.
  Future<void> postComment(String reportUuid, String comment) async {
    final response = await _client
        .post(Uri.parse('$_baseUrl/api/hq-comments'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(
                {'report_uuid': reportUuid, 'comment': comment}))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}');
    }
  }
```

- [ ] **Step 3: Composer on the detail page** — in `report_detail_page.dart`, at the bottom of the page body (after the existing content), add for supervisor/admin only:

```dart
if (AuthService.instance.role != 'field_engineer')
  Padding(
    padding: const EdgeInsets.all(16),
    child: Row(children: [
      Expanded(
        child: TextField(
          controller: _hqComment,
          decoration: const InputDecoration(
              hintText: 'Comment as HQ…', border: OutlineInputBorder()),
        ),
      ),
      IconButton(
        icon: const Icon(Icons.send),
        onPressed: () async {
          final text = _hqComment.text.trim();
          if (text.isEmpty) return;
          try {
            await HqService().postComment(widget.item.reportUuid, text);
            _hqComment.clear();
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Comment sent')));
          } on Exception {
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Could not send comment')));
          }
        },
      ),
    ]),
  ),
```
Adapt the two accessors to the file's actual shapes: the page may be Stateless (convert to Stateful to own `_hqComment = TextEditingController()`), and the report uuid accessor may differ (`widget.item.reportUuid` vs a local field — grep the file). Add imports for `auth_service.dart` and `hq_service.dart`.

- [ ] **Step 4: Verify**

```powershell
Set-Location D:\riverApp; flutter test; flutter analyze
```
Expected: all pass, clean.

---

### Task 15: End-to-end on the emulator

**Files:** none (verification only).

**Interfaces:** consumes everything.

- [ ] **Step 1: Full local suite green**

```powershell
Set-Location D:\riverApp; flutter analyze; flutter test
Set-Location D:\riverBackend; node --test tests/
```

- [ ] **Step 2: Stack up** — `pm2 list` (3 online), `redis-cli ping` (PONG), `nginx` process present; `bash tools/smoke.sh 1234` passes.

- [ ] **Step 3: Launch on the emulator** — start Pixel_7a if needed (`flutter emulators --launch Pixel_7a`, wait for `sys.boot_completed`), then `flutter run` in D:\riverApp (background).

- [ ] **Step 4: Drive the app** (adb input; screenshots via `adb shell screencap -p /sdcard/x.png` + `adb pull` — never PowerShell `>`):
  1. Fresh install opens on the **login page** — screenshot.
  2. Wrong PIN → error message shown — screenshot.
  3. Login mis.river/1234 → home page.
  4. AppBar refresh (Refresh Data) → succeeds over HTTPS (tasks + shelters synced).
  5. Feed → cards and **photos** load (photos prove `/uploads` auth headers + pinning work).
  6. Submit a small report (shelter → task → subtasks → photo optional → send) → verify it landed: reports table row has `user_id='mis.river'`.
  7. Logout → back to login page.

- [ ] **Step 5: Role check via curl** (bash): create a supervisor and post an HQ comment on the new report, then re-login in the app as mis.river and confirm the badge/inbox shows it:

```bash
B=https://localhost; CA=D:/riverInfra/ca/rootCA.pem
# temporarily promote a test admin (direct DB or set mis.river role) — simplest:
node --env-file=.env -e "require('./db').query(\"UPDATE users SET role='admin' WHERE username='mis.river'\").then(()=>process.exit())"
ADMIN=$(curl -s --cacert $CA -X POST $B/api/auth/login -H 'Content-Type: application/json' -d '{"username":"mis.river","pin":"1234"}' | node -pe 'JSON.parse(require("fs").readFileSync(0)).token')
curl -s --cacert $CA -X POST $B/api/users -H "Authorization: Bearer $ADMIN" -H 'Content-Type: application/json' -d '{"username":"hq.super","full_name":"HQ Supervisor","role":"supervisor","pin":"5678"}'
SUP=$(curl -s --cacert $CA -X POST $B/api/auth/login -H 'Content-Type: application/json' -d '{"username":"hq.super","pin":"5678"}' | node -pe 'JSON.parse(require("fs").readFileSync(0)).token')
curl -s --cacert $CA -X POST $B/api/hq-comments -H "Authorization: Bearer $SUP" -H 'Content-Type: application/json' -d '{"report_uuid":"<uuid from step 4.6>","comment":"Reviewed from HQ — approved"}'
# restore the field role:
node --env-file=.env -e "require('./db').query(\"UPDATE users SET role='field_engineer' WHERE username='mis.river'\").then(()=>process.exit())"
```
In the app: HQ badge appears on home; inbox shows the comment. Screenshot.

- [ ] **Step 6: Publish screenshots as an Artifact** for the user (login page, error state, feed over HTTPS, HQ inbox), matching how previous features were demoed.

---

## Self-review notes

- Spec coverage: login/JWT (T1-2), RBAC matrix (T3, T14, T15.5), rate limits both layers (T5, T8), Redis (T4), PM2×3 + drain (T6), TLS 1.3/headers/gzip/redirect/failover (T8), cert + pinning (T7, T13), secure storage + login UI + logout + 401 (T10-12), photo/background auth (T13), smoke + E2E (T9, T15), deploy-day comments (T8 conf). Substitutions documented in spec §3.
- The Task 13 fingerprint placeholder is intentionally a **step instruction** to paste Task 7's value; the step text forbids letting it survive.
- Known sequencing: app is broken against the backend between Task 3 and Task 13 (401s/port move) — called out in Global Constraints.
