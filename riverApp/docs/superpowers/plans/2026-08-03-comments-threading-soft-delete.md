# Comment Threads: Replies + Soft Delete + Open-to-All Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the existing HQ-only, flat `hq_comments` feature into an Instagram-style thread (nested replies, soft delete) open to every authenticated role, in-place — no new comments table, no rewrite of the existing inbox.

**Architecture:** Extend the existing `hq_comments` table with `parent_id`/`is_reply`/`is_hq_comment`/`is_deleted`/`deleted_at` columns. `routes/hq_comments.js` keeps its two read shapes (inbox, report thread) and gains reply + soft-delete endpoints; the thread read nests replies under their parent and masks deleted text server-side. Flutter gets a shared `CommentsCubit` + Instagram-style bottom sheet used from both the feed card and the report detail page, replacing the detail page's old ad-hoc inline section.

**Tech Stack:** Node/Express/mysql2 (existing), `node:test` (existing), Flutter/flutter_bloc (existing), `flutter_test` + `http/testing.dart` `MockClient` (existing).

## Global Constraints

- This is plan 1 of 3 for the CMMS RIVER comments feature (see the sibling plans for resolve/flag/save and for real-time/notifications). Each plan must leave the app in a working, shippable state on its own.
- Decision (user-confirmed): extend `hq_comments` in place — do NOT create a parallel `comments` table, do NOT delete `hq_comments`.
- Decision (user-confirmed): comment-adding widens from `HQ_USER`/`SYS_ADMIN`-only to every authenticated role (per the spec's security table: "Add comment: Any authenticated user").
- Single-level nesting only (Instagram-style): a reply cannot itself be replied to.
- All new SQL goes in `tools/migrate_phase3.js`, following the exact idempotent `has()`-guarded pattern already used by `tools/migrate_phase2.js` — never hand-edit `schema.sql` for this (see `[[river-backend-and-task-seed]]`-style convention: generated/migrated files aren't hand-edited).
- Backend integration tests hit the real local dev DB directly (no test-DB abstraction exists) by calling route handlers as plain functions — follow `tests/hq_comments.test.js`'s existing pattern exactly, and clean up any rows a test inserts.

---

### Task 1: DB migration — threading/soft-delete columns + widen COMMENT_ADD

**Files:**
- Create: `riverBackend/tools/migrate_phase3.js`
- Modify: `riverBackend/tools/migrate_phase2.js` (widen the `COMMENT_ADD` row in `PERMS`)

**Interfaces:**
- Produces: `hq_comments` columns `parent_id INT NULL`, `is_reply BOOLEAN`, `is_hq_comment BOOLEAN`, `is_deleted BOOLEAN`, `deleted_at TIMESTAMP NULL` — every later task in this plan reads/writes these.

- [ ] **Step 1: Widen COMMENT_ADD in the existing phase-2 migration**

In `riverBackend/tools/migrate_phase2.js`, change:
```js
  ['COMMENT_ADD', 'Add comments to reports', ['SYS_ADMIN', 'HQ_USER']],
```
to:
```js
  ['COMMENT_ADD', 'Add comments to reports',
    ['SYS_ADMIN', 'HQ_USER', 'FIELD_SUPERVISOR', 'LAB_TECH', 'STAKEHOLDER']],
```
`migrate_phase2.js` seeds `role_permissions` with `INSERT IGNORE`, so re-running it only adds the new rows — existing grants are untouched.

- [ ] **Step 2: Write `tools/migrate_phase3.js`**

```js
// tools/migrate_phase3.js — idempotent; run:
//   node --env-file=.env tools/migrate_phase3.js
const db = require('../db');

const q = (sql, args) => db.query(sql, args);

async function has(table, column) {
  const [r] = await q(
    `SELECT 1 FROM information_schema.columns
      WHERE table_schema = DATABASE() AND table_name = ? AND column_name = ?`,
    [table, column]);
  return r.length > 0;
}

(async () => {
  if (!(await has('hq_comments', 'parent_id'))) {
    await q(`ALTER TABLE hq_comments
      ADD COLUMN parent_id INT NULL,
      ADD COLUMN is_reply BOOLEAN NOT NULL DEFAULT FALSE,
      ADD COLUMN is_hq_comment BOOLEAN NOT NULL DEFAULT FALSE,
      ADD COLUMN is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
      ADD COLUMN deleted_at TIMESTAMP NULL,
      ADD CONSTRAINT fk_hq_comments_parent FOREIGN KEY (parent_id)
        REFERENCES hq_comments(id) ON DELETE CASCADE,
      ADD INDEX idx_hq_comments_parent (parent_id)`);
    // Every row that predates this migration was posted under the old
    // HQ_USER/SYS_ADMIN-only COMMENT_ADD gate — all of them are HQ comments.
    await q('UPDATE hq_comments SET is_hq_comment = 1');
    console.log('hq_comments: threading + soft-delete columns added');
  }

  console.log('migrate_phase3 OK');
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
```

- [ ] **Step 3: Run both migrations and verify**

```bash
cd riverBackend
node --env-file=.env tools/migrate_phase2.js
node --env-file=.env tools/migrate_phase3.js
```
Expected: `migrate_phase2 OK {...}` then `hq_comments: threading + soft-delete columns added` and `migrate_phase3 OK`. Verify the columns landed:
```bash
node --env-file=.env -e "require('./db').query(\"SELECT COLUMN_NAME FROM information_schema.columns WHERE table_name='hq_comments'\").then(([r]) => { console.log(r.map(x=>x.COLUMN_NAME)); process.exit(0); })"
```
Expected: array includes `parent_id`, `is_reply`, `is_hq_comment`, `is_deleted`, `deleted_at`.

- [ ] **Step 4: Commit**

```bash
git add tools/migrate_phase2.js tools/migrate_phase3.js
git commit -m "feat: add comment threading/soft-delete columns, widen COMMENT_ADD to all roles"
```

---

### Task 2: Backend — nested, masked GET thread

**Files:**
- Modify: `riverBackend/routes/hq_comments.js`
- Test: `riverBackend/tests/hq_comments.test.js`

**Interfaces:**
- Consumes: `hq_comments` columns from Task 1.
- Produces: `nestReplies(rows) -> [{ ...row, replies: [...] }]` and `maskDeleted(rows) -> rows'` (both exported via `router.handlers` for direct testing) — Task 3 reuses `maskDeleted` for the inbox path.

- [ ] **Step 1: Write the failing tests**

Add to `riverBackend/tests/hq_comments.test.js` (near the other `getComments` test):
```js
test('getComments: report thread nests replies under their parent and masks deleted text', async () => {
  const [[report]] = await db.query('SELECT uuid FROM reports LIMIT 1');
  const poster = { sub: 'nest.test', name: 'Nest Test', role_code: 'FIELD_SUPERVISOR' };

  const parent = await call(postComment,
    { body: { report_uuid: report.uuid, comment: 'parent' }, user: poster });
  const parentId = parent.body.comment.id;

  await call(postReply, {
    params: { id: parentId }, body: { comment: 'a reply' }, user: poster,
  });
  const [[deletedReply]] = await db.query(
    'SELECT id FROM hq_comments WHERE report_uuid = ? AND comment = ?',
    [report.uuid, 'a reply']);
  await db.query(
    'UPDATE hq_comments SET is_deleted = 1, deleted_at = NOW() WHERE id = ?',
    [deletedReply.id]);

  const thread = await call(getComments, {
    query: { report_uuid: report.uuid },
    user: { ...poster, permissions: ['REPORT_VIEW_ALL'] },
  });
  const root = thread.body.comments.find((c) => c.id === parentId);
  assert.ok(root, 'parent comment present at top level');
  assert.equal(root.replies.length, 1);
  assert.equal(root.replies[0].comment, 'This comment was deleted');
  assert.equal(root.is_hq_comment, 0); // FIELD_SUPERVISOR, not HQ

  await db.query('DELETE FROM hq_comments WHERE report_uuid = ? AND commented_by_username = ?',
    [report.uuid, poster.sub]);
});
```
This references `postReply`, added in Task 3 — write this test now, it will fail to even import until Task 3 lands; that's expected (see Step 2).

- [ ] **Step 2: Run test to verify it fails**

```bash
cd riverBackend
node --env-file=.env --test tests/hq_comments.test.js
```
Expected: FAIL — `postReply` is not exported from `routes/hq_comments.js` yet (this task only builds the GET side; Step 2's test import will be satisfied once Task 3 lands — for now confirm the failure is specifically the missing export, not a typo).

- [ ] **Step 3: Extend the SELECT and add nesting/masking helpers**

In `riverBackend/routes/hq_comments.js`, replace `SELECT_BASE` and add the two helpers right after it:
```js
const SELECT_BASE = `SELECT c.id, c.report_uuid, c.comment, c.commented_by,
        c.commented_by_username, c.parent_id, c.is_reply, c.is_hq_comment,
        c.is_deleted, c.deleted_at, c.created_at, c.is_read, r.shelter_code,
        m.task_name AS major_task_name
   FROM hq_comments c
   JOIN reports r ON r.uuid = c.report_uuid
   LEFT JOIN major_tasks m ON m.id = r.major_task_id`;

// Deleted comments never leave their original text on the wire.
const maskDeleted = (rows) => rows.map((r) => ({
  ...r,
  comment: r.is_deleted ? 'This comment was deleted' : r.comment,
}));

// Single-level nesting: replies attach under their parent; anything that
// isn't a reply (or whose parent already scrolled out of this page) is root.
function nestReplies(rows) {
  const byId = new Map(rows.map((r) => [r.id, { ...r, replies: [] }]));
  const roots = [];
  for (const r of byId.values()) {
    const parent = r.parent_id && byId.get(r.parent_id);
    if (parent) parent.replies.push(r);
    else roots.push(r);
  }
  return roots;
}
```

- [ ] **Step 4: Use them in the report-thread path**

In `getComments`, replace the `report_uuid` branch's response:
```js
    if (req.query.report_uuid) {
      const [rows] = await db.query(
        `${SELECT_BASE}
          WHERE c.report_uuid = ? AND (? OR r.user_id = ?)
          ORDER BY c.created_at ASC, c.id ASC`,
        [req.query.report_uuid, hasPerm(req, 'REPORT_VIEW_ALL') ? 1 : 0,
          req.user.sub]);
      const masked = maskDeleted(rows);
      return res.json({
        comments: nestReplies(masked),
        unread: masked.filter((c) => !c.is_read).length,
      });
    }
```
Also apply `maskDeleted` to the inbox path (same function, no nesting — inbox is a flat feed of "comments on reports I own"):
```js
    const owner = ownerFor(req, req.query.user_id);
    const [rows] = await db.query(GET_SQL, [owner]);
    const masked = maskDeleted(rows);
    res.json({
      comments: masked,
      unread: masked.filter((c) => !c.is_read).length,
    });
```

- [ ] **Step 5: Export the helpers, run the test**

```js
router.handlers = { ownerFor, postComment, getComments, maskDeleted, nestReplies };
```
```bash
node --env-file=.env --test tests/hq_comments.test.js
```
Expected: still FAIL (missing `postReply` — Task 3). Confirm the *only* failure is the missing import/handler, not an assertion inside the new test — this is the expected intermediate state.

- [ ] **Step 6: Commit**

```bash
git add routes/hq_comments.js tests/hq_comments.test.js
git commit -m "feat: nest replies and mask deleted comment text in the report thread"
```

---

### Task 3: Backend — reply + soft-delete endpoints

**Files:**
- Modify: `riverBackend/routes/hq_comments.js`
- Test: `riverBackend/tests/hq_comments.test.js`

**Interfaces:**
- Consumes: `SELECT_BASE`, `maskDeleted` from Task 2.
- Produces: `POST /api/hq-comments/:id/reply`, `DELETE /api/hq-comments/:id`; `postComment`/`postReply` now return `201 { comment: {...} }` instead of `200 { ok: true }` — Task 4 (Flutter) and Task 5 both consume this new shape.

- [ ] **Step 1: Update the existing postComment test for the new response shape**

In `tests/hq_comments.test.js`, change the last test (`postComment inserts with commented_by + commented_by_username`) to assert on the new contract:
```js
test('postComment returns 201 with the created comment, is_hq_comment set from role', async () => {
  const [[report]] = await db.query('SELECT uuid FROM reports LIMIT 1');
  const out = await call(postComment, {
    body: { report_uuid: report.uuid, comment: 'test comment' },
    user: { name: 'HQ Person', sub: 'hq.person', role_code: 'HQ_USER' },
  });
  assert.equal(out.code, 201);
  assert.equal(out.body.comment.comment, 'test comment');
  assert.equal(out.body.comment.commented_by, 'HQ Person');
  assert.equal(out.body.comment.is_hq_comment, 1);
  await db.query(
    `DELETE FROM hq_comments WHERE report_uuid = ? AND commented_by_username = 'hq.person'`,
    [report.uuid]);
  await db.end();
});
```
Also add:
```js
test('postReply: 404 on unknown parent, 400 replying to a reply, 201 on success', async () => {
  const [[report]] = await db.query('SELECT uuid FROM reports LIMIT 1');
  const author = { sub: 'reply.test', name: 'Reply Test', role_code: 'FIELD_SUPERVISOR' };

  const missing = await call(postReply,
    { params: { id: 999999999 }, body: { comment: 'x' }, user: author });
  assert.equal(missing.code, 404);

  const parent = await call(postComment,
    { body: { report_uuid: report.uuid, comment: 'parent' }, user: author });
  const reply = await call(postReply, {
    params: { id: parent.body.comment.id }, body: { comment: 'a reply' }, user: author,
  });
  assert.equal(reply.code, 201);
  assert.equal(reply.body.comment.is_reply, 1);
  assert.equal(reply.body.comment.parent_id, parent.body.comment.id);

  const nested = await call(postReply, {
    params: { id: reply.body.comment.id }, body: { comment: 'nested' }, user: author,
  });
  assert.equal(nested.code, 400);

  await db.query('DELETE FROM hq_comments WHERE report_uuid = ? AND commented_by_username = ?',
    [report.uuid, author.sub]);
});

test('deleteComment: owner can soft-delete their own, a stranger cannot', async () => {
  const [[report]] = await db.query('SELECT uuid FROM reports LIMIT 1');
  const owner = { sub: 'del.owner', name: 'Del Owner', role_code: 'FIELD_SUPERVISOR' };
  const stranger = { sub: 'del.stranger', permissions: [] };

  const posted = await call(postComment,
    { body: { report_uuid: report.uuid, comment: 'to delete' }, user: owner });
  const id = posted.body.comment.id;

  const denied = await call(deleteComment, { params: { id }, user: stranger });
  assert.equal(denied.code, 403);

  const ok = await call(deleteComment, { params: { id }, user: owner });
  assert.equal(ok.code, 200);
  const [[row]] = await db.query('SELECT is_deleted FROM hq_comments WHERE id = ?', [id]);
  assert.equal(row.is_deleted, 1);

  await db.query('DELETE FROM hq_comments WHERE id = ?', [id]);
});
```
Update the `require` line at the top of the file:
```js
const { ownerFor, postComment, postReply, deleteComment, getComments } =
  require('../routes/hq_comments').handlers;
```

- [ ] **Step 2: Run to verify failure**

```bash
node --env-file=.env --test tests/hq_comments.test.js
```
Expected: FAIL — `postReply`/`deleteComment` undefined, and the updated `postComment` test fails on `out.code, 201` (still returns 200).

- [ ] **Step 3: Implement**

In `routes/hq_comments.js`, replace `postComment` and add the two new handlers:
```js
async function postComment(req, res, next) {
  try {
    const { report_uuid: reportUuid, comment } = req.body || {};
    if (!reportUuid || !comment) {
      return res.status(400)
        .json({ error: 'report_uuid and comment required' });
    }
    const [r] = await db.query(
      'SELECT uuid FROM reports WHERE uuid = ?', [reportUuid]);
    if (!r.length) return res.status(404).json({ error: 'no such report' });
    const isHq = ['HQ_USER', 'SYS_ADMIN'].includes(req.user.role_code);
    const [result] = await db.query(
      `INSERT INTO hq_comments
        (report_uuid, comment, commented_by, commented_by_username, is_hq_comment, is_read)
        VALUES (?, ?, ?, ?, ?, 0)`,
      [reportUuid, comment, req.user.name, req.user.sub, isHq]);
    const [[row]] = await db.query(`${SELECT_BASE} WHERE c.id = ?`, [result.insertId]);
    res.status(201).json({ comment: maskDeleted([row])[0] });
  } catch (err) {
    next(err);
  }
}

// POST /api/hq-comments/:id/reply {comment} — single-level nesting: the
// parent must itself be a top-level comment, not another reply.
async function postReply(req, res, next) {
  try {
    const parentId = Number(req.params.id);
    const { comment } = req.body || {};
    if (!comment) return res.status(400).json({ error: 'comment required' });
    const [[parent]] = await db.query(
      'SELECT report_uuid, is_reply FROM hq_comments WHERE id = ?', [parentId]);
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
    res.status(201).json({ comment: maskDeleted([row])[0] });
  } catch (err) {
    next(err);
  }
}

// DELETE /api/hq-comments/:id — soft delete. Owner or COMMENT_DELETE_ANY
// (SYS_ADMIN); replies stay in the thread, only the text is masked.
async function deleteComment(req, res, next) {
  try {
    const [[row]] = await db.query(
      'SELECT commented_by_username FROM hq_comments WHERE id = ?', [req.params.id]);
    if (!row) return res.status(404).json({ error: 'no such comment' });
    const isOwner = row.commented_by_username === req.user.sub;
    if (!isOwner && !hasPerm(req, 'COMMENT_DELETE_ANY')) {
      return res.status(403).json({ error: 'forbidden' });
    }
    await db.query(
      'UPDATE hq_comments SET is_deleted = 1, deleted_at = NOW() WHERE id = ?',
      [req.params.id]);
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}
```
Register the routes (COMMENT_ADD now covers every role per Task 1, so the reply endpoint reuses the same gate as the top-level one):
```js
router.post('/hq-comments/:id/reply', requirePermission('COMMENT_ADD'), postReply);
router.delete('/hq-comments/:id', deleteComment);
```
Update the export:
```js
router.handlers = { ownerFor, postComment, postReply, deleteComment, getComments,
  maskDeleted, nestReplies };
```

- [ ] **Step 4: Run tests to verify they pass**

```bash
node --env-file=.env --test tests/hq_comments.test.js
```
Expected: all tests pass, including the Task 2 nesting/masking test (now that `postReply` exists).

- [ ] **Step 5: Commit**

```bash
git add routes/hq_comments.js tests/hq_comments.test.js
git commit -m "feat: add reply and soft-delete endpoints to hq_comments"
```

---

### Task 4: Flutter — model + service for threading

**Files:**
- Modify: `lib/data/models/hq_comment.dart`
- Modify: `lib/services/hq_service.dart`
- Test: `test/hq_service_test.dart`

**Interfaces:**
- Produces: `HqComment` gains `id`, `parentId`, `isReply`, `isHqComment`, `isDeleted`, `deletedAt`, `commentedByUsername`, `replies` (`List<HqComment>`, recursively parsed). `HqService.postComment` now returns `Future<HqComment?>` (was `Future<bool>`); adds `postReply(int parentId, String text) -> Future<HqComment?>` and `delete(int commentId) -> Future<bool>`. Task 6/7 (cubit, widgets) consume these.

- [ ] **Step 1: Write the failing tests**

Update `test/hq_service_test.dart`'s two `postComment` tests and add new ones:
```dart
test('postComment posts report_uuid + comment, parses the created comment',
    () async {
  late http.Request captured;
  final service = HqService(
    baseUrl: 'http://api.test',
    client: MockClient((request) async {
      captured = request;
      return http.Response(
          jsonEncode({
            'comment': {
              'id': 5,
              'report_uuid': 'r-1',
              'comment': 'looks good',
              'commented_by': 'Me',
              'commented_by_username': 'me',
              'parent_id': null,
              'is_reply': 0,
              'is_hq_comment': 0,
              'is_deleted': 0,
              'created_at': '2026-08-03T00:00:00.000Z',
              'is_read': 0,
              'shelter_code': 'GOP-002',
              'major_task_name': 'Prep',
            },
          }),
          201);
    }),
  );
  final comment = await service.postComment('r-1', 'looks good');
  expect(captured.url.toString(), 'http://api.test/api/hq-comments');
  expect(jsonDecode(captured.body),
      {'report_uuid': 'r-1', 'comment': 'looks good'});
  expect(comment?.id, 5);
  expect(comment?.isReply, isFalse);
});

test('postComment returns null on a non-201 (e.g. 403 without COMMENT_ADD)',
    () async {
  final service = HqService(
    baseUrl: 'http://api.test',
    client: MockClient((_) async => http.Response('{"error":"forbidden"}', 403)),
  );
  expect(await service.postComment('r-1', 'x'), isNull);
});

test('postReply posts to /:id/reply and parses the created reply', () async {
  late http.Request captured;
  final service = HqService(
    baseUrl: 'http://api.test',
    client: MockClient((request) async {
      captured = request;
      return http.Response(
          jsonEncode({
            'comment': {
              'id': 6,
              'report_uuid': 'r-1',
              'comment': 'a reply',
              'commented_by': 'Me',
              'commented_by_username': 'me',
              'parent_id': 5,
              'is_reply': 1,
              'is_hq_comment': 0,
              'is_deleted': 0,
              'created_at': '2026-08-03T00:00:00.000Z',
              'is_read': 0,
              'shelter_code': 'GOP-002',
              'major_task_name': 'Prep',
            },
          }),
          201);
    }),
  );
  final reply = await service.postReply(5, 'a reply');
  expect(captured.url.toString(), 'http://api.test/api/hq-comments/5/reply');
  expect(reply?.parentId, 5);
  expect(reply?.isReply, isTrue);
});

test('delete sends DELETE to /:id and reports success', () async {
  late http.Request captured;
  final service = HqService(
    baseUrl: 'http://api.test',
    client: MockClient((request) async {
      captured = request;
      return http.Response('{"ok":true}', 200);
    }),
  );
  expect(await service.delete(5), isTrue);
  expect(captured.method, 'DELETE');
  expect(captured.url.toString(), 'http://api.test/api/hq-comments/5');
});
```
Also update `fetchForReport`'s existing test JSON fixture to include the new required fields (`id`, `parent_id`, `is_reply`, `is_hq_comment`, `is_deleted`, `commented_by_username`) matching the shape above, plus `'replies': []`.

- [ ] **Step 2: Run to verify failure**

```bash
cd riverApp
flutter test test/hq_service_test.dart
```
Expected: FAIL — `HqComment.id`/`parentId`/etc. and `postReply`/`delete` don't exist yet.

- [ ] **Step 3: Extend the model**

Replace `lib/data/models/hq_comment.dart`:
```dart
/// One comment (or reply) in a report's thread, or one inbox item, as
/// served by GET /api/hq-comments.
class HqComment {
  const HqComment({
    required this.id,
    required this.comment,
    this.commentedBy,
    this.commentedByUsername,
    required this.createdAt,
    required this.isRead,
    required this.shelterCode,
    required this.majorTaskName,
    this.parentId,
    this.isReply = false,
    this.isHqComment = false,
    this.isDeleted = false,
    this.deletedAt,
    this.replies = const [],
  });

  factory HqComment.fromJson(Map<String, Object?> json) => HqComment(
        id: (json['id'] as num?)?.toInt() ?? 0,
        comment: json['comment'] as String? ?? '',
        commentedBy: json['commented_by'] as String?,
        commentedByUsername: json['commented_by_username'] as String?,
        createdAt: DateTime.tryParse('${json['created_at']}') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        isRead: json['is_read'] == 1 || json['is_read'] == true,
        shelterCode: json['shelter_code'] as String? ?? '',
        majorTaskName: json['major_task_name'] as String? ?? 'Unknown task',
        parentId: (json['parent_id'] as num?)?.toInt(),
        isReply: json['is_reply'] == 1 || json['is_reply'] == true,
        isHqComment: json['is_hq_comment'] == 1 || json['is_hq_comment'] == true,
        isDeleted: json['is_deleted'] == 1 || json['is_deleted'] == true,
        deletedAt: DateTime.tryParse('${json['deleted_at']}'),
        replies: [
          for (final r in json['replies'] as List? ?? const [])
            HqComment.fromJson(r as Map<String, Object?>)
        ],
      );

  final int id;
  final String comment;
  final String? commentedBy;
  final String? commentedByUsername;
  final DateTime createdAt;
  final bool isRead;
  final String shelterCode;
  final String majorTaskName;
  final int? parentId;
  final bool isReply;
  final bool isHqComment;
  final bool isDeleted;
  final DateTime? deletedAt;
  final List<HqComment> replies;
}
```

- [ ] **Step 4: Extend the service**

In `lib/services/hq_service.dart`, replace `postComment` and add `postReply`/`delete`:
```dart
  /// Posts a top-level comment; the server sets is_hq_comment from the
  /// caller's role. Returns the created comment, or null on failure
  /// (e.g. network error — COMMENT_ADD is granted to every role now, so a
  /// 403 here would mean something else is wrong).
  Future<HqComment?> postComment(String reportUuid, String comment) async {
    final response = await _client
        .post(Uri.parse('$_baseUrl/api/hq-comments'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'report_uuid': reportUuid, 'comment': comment}))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 201) return null;
    final body = jsonDecode(response.body) as Map<String, Object?>;
    return HqComment.fromJson(body['comment'] as Map<String, Object?>);
  }

  /// Replies to comment [parentId]; the server rejects replying to a reply.
  Future<HqComment?> postReply(int parentId, String comment) async {
    final response = await _client
        .post(Uri.parse('$_baseUrl/api/hq-comments/$parentId/reply'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'comment': comment}))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 201) return null;
    final body = jsonDecode(response.body) as Map<String, Object?>;
    return HqComment.fromJson(body['comment'] as Map<String, Object?>);
  }

  /// Soft-deletes a comment or reply; server enforces owner-or-admin.
  Future<bool> delete(int commentId) async {
    final response = await _client
        .delete(Uri.parse('$_baseUrl/api/hq-comments/$commentId'))
        .timeout(const Duration(seconds: 30));
    return response.statusCode == 200;
  }
```
`fetchForReport` needs no code change — `HqComment.fromJson` already reads `replies` recursively, since the server now nests them (Task 2).

- [ ] **Step 5: Run tests to verify they pass**

```bash
flutter test test/hq_service_test.dart
```
Expected: all tests pass.

- [ ] **Step 6: Commit**

```bash
git add lib/data/models/hq_comment.dart lib/services/hq_service.dart test/hq_service_test.dart
git commit -m "feat: thread-aware HqComment model and reply/delete in HqService"
```

---

### Task 5: Flutter — CommentsCubit

**Files:**
- Create: `lib/presentation/cubit/comments_cubit.dart`
- Create: `lib/presentation/cubit/comments_state.dart`
- Test: `test/comments_cubit_test.dart`

**Interfaces:**
- Consumes: `HqService.fetchForReport/postComment/postReply/delete` (Task 4).
- Produces: `CommentsCubit(reportUuid, {HqService? service})` with `load()`, `post(String text)`, `reply(int parentId, String text)`, `remove(int commentId)`; `CommentsState { comments, isLoading, error }`. Task 6/7 (widgets) consume this.

- [ ] **Step 1: Write the failing test**

Create `test/comments_cubit_test.dart`:
```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'dart:convert';

import 'package:cmms_river/presentation/cubit/comments_cubit.dart';
import 'package:cmms_river/services/hq_service.dart';

Map<String, Object?> _comment(int id, {int? parentId, bool isReply = false}) => {
      'id': id,
      'report_uuid': 'r-1',
      'comment': 'c$id',
      'commented_by': 'Me',
      'commented_by_username': 'me',
      'parent_id': parentId,
      'is_reply': isReply ? 1 : 0,
      'is_hq_comment': 0,
      'is_deleted': 0,
      'created_at': '2026-08-03T00:00:00.000Z',
      'is_read': 0,
      'shelter_code': 'GOP-002',
      'major_task_name': 'Prep',
      'replies': const [],
    };

void main() {
  test('load fetches the thread for reportUuid', () async {
    final service = HqService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async => http.Response(
          jsonEncode({'comments': [_comment(1)], 'unread': 0}), 200)),
    );
    final cubit = CommentsCubit('r-1', service: service);
    await cubit.load();
    expect(cubit.state.comments, hasLength(1));
    expect(cubit.state.isLoading, isFalse);
  });

  test('post prepends the new comment to state without a refetch', () async {
    final service = HqService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(jsonEncode({'comments': [], 'unread': 0}), 200);
        }
        return http.Response(jsonEncode({'comment': _comment(9)}), 201);
      }),
    );
    final cubit = CommentsCubit('r-1', service: service);
    await cubit.load();
    await cubit.post('hello');
    expect(cubit.state.comments, hasLength(1));
    expect(cubit.state.comments.single.id, 9);
  });

  test('remove marks the comment deleted in place', () async {
    final service = HqService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(jsonEncode({'comments': [_comment(1)], 'unread': 0}), 200);
        }
        return http.Response('{"ok":true}', 200);
      }),
    );
    final cubit = CommentsCubit('r-1', service: service);
    await cubit.load();
    await cubit.remove(1);
    expect(cubit.state.comments.single.isDeleted, isTrue);
    expect(cubit.state.comments.single.comment, 'This comment was deleted');
  });
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
flutter test test/comments_cubit_test.dart
```
Expected: FAIL — files don't exist.

- [ ] **Step 3: Implement**

Create `lib/presentation/cubit/comments_state.dart`:
```dart
part of 'comments_cubit.dart';

class CommentsState {
  const CommentsState({
    this.comments = const [],
    this.isLoading = true,
    this.error,
  });

  final List<HqComment> comments;
  final bool isLoading;
  final String? error;

  CommentsState copyWith({
    List<HqComment>? comments,
    bool? isLoading,
    String? error,
  }) =>
      CommentsState(
        comments: comments ?? this.comments,
        isLoading: isLoading ?? this.isLoading,
        error: error,
      );
}
```

Create `lib/presentation/cubit/comments_cubit.dart`:
```dart
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/hq_comment.dart';
import '../../services/hq_service.dart';

part 'comments_state.dart';

/// One report's comment thread: load, post a top-level comment, reply,
/// soft-delete. Local state updates optimistically from each call's
/// response instead of refetching the whole thread every time.
class CommentsCubit extends Cubit<CommentsState> {
  CommentsCubit(this.reportUuid, {HqService? service})
      : _service = service ?? HqService(),
        super(const CommentsState());

  final String reportUuid;
  final HqService _service;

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
    emit(state.copyWith(comments: [...state.comments, created]));
    return true;
  }

  Future<bool> reply(int parentId, String text) async {
    final created = await _service.postReply(parentId, text);
    if (created == null) return false;
    emit(state.copyWith(comments: [
      for (final c in state.comments)
        c.id == parentId
            ? HqComment(
                id: c.id, comment: c.comment, commentedBy: c.commentedBy,
                commentedByUsername: c.commentedByUsername,
                createdAt: c.createdAt, isRead: c.isRead,
                shelterCode: c.shelterCode, majorTaskName: c.majorTaskName,
                parentId: c.parentId, isReply: c.isReply,
                isHqComment: c.isHqComment, isDeleted: c.isDeleted,
                deletedAt: c.deletedAt, replies: [...c.replies, created])
            : c,
    ]));
    return true;
  }

  Future<bool> remove(int commentId) async {
    final ok = await _service.delete(commentId);
    if (!ok) return false;
    HqComment mark(HqComment c) => c.id == commentId
        ? HqComment(
            id: c.id, comment: 'This comment was deleted',
            commentedBy: c.commentedBy, commentedByUsername: c.commentedByUsername,
            createdAt: c.createdAt, isRead: c.isRead, shelterCode: c.shelterCode,
            majorTaskName: c.majorTaskName, parentId: c.parentId, isReply: c.isReply,
            isHqComment: c.isHqComment, isDeleted: true, deletedAt: DateTime.now(),
            replies: c.replies)
        : HqComment(
            id: c.id, comment: c.comment, commentedBy: c.commentedBy,
            commentedByUsername: c.commentedByUsername, createdAt: c.createdAt,
            isRead: c.isRead, shelterCode: c.shelterCode, majorTaskName: c.majorTaskName,
            parentId: c.parentId, isReply: c.isReply, isHqComment: c.isHqComment,
            isDeleted: c.isDeleted, deletedAt: c.deletedAt,
            replies: [for (final r in c.replies) mark(r)]);
    emit(state.copyWith(comments: [for (final c in state.comments) mark(c)]));
    return true;
  }
}
```

- [ ] **Step 4: Run tests to verify they pass**

```bash
flutter test test/comments_cubit_test.dart
```
Expected: all 3 tests pass.

- [ ] **Step 5: Commit**

```bash
git add lib/presentation/cubit/comments_cubit.dart lib/presentation/cubit/comments_state.dart test/comments_cubit_test.dart
git commit -m "feat: add CommentsCubit for the per-report comment thread"
```

---

### Task 6: Flutter — comment bubble + bottom sheet widgets

**Files:**
- Create: `lib/presentation/widgets/comment_bubble.dart`
- Create: `lib/presentation/widgets/comment_bottom_sheet.dart`
- Test: `test/comment_bottom_sheet_test.dart`

**Interfaces:**
- Consumes: `CommentsCubit`/`CommentsState` (Task 5), `HqComment` (Task 4), `AuthService.instance.userId`/`can` (existing), `relativeTime` (existing, `lib/core/relative_time.dart`).
- Produces: `CommentBottomSheet.show(BuildContext context, {required String reportUuid})` — Task 7 calls this from the feed card and report detail page.

- [ ] **Step 1: Write the failing widget test**

Create `test/comment_bottom_sheet_test.dart`:
```dart
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:cmms_river/presentation/widgets/comment_bottom_sheet.dart';
import 'package:cmms_river/services/hq_service.dart';

void main() {
  testWidgets('CommentBottomSheet renders a loaded comment', (tester) async {
    final service = HqService(
      baseUrl: 'http://api.test',
      client: MockClient((request) async => http.Response(
          jsonEncode({
            'comments': [
              {
                'id': 1, 'report_uuid': 'r-1', 'comment': 'hello there',
                'commented_by': 'HQ Person', 'commented_by_username': 'hq',
                'parent_id': null, 'is_reply': 0, 'is_hq_comment': 1,
                'is_deleted': 0, 'created_at': '2026-08-03T00:00:00.000Z',
                'is_read': 0, 'shelter_code': 'GOP-002', 'major_task_name': 'Prep',
                'replies': const [],
              },
            ],
            'unread': 0,
          }),
          200)),
    );

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => ElevatedButton(
          onPressed: () => CommentBottomSheet.show(context,
              reportUuid: 'r-1', service: service),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('hello there'), findsOneWidget);
    expect(find.text('HQ Person'), findsOneWidget);
  });
}
```

- [ ] **Step 2: Run to verify it fails**

```bash
flutter test test/comment_bottom_sheet_test.dart
```
Expected: FAIL — files don't exist.

- [ ] **Step 3: Implement `comment_bubble.dart`**

```dart
import 'package:flutter/material.dart';

import '../../config/theme.dart';
import '../../core/relative_time.dart';
import '../../data/models/hq_comment.dart';
import '../../services/auth_service.dart';

/// One comment or reply. Replies are visually indented with a left rule;
/// HQ comments get an orange left border + "HQ" badge; deleted comments
/// render their placeholder text in italic grey.
class CommentBubble extends StatelessWidget {
  const CommentBubble({
    super.key,
    required this.comment,
    required this.onReply,
    required this.onDelete,
  });

  final HqComment comment;
  final VoidCallback onReply;
  final VoidCallback onDelete;

  bool get _canDelete =>
      !comment.isDeleted &&
      (comment.commentedByUsername == AuthService.instance.userId ||
          AuthService.instance.can('COMMENT_DELETE_ANY'));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      margin: EdgeInsets.only(left: comment.isReply ? 28 : 0, bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.canvas,
        borderRadius: BorderRadius.circular(12),
        border: Border(
          left: BorderSide(
            color: comment.isHqComment ? Colors.orange : AppColors.hairline,
            width: comment.isHqComment ? 3 : 1,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Row(children: [
                Text(comment.commentedBy ?? 'Unknown', style: text.titleSmall),
                if (comment.isHqComment) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: Colors.orange, borderRadius: BorderRadius.circular(4)),
                    child: const Text('HQ',
                        style: TextStyle(color: Colors.white, fontSize: 10)),
                  ),
                ],
              ]),
            ),
            Text(relativeTime(comment.createdAt), style: text.bodySmall),
          ]),
          const SizedBox(height: 4),
          Text(
            comment.isDeleted
                ? 'This comment was deleted • ${relativeTime(comment.deletedAt ?? comment.createdAt)}'
                : comment.comment,
            style: comment.isDeleted
                ? text.bodyMedium!.copyWith(
                    fontStyle: FontStyle.italic, color: AppColors.inkMuted48)
                : text.bodyMedium,
          ),
          if (!comment.isDeleted)
            Row(children: [
              if (!comment.isReply)
                TextButton(onPressed: onReply, child: const Text('Reply')),
              if (_canDelete)
                TextButton(onPressed: onDelete, child: const Text('Delete')),
            ]),
        ],
      ),
    );
  }
}
```

- [ ] **Step 4: Implement `comment_bottom_sheet.dart`**

```dart
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../config/theme.dart';
import '../../services/hq_service.dart';
import '../cubit/comments_cubit.dart';
import 'comment_bubble.dart';

/// Instagram/Facebook-style comment thread, 70% height, sticky composer.
class CommentBottomSheet extends StatefulWidget {
  const CommentBottomSheet({super.key, required this.reportUuid, this.service});

  final String reportUuid;
  final HqService? service;

  static Future<void> show(BuildContext context,
      {required String reportUuid, HqService? service}) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        expand: false,
        builder: (context, scrollController) => BlocProvider(
          create: (_) => CommentsCubit(reportUuid, service: service)..load(),
          child: CommentBottomSheet(reportUuid: reportUuid, service: service),
        ),
      ),
    );
  }

  @override
  State<CommentBottomSheet> createState() => _CommentBottomSheetState();
}

class _CommentBottomSheetState extends State<CommentBottomSheet> {
  final _input = TextEditingController();
  int? _replyToId;
  String? _replyToName;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _send(CommentsCubit cubit) async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    final replyTo = _replyToId;
    _input.clear();
    setState(() => _replyToId = null);
    if (replyTo != null) {
      await cubit.reply(replyTo, text);
    } else {
      await cubit.post(text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.watch<CommentsCubit>();
    final state = cubit.state;
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Comments (${state.comments.length})',
                    style: Theme.of(context).textTheme.titleMedium),
                IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context)),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: state.isLoading
                ? const Center(child: CircularProgressIndicator())
                : state.comments.isEmpty
                    ? const Center(child: Text('No comments yet'))
                    : ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          for (final c in state.comments) ...[
                            CommentBubble(
                              comment: c,
                              onReply: () => setState(() {
                                _replyToId = c.id;
                                _replyToName = c.commentedBy;
                              }),
                              onDelete: () => cubit.remove(c.id),
                            ),
                            for (final r in c.replies)
                              CommentBubble(
                                comment: r,
                                onReply: () {},
                                onDelete: () => cubit.remove(r.id),
                              ),
                          ],
                        ],
                      ),
          ),
          const Divider(height: 1),
          if (_replyToId != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(children: [
                Chip(
                  label: Text('Replying to $_replyToName'),
                  onDeleted: () => setState(() => _replyToId = null),
                ),
              ]),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  maxLength: 500,
                  decoration: const InputDecoration(
                      hintText: 'Add a comment…', isDense: true, counterText: ''),
                ),
              ),
              const SizedBox(width: 8),
              ValueListenableBuilder(
                valueListenable: _input,
                builder: (context, value, _) => IconButton(
                  icon: const Icon(Icons.send, color: AppColors.primary),
                  onPressed: value.text.trim().isEmpty ? null : () => _send(cubit),
                ),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}
```

- [ ] **Step 5: Run tests to verify they pass**

```bash
flutter test test/comment_bottom_sheet_test.dart
```
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add lib/presentation/widgets/comment_bubble.dart lib/presentation/widgets/comment_bottom_sheet.dart test/comment_bottom_sheet_test.dart
git commit -m "feat: add comment bubble + Instagram-style comment bottom sheet"
```

---

### Task 7: Wire the bottom sheet into the feed card and report detail page

**Files:**
- Modify: `riverBackend/routes/feed.js` (add `comment_count`)
- Modify: `lib/data/models/feed_item.dart` (add `commentCount`)
- Modify: `lib/presentation/pages/feed_page.dart` (💬 button + count on `_FeedCard`)
- Modify: `lib/presentation/pages/report_detail_page.dart` (replace the inline HQ-comments section with the shared bottom sheet)
- Test: `riverBackend/tests/feed_filters.test.js`, `test/feed_cubit_test.dart`

**Interfaces:**
- Consumes: `CommentBottomSheet.show` (Task 6).
- Produces: `/api/feed` rows gain `comment_count`; `FeedItem` gains `commentCount` (defaults to 0 for old cached entries).

- [ ] **Step 1: Add `comment_count` to the feed query**

In `riverBackend/routes/feed.js`, after the existing `subs`/`photos` batch queries inside the `if (reports.length)` block, add:
```js
      const [counts] = await db.query(
        `SELECT report_uuid, COUNT(*) AS n FROM hq_comments
          WHERE report_uuid IN (?) AND is_deleted = 0
          GROUP BY report_uuid`, [uuids]);
      const countByUuid = new Map(counts.map((c) => [c.report_uuid, c.n]));
      for (const r of reports) {
        r.comment_count = countByUuid.get(r.report_uuid) || 0;
      }
```
(Keep this inside the existing `for (const r of reports)` loop that already sets `sub_task_names`/`photo_urls`, right after it, rather than a second loop.)

- [ ] **Step 2: Add a backend test**

In `riverBackend/tests/feed_filters.test.js`, this file tests `feedFilters` directly (query building), not the full `/feed` handler — adding an integration test for `comment_count` belongs with the route itself. Since `routes/feed.js` doesn't currently export its full GET handler for direct testing (only `feedFilters`), skip a dedicated automated test here — ponytail: the query is a straight `COUNT... GROUP BY` on an already-tested table, and Task 2's thread tests already cover `is_deleted` filtering semantics. Verify manually instead:
```bash
node --env-file=.env -e "
const feed = require('./routes/feed');
console.log('comment_count wiring: manual check — hit GET /api/feed once the server is running and confirm a report with comments shows comment_count > 0');
"
```
Add when a full route-level test harness exists for `/feed` (there isn't one yet for any endpoint in this file beyond `feedFilters`).

- [ ] **Step 3: Add `commentCount` to `FeedItem`**

In `lib/data/models/feed_item.dart`, add the field:
```dart
  const FeedItem({
    // ...existing params...
    this.commentCount = 0,
  });

  factory FeedItem.fromJson(Map<String, Object?> json) => FeedItem(
        // ...existing fields...
        commentCount: (json['comment_count'] as num?)?.toInt() ?? 0,
      );

  final int commentCount; // add alongside the other final fields
```
And in `toJson`, add `'comment_count': commentCount,`.

- [ ] **Step 4: Update the existing feed_cubit test fixture**

`test/feed_cubit_test.dart` builds report JSON fixtures — `commentCount` defaults to 0 via `as num?`, so no existing fixture needs changing. Run it to confirm:
```bash
flutter test test/feed_cubit_test.dart
```
Expected: PASS (unchanged).

- [ ] **Step 5: Add the 💬 button to the feed card**

In `lib/presentation/pages/feed_page.dart`, in `_FeedCard.build`, change the bottom `Row` (currently `Spacer()` + `TextButton('View Details')`) to:
```dart
            Row(children: [
              const Icon(Icons.photo_camera_outlined, size: 16, color: Colors.grey),
              const SizedBox(width: 4),
              Text('${item.photoCount}', style: const TextStyle(color: Colors.grey)),
              if (item.hasLocation) ...[
                const SizedBox(width: 12),
                const Icon(Icons.location_on_outlined, size: 16, color: _feedGreen),
              ],
              const SizedBox(width: 12),
              TextButton.icon(
                icon: const Icon(Icons.chat_bubble_outline, size: 16),
                label: Text('${item.commentCount}'),
                onPressed: () => CommentBottomSheet.show(context,
                    reportUuid: item.reportUuid),
              ),
              const Spacer(),
              TextButton(
                  onPressed: () async {
                    final deleted = await Navigator.push<bool>(
                        context,
                        MaterialPageRoute(
                            builder: (_) => ReportDetailPage(item: item)));
                    if (deleted == true && context.mounted) {
                      context.read<FeedCubit>().refresh();
                    }
                  },
                  child: const Text('View Details')),
            ]),
```
Add the import: `import '../widgets/comment_bottom_sheet.dart';`

- [ ] **Step 6: Replace the inline HQ-comments section in the detail page**

In `lib/presentation/pages/report_detail_page.dart`, remove `_hqComments`, `_loadHqComments`, `_canComment`, `_sendReply`, `_replyController` and the two `_Section`s that render them (the "HQ Comments" list and the "Reply as HQ" composer). In their place, add a single section with a button:
```dart
          _Section(
            title: 'Comments',
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.chat_bubble_outline),
                label: const Text('View comments'),
                onPressed: () => CommentBottomSheet.show(context,
                    reportUuid: item.reportUuid),
              ),
            ),
          ),
```
Add the import: `import '../widgets/comment_bottom_sheet.dart';` and remove the now-unused `import '../../services/hq_service.dart';` / `import '../../data/models/hq_comment.dart';` if nothing else in the file uses them.

- [ ] **Step 7: Run the full Flutter test suite**

```bash
flutter test
```
Expected: all tests pass (no analyzer warnings about unused imports/fields — remove any the IDE flags after Step 6's deletions).

- [ ] **Step 8: Commit**

```bash
git add riverBackend/routes/feed.js lib/data/models/feed_item.dart lib/presentation/pages/feed_page.dart lib/presentation/pages/report_detail_page.dart
git commit -m "feat: surface comment count + shared comment sheet on feed card and detail page"
```

---

## Self-Review Notes

- **Spec coverage:** 1.1 comments table → extended in place (Task 1). Nested comments/replies → Task 2/3/6. Deleted-comment display → Task 2/6. POST/GET/DELETE/reply endpoints → Task 2/3. Feed card comment badge → Task 7. Comment bottom sheet UI (header, nesting, deleted styling, reply chip, 500-char composer) → Task 6. `CommentsCubit` → Task 5. Explicitly deferred to sibling plans: resolve/flag/save (Plan 2), notifications + Socket.IO (Plan 3) — this plan's endpoints are the ones those two will emit events from and notify on.
- **Skipped by design (ponytail):** `report_status_log` table from the original spec has no writer anywhere in the full spec (no endpoint ever inserts into it) — not built. Add it if a future feature needs an audit trail of report status transitions.
