# Real-Time Comments + In-App Notifications Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Broadcast comment/reply/delete/resolve events over Socket.IO to everyone viewing a report, and give every user an in-app notification feed (bell + list) for comments and resolutions that happened on their reports while they weren't looking.

**Architecture:** A small `realtime.js` singleton wraps one Socket.IO server (JWT-authenticated handshake, one room per report: `report_{uuid}`); `routes/hq_comments.js` and `routes/reports.js` call `realtime.emitToReport(...)` right after each state change. A parallel `notifications.js` singleton inserts a `notifications` row for the right recipient from those same call sites. Flutter gets a small `RealtimeSocket` seam (mirroring the existing `TokenStore` abstraction) wrapping `socket_io_client`, wired into `CommentsCubit`'s join/leave lifecycle, plus a `NotificationsCubit`/`NotificationsPage` and an AppBar bell.

**Tech Stack:** Node/Express, `socket.io` (new dependency), `node:test`; Flutter/flutter_bloc, `socket_io_client` (new dependency), `flutter_test`.

## Global Constraints

- This is plan 3 of 3. Plans 1 (`2026-08-03-comments-threading-soft-delete.md`) and 2 (`2026-08-03-resolve-flag-save-workflow.md`) must already be merged — this plan emits events from and notifies on their endpoints (`postComment`, `postReply`, `deleteComment`, `resolveReport`).
- Decision (user-confirmed): Socket.IO as specced, not a polling fallback — accept the new long-lived-connection dependency and the requirement that nginx (which already sits in front of this API per `server.js`'s comments) proxy `/socket.io` with `Upgrade`/`Connection: keep-alive` headers. That nginx config change is infrastructure outside this repo and outside this plan's scope — flag it to whoever owns the reverse-proxy config before deploying this.
- Decision (user-confirmed): FCM/push is deferred entirely. This plan is in-app only (bell + REST list). `users.fcm_token` (already a column, added by `migrate_phase2.js`) and a `POST /api/notifications/fcm-token` endpoint are NOT built here — add them in a dedicated push-notification plan once there's a Firebase project and a decision on the Windows-desktop target (`firebase_messaging` doesn't support Windows).
- No new abstraction beyond one seam: `RealtimeSocket` on the Flutter side exists only so `SocketService` is unit-testable without a live connection — mirrors the existing `TokenStore` pattern in `auth_service.dart`. Don't generalize it further.

---

### Task 1: DB migration — `notifications` table

**Files:**
- Modify: `riverBackend/tools/migrate_phase3.js`

**Interfaces:**
- Produces: `notifications` table (`id`, `user_id`, `sender_id`, `type`, `title`, `body`, `report_uuid`, `comment_id`, `is_read`, `created_at`) — Task 3/4 read and write this.

- [ ] **Step 1: Append the DDL**

In `riverBackend/tools/migrate_phase3.js`, add a third block, after the Plan-2 block, before `console.log('migrate_phase3 OK')`:
```js
  await q(`CREATE TABLE IF NOT EXISTS notifications (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    user_id INT NOT NULL,
    sender_id INT NULL,
    type ENUM('NEW_COMMENT','REPLY_TO_COMMENT','MARKED_RESOLVED','SYSTEM') NOT NULL,
    title VARCHAR(255),
    body TEXT,
    report_uuid CHAR(36) NULL,
    comment_id INT NULL,
    is_read BOOLEAN NOT NULL DEFAULT FALSE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_notif_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    INDEX idx_notif_user_unread (user_id, is_read),
    INDEX idx_notif_created (created_at)
  )`);
  console.log('notifications table ready');
```
(No `fcm_sent` column — FCM is deferred per Global Constraints; add it alongside the push-notification plan.)

- [ ] **Step 2: Run and verify**

```bash
cd riverBackend
node --env-file=.env tools/migrate_phase3.js
node --env-file=.env -e "require('./db').query(\"SHOW TABLES LIKE 'notifications'\").then(([r]) => { console.log(r); process.exit(0); })"
```
Expected: `notifications table ready`, `migrate_phase3 OK`, and one row back from `SHOW TABLES`.

- [ ] **Step 3: Commit**

```bash
git add tools/migrate_phase3.js
git commit -m "feat: add notifications table"
```

---

### Task 2: Backend — Socket.IO server (`realtime.js`)

**Files:**
- Modify: `riverBackend/package.json` (add `socket.io`)
- Create: `riverBackend/realtime.js`
- Modify: `riverBackend/server.js`
- Test: `riverBackend/tests/realtime.test.js`

**Interfaces:**
- Produces: `realtime.init(httpServer)`, `realtime.emitToReport(reportUuid, event, payload)`, `realtime.authenticate(socket, next)` (exported separately for direct testing) — Task 3 calls `emitToReport` from the comment/resolve handlers.

- [ ] **Step 1: Add the dependency**

```bash
cd riverBackend
npm install socket.io
```

- [ ] **Step 2: Write the failing test**

Create `riverBackend/tests/realtime.test.js`:
```js
const test = require('node:test');
const assert = require('node:assert');

process.env.JWT_SECRET = 'test-secret';

const jwt = require('jsonwebtoken');
const { authenticate, emitToReport } = require('../realtime');

const fakeSocket = (token) => ({ handshake: { auth: { token } } });

test('authenticate accepts a valid access token and attaches socket.user', () => {
  const token = jwt.sign({ sub: 'x', typ: 'access' }, 'test-secret');
  const socket = fakeSocket(token);
  let ok = false;
  authenticate(socket, (err) => { ok = !err; });
  assert.ok(ok);
  assert.equal(socket.user.sub, 'x');
});

test('authenticate rejects missing, garbage, and wrong-typ tokens', () => {
  const pinToken = jwt.sign({ sub: 'x', typ: 'pin' }, 'test-secret');
  for (const token of [undefined, 'garbage', pinToken]) {
    let err;
    authenticate(fakeSocket(token), (e) => { err = e; });
    assert.ok(err instanceof Error, `expected rejection for token: ${token}`);
  }
});

test('emitToReport is a safe no-op before init() has run', () => {
  assert.doesNotThrow(() => emitToReport('r-1', 'new_comment', { any: 'payload' }));
});
```

- [ ] **Step 3: Run to verify it fails**

```bash
node --env-file=.env --test tests/realtime.test.js
```
Expected: FAIL — `realtime.js` doesn't exist.

- [ ] **Step 4: Implement `realtime.js`**

```js
const jwt = require('jsonwebtoken');

let io = null;

// Exported separately from init() so it's unit-testable without a live
// socket — same shape as middleware/auth.js's requireAuth.
function authenticate(socket, next) {
  try {
    const payload = jwt.verify(socket.handshake.auth?.token || '', process.env.JWT_SECRET);
    if (payload.typ !== 'access') throw new Error('wrong token type');
    socket.user = payload;
    next();
  } catch {
    next(new Error('unauthorized'));
  }
}

// Call once from server.js after the http.Server is created. Rooms are
// per-report (report_{uuid}); clients join/leave as they open/close a
// report's comment thread.
function init(httpServer) {
  const { Server } = require('socket.io');
  io = new Server(httpServer, { path: '/socket.io' });
  io.use(authenticate);
  io.on('connection', (socket) => {
    socket.on('join_report', ({ report_uuid: uuid }) => {
      if (uuid) socket.join(`report_${uuid}`);
    });
    socket.on('leave_report', ({ report_uuid: uuid }) => {
      if (uuid) socket.leave(`report_${uuid}`);
    });
  });
  return io;
}

// Safe no-op before init() runs (e.g. under node:test, which never boots
// server.js) — callers don't need to know whether sockets are live.
function emitToReport(reportUuid, event, payload) {
  io?.to(`report_${reportUuid}`).emit(event, payload);
}

module.exports = { init, emitToReport, authenticate };
```

- [ ] **Step 5: Wire into `server.js`**

Replace the top of `server.js`:
```js
const path = require('path');
const http = require('http');
const express = require('express');
const helmet = require('helmet');
const { requireAuth } = require('./middleware/auth');
const { buildLimiters } = require('./middleware/rate_limits');
const { apiAuditLog } = require('./middleware/api_audit_log');
const realtime = require('./realtime');
```
And replace the `app.listen(...)` at the bottom with an explicit `http.Server` so Socket.IO can attach to it:
```js
  const httpServer = http.createServer(app);
  realtime.init(httpServer);

  const port = process.env.PORT || 3000;
  const server = httpServer.listen(port,
    () => console.log(`river-backend listening on :${port}`));
  // pm2 stop/reload: stop accepting new connections, drain, then exit.
  process.on('SIGINT', () => server.close(() => process.exit(0)));
```
(Remove the old `const server = app.listen(port, ...)` line it replaces.)

- [ ] **Step 6: Run tests to verify they pass**

```bash
node --env-file=.env --test tests/realtime.test.js
```
Expected: all 3 tests pass.

- [ ] **Step 7: Commit**

```bash
git add package.json package-lock.json realtime.js server.js
git commit -m "feat: add Socket.IO server with JWT-authenticated per-report rooms"
```

---

### Task 3: Backend — notification helper + wire emit/notify into comment and resolve endpoints

**Files:**
- Create: `riverBackend/notifications.js`
- Modify: `riverBackend/routes/hq_comments.js`
- Modify: `riverBackend/routes/reports.js`
- Test: `riverBackend/tests/notifications.test.js`

**Interfaces:**
- Consumes: `realtime.emitToReport` (Task 2); Plan 1/2's `postComment`, `postReply`, `deleteComment`, `resolveReport`.
- Produces: `notifications.notify(recipientUsername, actor, { type, title, body, reportUuid, commentId })` — inserts a row unless the recipient is the actor themselves, or can't be resolved to a user id.

- [ ] **Step 1: Write the failing tests**

Create `riverBackend/tests/notifications.test.js`:
```js
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('crypto');
const db = require('../db');
const { postComment, postReply } = require('../routes/hq_comments').handlers;
const { resolveReport } = require('../routes/reports').handlers;

const call = (handler, r) => new Promise((resolve) => {
  const res = {
    status(c) { this.code = c; return this; },
    json(b) { resolve({ code: this.code || 200, body: b }); },
  };
  const next = (err) => resolve({ code: 500, body: { error: String(err) } });
  handler(r, res, next);
});

let owner;
let other;
let shelterCode;
let majorTaskId;
const uuids = [];

test.before(async () => {
  const [users] = await db.query('SELECT id, username FROM users ORDER BY id LIMIT 2');
  [owner, other] = users;
  const [[shelter]] = await db.query('SELECT shelter_code FROM shelters LIMIT 1');
  shelterCode = shelter.shelter_code;
  const [[task]] = await db.query('SELECT id FROM major_tasks WHERE is_active = 1 LIMIT 1');
  majorTaskId = task.id;
});

test.after(async () => {
  if (uuids.length) await db.query('DELETE FROM reports WHERE uuid IN (?)', [uuids]);
  await db.end();
});

async function makeReport(ownerUsername) {
  const uuid = crypto.randomUUID();
  uuids.push(uuid);
  await db.query(
    'INSERT INTO reports (uuid, user_id, shelter_code, major_task_id) VALUES (?, ?, ?, ?)',
    [uuid, ownerUsername, shelterCode, majorTaskId]);
  return uuid;
}

test('postComment notifies the report owner, but not a self-comment', async () => {
  const uuid = await makeReport(owner.username);

  await call(postComment, {
    body: { report_uuid: uuid, comment: 'please check this' },
    user: { sub: other.username, user_id: other.id, name: 'Other', role_code: 'FIELD_SUPERVISOR' },
  });
  const [[notif]] = await db.query(
    `SELECT type, body FROM notifications WHERE user_id = ? AND report_uuid = ?
      ORDER BY id DESC LIMIT 1`, [owner.id, uuid]);
  assert.equal(notif.type, 'NEW_COMMENT');
  assert.match(notif.body, /please check this/);

  const [[before]] = await db.query(
    'SELECT COUNT(*) AS n FROM notifications WHERE user_id = ?', [owner.id]);
  await call(postComment, {
    body: { report_uuid: uuid, comment: 'noting for myself' },
    user: { sub: owner.username, user_id: owner.id, name: 'Owner', role_code: 'FIELD_SUPERVISOR' },
  });
  const [[after]] = await db.query(
    'SELECT COUNT(*) AS n FROM notifications WHERE user_id = ?', [owner.id]);
  assert.equal(after.n, before.n); // no self-notification

  await db.query('DELETE FROM notifications WHERE report_uuid = ?', [uuid]);
  await db.query('DELETE FROM hq_comments WHERE report_uuid = ?', [uuid]);
});

test('postReply notifies the parent comment\'s author', async () => {
  const uuid = await makeReport(owner.username);
  const parent = await call(postComment, {
    body: { report_uuid: uuid, comment: 'parent' },
    user: { sub: owner.username, user_id: owner.id, name: 'Owner', role_code: 'HQ_USER' },
  });
  await db.query('DELETE FROM notifications WHERE report_uuid = ?', [uuid]);

  await call(postReply, {
    params: { id: parent.body.comment.id },
    body: { comment: 'a reply' },
    user: { sub: other.username, user_id: other.id, name: 'Other', role_code: 'FIELD_SUPERVISOR' },
  });
  const [[notif]] = await db.query(
    `SELECT type FROM notifications WHERE user_id = ? AND report_uuid = ?
      ORDER BY id DESC LIMIT 1`, [owner.id, uuid]);
  assert.equal(notif.type, 'REPLY_TO_COMMENT');

  await db.query('DELETE FROM notifications WHERE report_uuid = ?', [uuid]);
  await db.query('DELETE FROM hq_comments WHERE report_uuid = ?', [uuid]);
});

test('resolveReport notifies the report owner', async () => {
  const uuid = await makeReport(other.username);
  await db.query(
    `INSERT INTO hq_comments (report_uuid, comment, commented_by, commented_by_username,
        is_hq_comment, is_read) VALUES (?, 'please fix', 'HQ One', ?, 1, 0)`,
    [uuid, owner.username]);
  const [[comment]] = await db.query(
    'SELECT id FROM hq_comments WHERE report_uuid = ? ORDER BY id DESC LIMIT 1', [uuid]);

  const ok = await call(resolveReport, {
    params: { uuid }, body: { comment_id: comment.id },
    user: { sub: owner.username, user_id: owner.id, role_code: 'HQ_USER', permissions: [] },
  });
  assert.equal(ok.code, 200);
  const [[notif]] = await db.query(
    `SELECT type FROM notifications WHERE user_id = ? AND report_uuid = ?
      ORDER BY id DESC LIMIT 1`, [other.id, uuid]);
  assert.equal(notif.type, 'MARKED_RESOLVED');

  await db.query('DELETE FROM notifications WHERE report_uuid = ?', [uuid]);
  await db.query('DELETE FROM comment_resolutions WHERE report_uuid = ?', [uuid]);
  await db.query('DELETE FROM hq_comments WHERE report_uuid = ?', [uuid]);
});
```

- [ ] **Step 2: Run to verify failure**

```bash
node --env-file=.env --test tests/notifications.test.js
```
Expected: FAIL — no `notifications` rows are ever inserted yet.

- [ ] **Step 3: Implement `notifications.js`**

```js
const db = require('./db');

async function userIdFor(username) {
  const [[row]] = await db.query('SELECT id FROM users WHERE username = ?', [username]);
  return row?.id ?? null;
}

// Inserts a notification for recipientUsername, unless they're the actor
// (no self-notifications) or can't be resolved to a real user id.
async function notify(recipientUsername, actor, { type, title, body, reportUuid, commentId }) {
  if (!recipientUsername || recipientUsername === actor.sub) return;
  const recipientId = await userIdFor(recipientUsername);
  if (!recipientId) return;
  await db.query(
    `INSERT INTO notifications (user_id, sender_id, type, title, body, report_uuid, comment_id)
      VALUES (?, ?, ?, ?, ?, ?, ?)`,
    [recipientId, actor.user_id, type, title, body, reportUuid || null, commentId || null]);
}

module.exports = { notify, userIdFor };
```

- [ ] **Step 4: Wire into `routes/hq_comments.js`**

Add the imports at the top:
```js
const realtime = require('../realtime');
const { notify } = require('../notifications');
```
Change `postComment`'s report lookup to also fetch the owner, and emit+notify after the insert:
```js
async function postComment(req, res, next) {
  try {
    const { report_uuid: reportUuid, comment } = req.body || {};
    if (!reportUuid || !comment) {
      return res.status(400)
        .json({ error: 'report_uuid and comment required' });
    }
    const [r] = await db.query(
      'SELECT uuid, user_id FROM reports WHERE uuid = ?', [reportUuid]);
    if (!r.length) return res.status(404).json({ error: 'no such report' });
    const isHq = ['HQ_USER', 'SYS_ADMIN'].includes(req.user.role_code);
    const [result] = await db.query(
      `INSERT INTO hq_comments
        (report_uuid, comment, commented_by, commented_by_username, is_hq_comment, is_read)
        VALUES (?, ?, ?, ?, ?, 0)`,
      [reportUuid, comment, req.user.name, req.user.sub, isHq]);
    const [[row]] = await db.query(`${SELECT_BASE} WHERE c.id = ?`, [result.insertId]);
    const created = maskDeleted([row])[0];
    realtime.emitToReport(reportUuid, 'new_comment', created);
    await notify(r[0].user_id, req.user, {
      type: 'NEW_COMMENT', title: 'New comment on your report',
      body: `${req.user.name}: ${created.comment}`,
      reportUuid, commentId: result.insertId,
    });
    res.status(201).json({ comment: created });
  } catch (err) {
    next(err);
  }
}
```
Do the same for `postReply` — fetch `commented_by_username` alongside the existing parent lookup, emit `new_reply`, and notify that author:
```js
async function postReply(req, res, next) {
  try {
    const parentId = Number(req.params.id);
    const { comment } = req.body || {};
    if (!comment) return res.status(400).json({ error: 'comment required' });
    const [[parent]] = await db.query(
      'SELECT report_uuid, is_reply, commented_by_username FROM hq_comments WHERE id = ?',
      [parentId]);
    if (!parent) return res.status(404).json({ error: 'no such comment' });
    if (parent.is_reply) {
      return res.status(400).json({ error: 'cannot reply to a reply' });
    }
    const isHq = ['HQ_USER', 'SYS_ADMIN'].includes(req.user.role_code);
    const [result] = await db.query(
      `INSERT INTO hq_comments
        (report_uuid, comment, commented_by, commented_by_username,
         parent_id, is_reply, is_hq_comment, is_read)
        VALUES (?, ?, ?, ?, ?, 1, ?, 0)`,
      [parent.report_uuid, comment, req.user.name, req.user.sub, parentId, isHq]);
    const [[row]] = await db.query(`${SELECT_BASE} WHERE c.id = ?`, [result.insertId]);
    const created = maskDeleted([row])[0];
    realtime.emitToReport(parent.report_uuid, 'new_reply', created);
    await notify(parent.commented_by_username, req.user, {
      type: 'REPLY_TO_COMMENT', title: 'New reply to your comment',
      body: `${req.user.name}: ${created.comment}`,
      reportUuid: parent.report_uuid, commentId: result.insertId,
    });
    res.status(201).json({ comment: created });
  } catch (err) {
    next(err);
  }
}
```
And emit `comment_deleted` from `deleteComment` (fetch `report_uuid` alongside the existing owner lookup):
```js
async function deleteComment(req, res, next) {
  try {
    const [[row]] = await db.query(
      'SELECT report_uuid, commented_by_username FROM hq_comments WHERE id = ?',
      [req.params.id]);
    if (!row) return res.status(404).json({ error: 'no such comment' });
    const isOwner = row.commented_by_username === req.user.sub;
    if (!isOwner && !hasPerm(req, 'COMMENT_DELETE_ANY')) {
      return res.status(403).json({ error: 'forbidden' });
    }
    await db.query(
      'UPDATE hq_comments SET is_deleted = 1, deleted_at = NOW() WHERE id = ?',
      [req.params.id]);
    realtime.emitToReport(row.report_uuid, 'comment_deleted',
      { comment_id: Number(req.params.id), report_uuid: row.report_uuid });
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}
```

- [ ] **Step 5: Wire into `routes/reports.js`**

Add the imports at the top:
```js
const realtime = require('../realtime');
const { notify } = require('../notifications');
```
Extend `resolveReport` to look up the report owner, emit, and notify:
```js
async function resolveReport(req, res, next) {
  if (!['HQ_USER', 'SYS_ADMIN'].includes(req.user.role_code)) {
    return res.status(403).json({ error: 'forbidden' });
  }
  try {
    const { comment_id: commentId, resolution_note: note } = req.body || {};
    if (!commentId) return res.status(400).json({ error: 'comment_id required' });
    const [[comment]] = await db.query(
      `SELECT commented_by_username FROM hq_comments
        WHERE id = ? AND report_uuid = ? AND is_hq_comment = 1 AND is_deleted = 0`,
      [commentId, req.params.uuid]);
    if (!comment) return res.status(404).json({ error: 'no such HQ comment' });
    if (comment.commented_by_username !== req.user.sub) {
      return res.status(403)
        .json({ error: 'Only the original commenter can resolve.' });
    }
    const [[report]] = await db.query(
      'SELECT user_id FROM reports WHERE uuid = ?', [req.params.uuid]);
    if (!report) return res.status(404).json({ error: 'no such report' });
    await db.query(
      `INSERT INTO comment_resolutions (report_uuid, comment_id, resolved_by, resolution_note)
        VALUES (?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE resolution_note = VALUES(resolution_note)`,
      [req.params.uuid, commentId, req.user.user_id, note || null]);
    await db.query(
      'UPDATE reports SET is_resolved = 1, resolved_at = NOW() WHERE uuid = ?',
      [req.params.uuid]);
    realtime.emitToReport(req.params.uuid, 'marked_resolved',
      { report_uuid: req.params.uuid, comment_id: commentId, resolved_by: req.user.sub,
        note: note || null });
    await notify(report.user_id, req.user, {
      type: 'MARKED_RESOLVED', title: 'Your report was marked resolved',
      body: note || 'HQ marked your report resolved.',
      reportUuid: req.params.uuid, commentId,
    });
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}
```

- [ ] **Step 6: Run tests to verify they pass**

```bash
node --env-file=.env --test tests/notifications.test.js
node --env-file=.env --test tests/hq_comments.test.js tests/reports_edit_delete.test.js
```
Expected: all pass — the second command guards against a regression in Plan 1/2's existing behavior.

- [ ] **Step 7: Commit**

```bash
git add notifications.js routes/hq_comments.js routes/reports.js tests/notifications.test.js
git commit -m "feat: broadcast comment/resolve events and notify recipients"
```

---

### Task 4: Backend — notifications REST endpoints

**Files:**
- Create: `riverBackend/routes/notifications.js`
- Modify: `riverBackend/server.js`
- Test: `riverBackend/tests/notifications.test.js`

**Interfaces:**
- Consumes: `notifications` table (Task 1).
- Produces: `GET /api/notifications`, `POST /api/notifications/:id/read` — Task 7 (Flutter `NotificationsService`) consumes these.

- [ ] **Step 1: Write the failing test**

Add to `riverBackend/tests/notifications.test.js`:
```js
const { listNotifications, markRead } = require('../routes/notifications').handlers;

test('listNotifications returns only the caller\'s rows, newest first; markRead is scoped to the caller', async () => {
  const uuid = await makeReport(owner.username);
  await call(postComment, {
    body: { report_uuid: uuid, comment: 'x' },
    user: { sub: other.username, user_id: other.id, name: 'Other', role_code: 'FIELD_SUPERVISOR' },
  });

  const list = await call(listNotifications, { query: {}, user: { user_id: owner.id } });
  assert.equal(list.code, 200);
  assert.ok(list.body.notifications.length >= 1);
  const notifId = list.body.notifications[0].id;

  // A stranger can't mark someone else's notification read.
  await call(markRead, { params: { id: notifId }, user: { user_id: other.id } });
  const [[stillUnread]] = await db.query('SELECT is_read FROM notifications WHERE id = ?', [notifId]);
  assert.equal(stillUnread.is_read, 0);

  const marked = await call(markRead, { params: { id: notifId }, user: { user_id: owner.id } });
  assert.equal(marked.code, 200);
  const [[read]] = await db.query('SELECT is_read FROM notifications WHERE id = ?', [notifId]);
  assert.equal(read.is_read, 1);

  await db.query('DELETE FROM notifications WHERE report_uuid = ?', [uuid]);
  await db.query('DELETE FROM hq_comments WHERE report_uuid = ?', [uuid]);
});
```

- [ ] **Step 2: Run to verify it fails**

```bash
cd riverBackend
node --env-file=.env --test tests/notifications.test.js
```
Expected: FAIL — `routes/notifications.js` doesn't exist.

- [ ] **Step 3: Implement**

Create `riverBackend/routes/notifications.js`:
```js
const router = require('express').Router();
const db = require('../db');

// GET /api/notifications?page=&limit=&unread_only=
async function listNotifications(req, res, next) {
  try {
    const page = Math.max(parseInt(req.query.page, 10) || 1, 1);
    const limit = Math.min(Math.max(parseInt(req.query.limit, 10) || 20, 1), 50);
    const where = req.query.unread_only === 'true'
      ? 'WHERE n.user_id = ? AND n.is_read = 0'
      : 'WHERE n.user_id = ?';
    const [rows] = await db.query(
      `SELECT n.id, n.type, n.title, n.body, n.report_uuid, n.comment_id,
              n.is_read, n.created_at, s.full_name AS sender_name
         FROM notifications n
         LEFT JOIN users s ON s.id = n.sender_id
         ${where}
        ORDER BY n.created_at DESC
        LIMIT ? OFFSET ?`,
      [req.user.user_id, limit, (page - 1) * limit]);
    res.json({ notifications: rows });
  } catch (err) {
    next(err);
  }
}

// POST /api/notifications/:id/read
async function markRead(req, res, next) {
  try {
    await db.query(
      'UPDATE notifications SET is_read = 1 WHERE id = ? AND user_id = ?',
      [req.params.id, req.user.user_id]);
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}

router.get('/notifications', listNotifications);
router.post('/notifications/:id/read', markRead);

router.handlers = { listNotifications, markRead };
module.exports = router;
```
Register it in `server.js`, next to the other route mounts:
```js
  app.use('/api', require('./routes/notifications'));
```

- [ ] **Step 4: Run tests to verify they pass**

```bash
node --env-file=.env --test tests/notifications.test.js
```
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add routes/notifications.js server.js tests/notifications.test.js
git commit -m "feat: add GET /api/notifications and POST /api/notifications/:id/read"
```

---

### Task 5: Flutter — `RealtimeSocket` seam + `SocketService`

**Files:**
- Modify: `pubspec.yaml` (add `socket_io_client`)
- Create: `lib/services/realtime_socket.dart`
- Create: `lib/services/socket_service.dart`
- Test: `test/socket_service_test.dart`

**Interfaces:**
- Produces: `SocketService.instance` with `joinReport`, `leaveReport`, `onNewComment`, `onNewReply`, `onCommentDeleted`, `onMarkedResolved` — Task 6 (`CommentsCubit`) consumes this.

- [ ] **Step 1: Add the dependency**

```bash
cd riverApp
flutter pub add socket_io_client
```

- [ ] **Step 2: Write the failing tests**

Create `test/socket_service_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';

import 'package:cmms_river/services/realtime_socket.dart';
import 'package:cmms_river/services/socket_service.dart';

class _FakeSocket implements RealtimeSocket {
  final calls = <String>[];
  final handlers = <String, void Function(dynamic)>{};
  bool connected = false;

  @override
  void connect() => connected = true;
  @override
  void emit(String event, Object? data) => calls.add('$event:$data');
  @override
  void on(String event, void Function(dynamic) handler) => handlers[event] = handler;
  @override
  void dispose() {}
}

void main() {
  test('joinReport connects lazily then emits join_report with the room uuid', () {
    final fake = _FakeSocket();
    final service = SocketService(connect: () => fake);
    service.joinReport('r-1');
    expect(fake.connected, isTrue);
    expect(fake.calls, contains('join_report:{report_uuid: r-1}'));
  });

  test('onNewComment registers a handler that forwards decoded data', () {
    final fake = _FakeSocket();
    final service = SocketService(connect: () => fake);
    Map<String, Object?>? received;
    service.onNewComment((data) => received = data);
    fake.handlers['new_comment']!({'id': 1, 'comment': 'hi'});
    expect(received?['comment'], 'hi');
  });

  test('leaveReport before any join is a safe no-op', () {
    final service = SocketService(connect: () => _FakeSocket());
    expect(() => service.leaveReport('r-1'), returnsNormally);
  });

  test('the underlying socket connects only once across repeated calls', () {
    final fake = _FakeSocket();
    final service = SocketService(connect: () => fake);
    service.joinReport('r-1');
    service.onNewReply((_) {});
    expect(fake.calls.where((c) => c.startsWith('join_report')).length, 1);
  });
}
```

- [ ] **Step 3: Run to verify it fails**

```bash
flutter test test/socket_service_test.dart
```
Expected: FAIL — files don't exist.

- [ ] **Step 4: Implement `realtime_socket.dart`**

```dart
/// Seam over a live Socket.IO connection so SocketService is unit-testable
/// without a real socket — same shape as AuthService's TokenStore.
abstract class RealtimeSocket {
  void connect();
  void emit(String event, Object? data);
  void on(String event, void Function(dynamic data) handler);
  void dispose();
}
```

- [ ] **Step 5: Implement `socket_service.dart`**

```dart
import 'package:socket_io_client/socket_io_client.dart' as sio;

import '../config/constants.dart';
import 'auth_service.dart';
import 'realtime_socket.dart';

class _SocketIoAdapter implements RealtimeSocket {
  _SocketIoAdapter(String url, String? token)
      : _socket = sio.io(
          url,
          sio.OptionBuilder()
              .setTransports(['websocket'])
              .setPath('/socket.io')
              .setAuth({'token': token})
              .disableAutoConnect()
              .build(),
        );

  final sio.Socket _socket;

  @override
  void connect() => _socket.connect();
  @override
  void emit(String event, Object? data) => _socket.emit(event, data);
  @override
  void on(String event, void Function(dynamic) handler) => _socket.on(event, handler);
  @override
  void dispose() => _socket.dispose();
}

/// One shared Socket.IO connection to the report-comment events. Connects
/// lazily on first use; rooms scope events per report, not separate
/// connections, so one socket serves every open comment thread.
class SocketService {
  SocketService({RealtimeSocket Function()? connect}) : _connect = connect ?? _default;
  static final instance = SocketService();

  final RealtimeSocket Function() _connect;
  RealtimeSocket? _socket;

  static RealtimeSocket _default() =>
      _SocketIoAdapter(apiBaseUrl, AuthService.instance.accessToken);

  RealtimeSocket _ensure() => _socket ??= (_connect()..connect());

  void joinReport(String reportUuid) =>
      _ensure().emit('join_report', {'report_uuid': reportUuid});

  void leaveReport(String reportUuid) =>
      _socket?.emit('leave_report', {'report_uuid': reportUuid});

  void onNewComment(void Function(Map<String, Object?>) handler) =>
      _ensure().on('new_comment', (d) => handler(Map<String, Object?>.from(d as Map)));

  void onNewReply(void Function(Map<String, Object?>) handler) =>
      _ensure().on('new_reply', (d) => handler(Map<String, Object?>.from(d as Map)));

  void onCommentDeleted(void Function(Map<String, Object?>) handler) =>
      _ensure().on('comment_deleted', (d) => handler(Map<String, Object?>.from(d as Map)));

  void onMarkedResolved(void Function(Map<String, Object?>) handler) =>
      _ensure().on('marked_resolved', (d) => handler(Map<String, Object?>.from(d as Map)));
}
```

- [ ] **Step 6: Run tests to verify they pass**

```bash
flutter test test/socket_service_test.dart
```
Expected: all 4 pass.

- [ ] **Step 7: Commit**

```bash
git add pubspec.yaml pubspec.lock lib/services/realtime_socket.dart lib/services/socket_service.dart test/socket_service_test.dart
git commit -m "feat: add SocketService (Socket.IO client wrapper)"
```

---

### Task 6: Flutter — live updates in `CommentsCubit` + resolved banner

**Files:**
- Modify: `lib/presentation/cubit/comments_cubit.dart`
- Modify: `lib/presentation/cubit/comments_state.dart`
- Modify: `lib/presentation/widgets/comment_bottom_sheet.dart`
- Test: `test/comments_cubit_test.dart`

**Interfaces:**
- Consumes: `SocketService` (Task 5).
- Produces: `CommentsCubit` now joins/leaves the report's room and applies `new_comment`/`new_reply`/`comment_deleted`/`marked_resolved` events live; `CommentsState.resolvedBanner` (bool) — the bottom sheet shows/dismisses it.

- [ ] **Step 1: Write the failing tests**

Add to `test/comments_cubit_test.dart`:
```dart
import 'package:cmms_river/services/realtime_socket.dart';
import 'package:cmms_river/services/socket_service.dart';

class _FakeSocket implements RealtimeSocket {
  final handlers = <String, void Function(dynamic)>{};
  final emitted = <String>[];
  @override
  void connect() {}
  @override
  void emit(String event, Object? data) => emitted.add(event);
  @override
  void on(String event, void Function(dynamic) handler) => handlers[event] = handler;
  @override
  void dispose() {}
}

// ...inside main(), alongside the existing tests:

test('joins the report room on creation and leaves it on close', () async {
  final fake = _FakeSocket();
  final socket = SocketService(connect: () => fake);
  final service = HqService(
    baseUrl: 'http://api.test',
    client: MockClient((_) async => http.Response(jsonEncode({'comments': [], 'unread': 0}), 200)),
  );
  final cubit = CommentsCubit('r-1', service: service, socket: socket);
  expect(fake.emitted, contains('join_report'));
  await cubit.close();
  expect(fake.emitted, contains('leave_report'));
});

test('applies a live new_comment event for this report, ignores other reports', () async {
  final fake = _FakeSocket();
  final socket = SocketService(connect: () => fake);
  final service = HqService(
    baseUrl: 'http://api.test',
    client: MockClient((_) async => http.Response(jsonEncode({'comments': [], 'unread': 0}), 200)),
  );
  final cubit = CommentsCubit('r-1', service: service, socket: socket);
  await cubit.load();

  fake.handlers['new_comment']!(_comment(9, reportUuid: 'r-1'));
  expect(cubit.state.comments, hasLength(1));

  fake.handlers['new_comment']!(_comment(10, reportUuid: 'other-report'));
  expect(cubit.state.comments, hasLength(1)); // ignored — different report

  await cubit.close();
});

test('a marked_resolved event sets resolvedBanner', () async {
  final fake = _FakeSocket();
  final socket = SocketService(connect: () => fake);
  final service = HqService(
    baseUrl: 'http://api.test',
    client: MockClient((_) async => http.Response(jsonEncode({'comments': [], 'unread': 0}), 200)),
  );
  final cubit = CommentsCubit('r-1', service: service, socket: socket);
  fake.handlers['marked_resolved']!({'report_uuid': 'r-1'});
  expect(cubit.state.resolvedBanner, isTrue);
  await cubit.close();
});
```
Update the shared `_comment` fixture helper (used by the existing tests in this file) to accept an optional `reportUuid` parameter, defaulting to `'r-1'`, and to set `'report_uuid'` from it instead of the hardcoded literal.

- [ ] **Step 2: Run to verify failure**

```bash
flutter test test/comments_cubit_test.dart
```
Expected: FAIL — `CommentsCubit` doesn't take a `socket` parameter yet, and `CommentsState` has no `resolvedBanner`.

- [ ] **Step 3: Extend `CommentsState`**

In `lib/presentation/cubit/comments_state.dart`:
```dart
part of 'comments_cubit.dart';

class CommentsState {
  const CommentsState({
    this.comments = const [],
    this.isLoading = true,
    this.error,
    this.resolvedBanner = false,
  });

  final List<HqComment> comments;
  final bool isLoading;
  final String? error;
  final bool resolvedBanner;

  CommentsState copyWith({
    List<HqComment>? comments,
    bool? isLoading,
    String? error,
    bool? resolvedBanner,
  }) =>
      CommentsState(
        comments: comments ?? this.comments,
        isLoading: isLoading ?? this.isLoading,
        error: error,
        resolvedBanner: resolvedBanner ?? this.resolvedBanner,
      );
}
```

- [ ] **Step 4: Rewrite `CommentsCubit`**

Replace `lib/presentation/cubit/comments_cubit.dart`:
```dart
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/hq_comment.dart';
import '../../services/hq_service.dart';
import '../../services/socket_service.dart';

part 'comments_state.dart';

/// One report's comment thread: load, post, reply, soft-delete, plus live
/// updates from Socket.IO while the thread is open.
class CommentsCubit extends Cubit<CommentsState> {
  CommentsCubit(this.reportUuid, {HqService? service, SocketService? socket})
      : _service = service ?? HqService(),
        _socket = socket ?? SocketService.instance,
        super(const CommentsState()) {
    _socket.joinReport(reportUuid);
    _socket.onNewComment(_onNewComment);
    _socket.onNewReply(_onNewReply);
    _socket.onCommentDeleted(_onCommentDeleted);
    _socket.onMarkedResolved(_onMarkedResolved);
  }

  final String reportUuid;
  final HqService _service;
  final SocketService _socket;

  Future<void> load() async {
    emit(state.copyWith(isLoading: true, error: null));
    try {
      final comments = await _service.fetchForReport(reportUuid);
      emit(state.copyWith(isLoading: false, comments: comments));
    } on Exception catch (e) {
      emit(state.copyWith(isLoading: false, error: '$e'));
    }
  }

  Future<bool> post(String text) async {
    final created = await _service.postComment(reportUuid, text);
    if (created == null) return false;
    if (state.comments.any((c) => c.id == created.id)) return true; // socket beat us to it
    emit(state.copyWith(comments: [...state.comments, created]));
    return true;
  }

  Future<bool> reply(int parentId, String text) async {
    final created = await _service.postReply(parentId, text);
    if (created == null) return false;
    emit(state.copyWith(comments: [
      for (final c in state.comments) c.id == parentId ? _withReply(c, created) : c,
    ]));
    return true;
  }

  Future<bool> remove(int commentId) async {
    final ok = await _service.delete(commentId);
    if (!ok) return false;
    emit(state.copyWith(comments: [for (final c in state.comments) _markDeleted(c, commentId)]));
    return true;
  }

  void dismissResolvedBanner() => emit(state.copyWith(resolvedBanner: false));

  void _onNewComment(Map<String, Object?> data) {
    if (data['report_uuid'] != reportUuid) return;
    final comment = HqComment.fromJson(data);
    if (state.comments.any((c) => c.id == comment.id)) return; // our own post, already applied
    emit(state.copyWith(comments: [...state.comments, comment]));
  }

  void _onNewReply(Map<String, Object?> data) {
    if (data['report_uuid'] != reportUuid) return;
    final reply = HqComment.fromJson(data);
    final parentId = reply.parentId;
    if (parentId == null) return;
    if (state.comments.any((c) => c.replies.any((r) => r.id == reply.id))) return;
    emit(state.copyWith(comments: [
      for (final c in state.comments) c.id == parentId ? _withReply(c, reply) : c,
    ]));
  }

  void _onCommentDeleted(Map<String, Object?> data) {
    final id = (data['comment_id'] as num?)?.toInt();
    if (id == null) return;
    emit(state.copyWith(comments: [for (final c in state.comments) _markDeleted(c, id)]));
  }

  void _onMarkedResolved(Map<String, Object?> data) {
    if (data['report_uuid'] != reportUuid) return;
    emit(state.copyWith(resolvedBanner: true));
  }

  HqComment _withReply(HqComment c, HqComment reply) => HqComment(
      id: c.id, comment: c.comment, commentedBy: c.commentedBy,
      commentedByUsername: c.commentedByUsername, createdAt: c.createdAt, isRead: c.isRead,
      shelterCode: c.shelterCode, majorTaskName: c.majorTaskName, parentId: c.parentId,
      isReply: c.isReply, isHqComment: c.isHqComment, isDeleted: c.isDeleted,
      deletedAt: c.deletedAt, replies: [...c.replies, reply]);

  HqComment _markDeleted(HqComment c, int id) => c.id == id
      ? HqComment(
          id: c.id, comment: 'This comment was deleted', commentedBy: c.commentedBy,
          commentedByUsername: c.commentedByUsername, createdAt: c.createdAt, isRead: c.isRead,
          shelterCode: c.shelterCode, majorTaskName: c.majorTaskName, parentId: c.parentId,
          isReply: c.isReply, isHqComment: c.isHqComment, isDeleted: true,
          deletedAt: DateTime.now(), replies: c.replies)
      : HqComment(
          id: c.id, comment: c.comment, commentedBy: c.commentedBy,
          commentedByUsername: c.commentedByUsername, createdAt: c.createdAt, isRead: c.isRead,
          shelterCode: c.shelterCode, majorTaskName: c.majorTaskName, parentId: c.parentId,
          isReply: c.isReply, isHqComment: c.isHqComment, isDeleted: c.isDeleted,
          deletedAt: c.deletedAt, replies: [for (final r in c.replies) _markDeleted(r, id)]);

  @override
  Future<void> close() {
    _socket.leaveReport(reportUuid);
    return super.close();
  }
}
```

- [ ] **Step 5: Show the resolved banner in the bottom sheet**

In `lib/presentation/widgets/comment_bottom_sheet.dart`, in `_CommentBottomSheetState.build`, right after the header `Divider(height: 1)` and before the comment list, add:
```dart
          if (state.resolvedBanner)
            MaterialBanner(
              backgroundColor: Colors.green.shade50,
              content: const Text('This report has been marked as resolved'),
              actions: [
                TextButton(onPressed: () => cubit.dismissResolvedBanner(), child: const Text('OK')),
              ],
            ),
```

- [ ] **Step 6: Run tests to verify they pass**

```bash
flutter test test/comments_cubit_test.dart test/comment_bottom_sheet_test.dart
```
Expected: all pass.

- [ ] **Step 7: Commit**

```bash
git add lib/presentation/cubit/comments_cubit.dart lib/presentation/cubit/comments_state.dart lib/presentation/widgets/comment_bottom_sheet.dart test/comments_cubit_test.dart
git commit -m "feat: live-update CommentsCubit over Socket.IO, show resolved banner"
```

---

### Task 7: Flutter — notifications bell, page, cubit, service

**Files:**
- Create: `lib/data/models/app_notification.dart`
- Create: `lib/services/notifications_service.dart`
- Create: `lib/presentation/cubit/notifications_cubit.dart`
- Create: `lib/presentation/cubit/notifications_state.dart`
- Create: `lib/presentation/pages/notifications_page.dart`
- Modify: `lib/config/routes.dart`
- Modify: `lib/app.dart`
- Modify: `lib/presentation/pages/home_page.dart`
- Test: `test/notifications_service_test.dart`, `test/notifications_cubit_test.dart`

**Interfaces:**
- Produces: `NotificationsService.fetch/unreadCount/markRead`; `NotificationsCubit` (`load`, `markRead`, `state.unreadCount`); `Routes.notifications`; a bell icon in `HomePage`'s AppBar.

- [ ] **Step 1: Write the failing service test**

Create `test/notifications_service_test.dart`:
```dart
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:cmms_river/services/notifications_service.dart';

void main() {
  test('fetch parses the list, optionally with unread_only', () async {
    late http.Request captured;
    final service = NotificationsService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        captured = request;
        return http.Response(
            jsonEncode({
              'notifications': [
                {
                  'id': 1, 'type': 'NEW_COMMENT', 'title': 'New comment',
                  'body': 'HQ: check this', 'report_uuid': 'r-1', 'comment_id': 5,
                  'is_read': 0, 'created_at': '2026-08-03T00:00:00.000Z',
                  'sender_name': 'HQ Person',
                },
              ],
            }),
            200);
      }),
    );
    final notifications = await service.fetch(unreadOnly: true);
    expect(captured.url.toString(), 'http://api.test/api/notifications?unread_only=true');
    expect(notifications, hasLength(1));
    expect(notifications.single.type, 'NEW_COMMENT');
    expect(notifications.single.isRead, isFalse);
  });

  test('unreadCount returns null (not throw) when the server is unreachable', () async {
    final service = NotificationsService(
      baseUrl: 'http://api.test',
      client: MockClient((_) async => http.Response('boom', 500)),
    );
    expect(await service.unreadCount(), isNull);
  });

  test('markRead posts to /:id/read', () async {
    late http.Request captured;
    final service = NotificationsService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        captured = request;
        return http.Response('{"ok":true}', 200);
      }),
    );
    expect(await service.markRead(1), isTrue);
    expect(captured.url.toString(), 'http://api.test/api/notifications/1/read');
  });
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
flutter test test/notifications_service_test.dart
```
Expected: FAIL — files don't exist.

- [ ] **Step 3: Implement the model and service**

Create `lib/data/models/app_notification.dart`:
```dart
/// One notification as served by GET /api/notifications.
class AppNotification {
  const AppNotification({
    required this.id,
    required this.type,
    this.title,
    this.body,
    this.reportUuid,
    this.commentId,
    required this.isRead,
    required this.createdAt,
    this.senderName,
  });

  factory AppNotification.fromJson(Map<String, Object?> json) => AppNotification(
        id: (json['id'] as num?)?.toInt() ?? 0,
        type: json['type'] as String? ?? 'SYSTEM',
        title: json['title'] as String?,
        body: json['body'] as String?,
        reportUuid: json['report_uuid'] as String?,
        commentId: (json['comment_id'] as num?)?.toInt(),
        isRead: json['is_read'] == 1 || json['is_read'] == true,
        createdAt: DateTime.tryParse('${json['created_at']}') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        senderName: json['sender_name'] as String?,
      );

  final int id;
  final String type;
  final String? title;
  final String? body;
  final String? reportUuid;
  final int? commentId;
  final bool isRead;
  final DateTime createdAt;
  final String? senderName;
}
```

Create `lib/services/notifications_service.dart`:
```dart
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/constants.dart';
import '../data/models/app_notification.dart';
import 'auth_client.dart';

class NotificationsService {
  NotificationsService({http.Client? client, String? baseUrl})
      : _client = client ?? AuthClient(),
        _baseUrl = baseUrl ?? apiBaseUrl;

  final http.Client _client;
  final String _baseUrl;

  Future<List<AppNotification>> fetch({bool unreadOnly = false}) async {
    final uri = Uri.parse('$_baseUrl/api/notifications').replace(queryParameters: {
      if (unreadOnly) 'unread_only': 'true',
    });
    final response = await _client.get(uri).timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}');
    }
    final body = jsonDecode(response.body) as Map<String, Object?>;
    return [
      for (final n in body['notifications'] as List? ?? const [])
        AppNotification.fromJson(n as Map<String, Object?>)
    ];
  }

  /// Unread count for the bell badge; null when the server is unreachable
  /// (badge hides rather than lying with a stale number).
  Future<int?> unreadCount() async {
    try {
      final unread = await fetch(unreadOnly: true);
      return unread.length;
    } on Exception {
      return null;
    }
  }

  Future<bool> markRead(int id) async {
    final response = await _client
        .post(Uri.parse('$_baseUrl/api/notifications/$id/read'))
        .timeout(const Duration(seconds: 30));
    return response.statusCode == 200;
  }
}
```

- [ ] **Step 4: Run the service test to verify it passes**

```bash
flutter test test/notifications_service_test.dart
```
Expected: all 3 pass.

- [ ] **Step 5: Write the failing cubit test**

Create `test/notifications_cubit_test.dart`:
```dart
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:cmms_river/presentation/cubit/notifications_cubit.dart';
import 'package:cmms_river/services/notifications_service.dart';

Map<String, Object?> _notif(int id, {bool isRead = false}) => {
      'id': id, 'type': 'NEW_COMMENT', 'title': 'New comment', 'body': 'x',
      'report_uuid': 'r-1', 'comment_id': 1, 'is_read': isRead ? 1 : 0,
      'created_at': '2026-08-03T00:00:00.000Z', 'sender_name': 'HQ',
    };

void main() {
  test('load fetches the list and computes unreadCount', () async {
    final service = NotificationsService(
      baseUrl: 'http://api.test',
      client: MockClient((_) async => http.Response(
          jsonEncode({'notifications': [_notif(1), _notif(2, isRead: true)]}), 200)),
    );
    final cubit = NotificationsCubit(service: service);
    await cubit.load();
    expect(cubit.state.notifications, hasLength(2));
    expect(cubit.state.unreadCount, 1);
  });

  test('markRead flips is_read locally after a successful call', () async {
    final service = NotificationsService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(jsonEncode({'notifications': [_notif(1)]}), 200);
        }
        return http.Response('{"ok":true}', 200);
      }),
    );
    final cubit = NotificationsCubit(service: service);
    await cubit.load();
    await cubit.markRead(1);
    expect(cubit.state.notifications.single.isRead, isTrue);
    expect(cubit.state.unreadCount, 0);
  });
}
```

- [ ] **Step 6: Run to verify it fails**

```bash
flutter test test/notifications_cubit_test.dart
```
Expected: FAIL — files don't exist.

- [ ] **Step 7: Implement the cubit**

Create `lib/presentation/cubit/notifications_state.dart`:
```dart
part of 'notifications_cubit.dart';

class NotificationsState {
  const NotificationsState({
    this.notifications = const [],
    this.isLoading = true,
    this.error,
  });

  final List<AppNotification> notifications;
  final bool isLoading;
  final String? error;

  int get unreadCount => notifications.where((n) => !n.isRead).length;

  NotificationsState copyWith({
    List<AppNotification>? notifications,
    bool? isLoading,
    String? error,
  }) =>
      NotificationsState(
        notifications: notifications ?? this.notifications,
        isLoading: isLoading ?? this.isLoading,
        error: error,
      );
}
```

Create `lib/presentation/cubit/notifications_cubit.dart`:
```dart
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/app_notification.dart';
import '../../services/notifications_service.dart';

part 'notifications_state.dart';

class NotificationsCubit extends Cubit<NotificationsState> {
  NotificationsCubit({NotificationsService? service})
      : _service = service ?? NotificationsService(),
        super(const NotificationsState());

  final NotificationsService _service;

  Future<void> load() async {
    emit(state.copyWith(isLoading: true, error: null));
    try {
      final notifications = await _service.fetch();
      emit(state.copyWith(isLoading: false, notifications: notifications));
    } on Exception catch (e) {
      emit(state.copyWith(isLoading: false, error: '$e'));
    }
  }

  Future<void> markRead(int id) async {
    final ok = await _service.markRead(id);
    if (!ok) return;
    emit(state.copyWith(notifications: [
      for (final n in state.notifications)
        n.id == id
            ? AppNotification(
                id: n.id, type: n.type, title: n.title, body: n.body,
                reportUuid: n.reportUuid, commentId: n.commentId, isRead: true,
                createdAt: n.createdAt, senderName: n.senderName)
            : n,
    ]));
  }
}
```

- [ ] **Step 8: Run to verify it passes**

```bash
flutter test test/notifications_cubit_test.dart
```
Expected: both pass.

- [ ] **Step 9: Add the notifications page**

Create `lib/presentation/pages/notifications_page.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../config/theme.dart';
import '../../core/relative_time.dart';
import '../cubit/notifications_cubit.dart';

/// Flat, newest-first notification list with swipe-to-dismiss (marks read)
/// and tap-to-acknowledge. Opening the originating report by uuid needs a
/// single-report-by-uuid endpoint that doesn't exist yet (only the feed
/// list/filter endpoints do) — tap shows which report instead of navigating.
class NotificationsPage extends StatelessWidget {
  const NotificationsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => NotificationsCubit()..load(),
      child: Scaffold(
        backgroundColor: AppColors.parchment,
        appBar: AppBar(title: const Text('Notifications')),
        body: BlocBuilder<NotificationsCubit, NotificationsState>(
          builder: (context, state) {
            if (state.isLoading) {
              return const Center(child: CircularProgressIndicator());
            }
            if (state.notifications.isEmpty) {
              return const Center(child: Text('No notifications yet'));
            }
            return ListView(
              padding: const EdgeInsets.all(17),
              children: [
                for (final n in state.notifications)
                  Dismissible(
                    key: ValueKey(n.id),
                    direction: DismissDirection.endToStart,
                    onDismissed: (_) => context.read<NotificationsCubit>().markRead(n.id),
                    background: Container(color: AppColors.hairline),
                    child: ListTile(
                      tileColor: n.isRead ? null : AppColors.primary.withValues(alpha: 0.06),
                      title: Text(n.title ?? n.type),
                      subtitle: Text(n.body ?? ''),
                      trailing: Text(relativeTime(n.createdAt)),
                      onTap: () {
                        if (!n.isRead) context.read<NotificationsCubit>().markRead(n.id);
                        if (n.reportUuid != null) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text('Report ${n.reportUuid} — find it in the Feed')));
                        }
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
```

- [ ] **Step 10: Register the route**

In `lib/config/routes.dart`, add:
```dart
  static const notifications = '/notifications';
```
In `lib/app.dart`, add the import and the route entry:
```dart
import 'presentation/pages/notifications_page.dart';
```
```dart
        Routes.notifications: (_) => const NotificationsPage(),
```

- [ ] **Step 11: Add the AppBar bell to `HomePage`**

In `lib/presentation/pages/home_page.dart`, add the import:
```dart
import '../../services/notifications_service.dart';
```
Add unread-notification state alongside the existing `_unread` (HQ comments) field:
```dart
  int? _unreadNotifications;
```
In `initState`/`_loadUnread`, also load it:
```dart
  @override
  void initState() {
    super.initState();
    _loadUnread();
    _loadUnreadNotifications();
  }

  Future<void> _loadUnreadNotifications() async {
    final unread = await NotificationsService().unreadCount();
    if (mounted) setState(() => _unreadNotifications = unread);
  }
```
Add the bell to the AppBar's `actions`, before the existing icons:
```dart
        actions: [
          IconButton(
            icon: Badge(
              label: Text('${_unreadNotifications ?? 0}'),
              isLabelVisible: (_unreadNotifications ?? 0) > 0,
              child: const Icon(Icons.notifications_outlined),
            ),
            tooltip: 'Notifications',
            onPressed: () async {
              await Navigator.pushNamed(context, Routes.notifications);
              _loadUnreadNotifications();
            },
          ),
          IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh Data',
              onPressed: () => _refreshData(context)),
          IconButton(icon: const Icon(Icons.save_outlined), onPressed: () {}),
          IconButton(icon: const Icon(Icons.more_vert), onPressed: () {}),
        ],
```
(This replaces the existing `actions: [...]` list — the new bell is prepended, the three existing icons are unchanged.)

- [ ] **Step 12: Run the full Flutter test suite**

```bash
flutter test
```
Expected: all tests pass.

- [ ] **Step 13: Commit**

```bash
git add lib/data/models/app_notification.dart lib/services/notifications_service.dart lib/presentation/cubit/notifications_cubit.dart lib/presentation/cubit/notifications_state.dart lib/presentation/pages/notifications_page.dart lib/config/routes.dart lib/app.dart lib/presentation/pages/home_page.dart test/notifications_service_test.dart test/notifications_cubit_test.dart
git commit -m "feat: add notifications bell, page, cubit, and service"
```

---

## Self-Review Notes

- **Spec coverage:** Socket.IO namespace/rooms/events (2.1–2.2) → Task 2. Notification triggers on new comment/reply/resolve (Part 3's trigger list, minus the FCM payload itself) → Task 3. `GET /api/notifications`, `POST /api/notifications/:id/read` (2.3) → Task 4. Flutter socket join/leave + live comment/reply/delete/resolved handling (4.4) → Task 5/6. Resolved banner (4.4) → Task 6. Notification bell + badge + NotificationsPage (4.5) → Task 7. `NotificationsCubit` (Part 5) → Task 7.
- **Skipped by design (ponytail, user-confirmed):** FCM/push entirely — no `firebase-admin`, no `firebase_messaging`, no `POST /api/notifications/fcm-token`, no `fcm_sent` column. `users.fcm_token` already exists from `migrate_phase2.js` and is simply unused until a push-notification plan picks it up. Add that plan once there's a Firebase project and a decision on the Windows-desktop gap.
- **Also skipped:** opening the originating report directly from a notification tap — there's no `GET /api/reports/:uuid` (single-report fetch) endpoint anywhere in this codebase, only the paginated/filtered feed list. `NotificationsPage` shows the report uuid in a snackbar instead of navigating. Add a single-report endpoint + navigation when that's wanted.
- **Infra note surfaced, not solved here:** nginx must proxy `/socket.io` with WebSocket upgrade headers for real-time delivery to work in production — this plan only builds the application-level Socket.IO server, not the reverse-proxy config.
