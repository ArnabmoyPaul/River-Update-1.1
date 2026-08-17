# Resolve / Flag / Save Workflow Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let HQ mark a report resolved (only the original HQ commenter) or flag it important, let any user save/unsave a report, enforce a 24h window on owner-initiated report deletes, and surface all of it (badges, 3-dot menu) on the feed card.

**Architecture:** New `is_flagged`/`is_resolved`/`resolved_at`/`flagged_by`/`flagged_at` columns on `reports`, plus new `comment_resolutions` and `saved_reports` tables. Four new report-scoped actions live in `routes/reports.js` next to the existing edit/delete (same ownership-check shape). The feed query gains the new flags plus a per-caller `is_saved` lookup. Flutter gets one `PostMenuSheet` bottom sheet (replacing the feed card's disabled placeholder menu) plus two badges and a dedicated save icon on the card.

**Tech Stack:** Node/Express/mysql2, `node:test`, Flutter/flutter_bloc, `flutter_test`.

## Global Constraints

- This is plan 2 of 3. Plan 1 (`2026-08-03-comments-threading-soft-delete.md`) must already be merged — this plan reuses its `hq_comments` columns (`is_hq_comment`, `commented_by_username`) and its `comment_count` feed query.
- All new SQL appends to `riverBackend/tools/migrate_phase3.js` (created in Plan 1) — keep the same idempotent `has()`-guarded style.
- Resolve/flag gating uses a direct `role_code` allowlist check (`['HQ_USER', 'SYS_ADMIN'].includes(req.user.role_code)`), matching the existing `FORCED_REPORT_TYPE` pattern in `routes/reports.js` — not a new permission code, since the rule is a fixed 2-role list, not a generalizable grant.
- Skipped by design (ponytail, confirmed against the full original spec): the `report_status_log` table and `SavedReportsCubit`/"My Saved Posts" screen — the spec itself defers the saved-posts screen ("to be implemented later"), and no endpoint in the full spec ever writes to a status log. This plan builds the save/unsave endpoints and the card's saved-state icon only; add the list screen when it's actually wanted.
- "Share Report" in the 3-dot menu has no share-sheet integration yet (no `share_plus` dependency installed) — it shows a snackbar placeholder. Add the dependency when sharing is actually requested.

---

### Task 1: DB migration — reports flags + resolution/save tables

**Files:**
- Modify: `riverBackend/tools/migrate_phase3.js`

**Interfaces:**
- Produces: `reports.is_flagged/is_resolved/resolved_at/flagged_by/flagged_at`; `comment_resolutions` table; `saved_reports` table — Task 2 reads/writes all three.

- [ ] **Step 1: Append the new DDL**

In `riverBackend/tools/migrate_phase3.js`, add a second `has()`-guarded block right after the Plan-1 block, before `console.log('migrate_phase3 OK')`:
```js
  if (!(await has('reports', 'is_flagged'))) {
    await q(`ALTER TABLE reports
      ADD COLUMN is_flagged BOOLEAN NOT NULL DEFAULT FALSE,
      ADD COLUMN is_resolved BOOLEAN NOT NULL DEFAULT FALSE,
      ADD COLUMN resolved_at TIMESTAMP NULL,
      ADD COLUMN flagged_by INT NULL,
      ADD COLUMN flagged_at TIMESTAMP NULL`);
    console.log('reports: flag/resolve columns added');
  }

  await q(`CREATE TABLE IF NOT EXISTS comment_resolutions (
    id INT PRIMARY KEY AUTO_INCREMENT,
    report_uuid CHAR(36) NOT NULL,
    comment_id INT NOT NULL,
    resolved_by INT NOT NULL,
    resolution_note TEXT NULL,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uniq_report_comment (report_uuid, comment_id),
    CONSTRAINT fk_cr_comment FOREIGN KEY (comment_id) REFERENCES hq_comments(id),
    CONSTRAINT fk_cr_resolver FOREIGN KEY (resolved_by) REFERENCES users(id)
  )`);

  await q(`CREATE TABLE IF NOT EXISTS saved_reports (
    id INT PRIMARY KEY AUTO_INCREMENT,
    user_id INT NOT NULL,
    report_uuid CHAR(36) NOT NULL,
    saved_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uniq_user_report (user_id, report_uuid),
    CONSTRAINT fk_sr_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
  )`);
  console.log('comment_resolutions + saved_reports ready');
```

- [ ] **Step 2: Run and verify**

```bash
cd riverBackend
node --env-file=.env tools/migrate_phase3.js
node --env-file=.env -e "require('./db').query(\"SHOW TABLES LIKE 'saved_reports'\").then(([r]) => { console.log(r); process.exit(0); })"
```
Expected: `reports: flag/resolve columns added`, `comment_resolutions + saved_reports ready`, `migrate_phase3 OK`, and the `SHOW TABLES` query returns one row.

- [ ] **Step 3: Commit**

```bash
git add tools/migrate_phase3.js
git commit -m "feat: add resolve/flag columns and comment_resolutions/saved_reports tables"
```

---

### Task 2: Backend — resolve/flag/save endpoints + 24h delete window

**Files:**
- Modify: `riverBackend/routes/reports.js`
- Test: `riverBackend/tests/reports_edit_delete.test.js`

**Interfaces:**
- Consumes: Task 1's tables; `hq_comments.is_hq_comment`/`commented_by_username` from Plan 1.
- Produces: `POST /api/reports/:uuid/flag`, `POST /api/reports/:uuid/resolve`, `POST /api/reports/:uuid/save`, `DELETE /api/reports/:uuid/save`; `deleteReport` now 403s an owner (not `REPORT_DELETE_ANY`) deleting a report older than 24h.

- [ ] **Step 1: Write the failing tests**

Add to `riverBackend/tests/reports_edit_delete.test.js`:
```js
test('flagReport: HQ/admin only, 404 on unknown uuid', async () => {
  const req = { ...draftReq(), ...userOf('field.flag', 'FIELD_SUPERVISOR', FIELD_PERMS) };
  uuids.push(req.body.report_uuid);
  assert.equal((await call(createReport, req)).code, 200);

  const denied = await call(flagReport, {
    params: { uuid: req.body.report_uuid },
    ...userOf('field.flag', 'FIELD_SUPERVISOR', FIELD_PERMS),
  });
  assert.equal(denied.code, 403);

  const ok = await call(flagReport, {
    params: { uuid: req.body.report_uuid }, body: {},
    ...userOf('hq.flag', 'HQ_USER', []),
  });
  assert.equal(ok.code, 200);
  const [[row]] = await db.query('SELECT is_flagged FROM reports WHERE uuid = ?',
    [req.body.report_uuid]);
  assert.equal(row.is_flagged, 1);

  const missing = await call(flagReport, {
    params: { uuid: crypto.randomUUID() }, body: {},
    ...userOf('hq.flag', 'HQ_USER', []),
  });
  assert.equal(missing.code, 404);
});

test('resolveReport: only the original HQ commenter may resolve', async () => {
  const req = { ...draftReq(), ...userOf('field.resolve', 'FIELD_SUPERVISOR', FIELD_PERMS) };
  uuids.push(req.body.report_uuid);
  assert.equal((await call(createReport, req)).code, 200);

  const [result] = await db.query(
    `INSERT INTO hq_comments (report_uuid, comment, commented_by,
        commented_by_username, is_hq_comment, is_read)
      VALUES (?, 'please fix', 'HQ One', 'hq.one', 1, 0)`,
    [req.body.report_uuid]);
  const commentId = result.insertId;

  const wrongUser = await call(resolveReport, {
    params: { uuid: req.body.report_uuid },
    body: { comment_id: commentId },
    ...userOf('hq.two', 'HQ_USER', []),
  });
  assert.equal(wrongUser.code, 403);

  const notHq = await call(resolveReport, {
    params: { uuid: req.body.report_uuid },
    body: { comment_id: commentId },
    ...userOf('field.resolve', 'FIELD_SUPERVISOR', FIELD_PERMS),
  });
  assert.equal(notHq.code, 403);

  const ok = await call(resolveReport, {
    params: { uuid: req.body.report_uuid },
    body: { comment_id: commentId, resolution_note: 'fixed it' },
    user: { sub: 'hq.one', user_id: 42, role_code: 'HQ_USER', permissions: [] },
  });
  assert.equal(ok.code, 200);
  const [[row]] = await db.query('SELECT is_resolved FROM reports WHERE uuid = ?',
    [req.body.report_uuid]);
  assert.equal(row.is_resolved, 1);

  await db.query('DELETE FROM comment_resolutions WHERE report_uuid = ?', [req.body.report_uuid]);
  await db.query('DELETE FROM hq_comments WHERE id = ?', [commentId]);
});

test('save/unsave: idempotent, scoped to the caller', async () => {
  const req = { ...draftReq(), ...userOf('field.save', 'FIELD_SUPERVISOR', FIELD_PERMS) };
  uuids.push(req.body.report_uuid);
  assert.equal((await call(createReport, req)).code, 200);

  const user = { sub: 'saver', user_id: 77, permissions: [] };
  assert.equal((await call(saveReport,
    { params: { uuid: req.body.report_uuid }, ...user })).code, 200);
  assert.equal((await call(saveReport, // idempotent — no duplicate-key error
    { params: { uuid: req.body.report_uuid }, ...user })).code, 200);
  const [rows] = await db.query(
    'SELECT 1 FROM saved_reports WHERE user_id = 77 AND report_uuid = ?',
    [req.body.report_uuid]);
  assert.equal(rows.length, 1);

  assert.equal((await call(unsaveReport,
    { params: { uuid: req.body.report_uuid }, ...user })).code, 200);
  const [after] = await db.query(
    'SELECT 1 FROM saved_reports WHERE user_id = 77 AND report_uuid = ?',
    [req.body.report_uuid]);
  assert.equal(after.length, 0);
});

test('deleteReport rejects an owner delete past the 24h window; admin bypasses it', async () => {
  const req = { ...draftReq(), ...userOf('field.old', 'FIELD_SUPERVISOR', FIELD_PERMS) };
  uuids.push(req.body.report_uuid);
  assert.equal((await call(createReport, req)).code, 200);
  await db.query('UPDATE reports SET created_at = NOW() - INTERVAL 25 HOUR WHERE uuid = ?',
    [req.body.report_uuid]);

  const tooOld = await call(deleteReport, {
    params: { uuid: req.body.report_uuid },
    ...userOf('field.old', 'FIELD_SUPERVISOR', FIELD_PERMS),
  });
  assert.equal(tooOld.code, 403);

  const adminDel = await call(deleteReport, {
    params: { uuid: req.body.report_uuid },
    ...userOf('admin.river', 'SYS_ADMIN', ADMIN_PERMS),
  });
  assert.equal(adminDel.code, 200); // REPORT_DELETE_ANY bypasses the window
});
```
Update the `require` line:
```js
const { createReport, editReport, deleteReport, resolveReportType,
  flagReport, resolveReport, saveReport, unsaveReport } =
  require('../routes/reports').handlers;
```

- [ ] **Step 2: Run to verify failure**

```bash
cd riverBackend
node --env-file=.env --test tests/reports_edit_delete.test.js
```
Expected: FAIL — `flagReport`/`resolveReport`/`saveReport`/`unsaveReport` undefined, and the 24h test fails (no window enforced yet).

- [ ] **Step 3: Add the 24h window to `authorizeReportAction`/`deleteReport`**

In `routes/reports.js`, change `authorizeReportAction`'s SELECT to also fetch `created_at`:
```js
  const [rows] = await db.query(
    'SELECT user_id, created_at FROM reports WHERE uuid = ?', [req.params.uuid]);
```
Then in `deleteReport`, right after `if (!report) return;`, add the window check:
```js
    // The 24h window only protects an owner's own delete; REPORT_DELETE_ANY
    // (SYS_ADMIN) always bypasses it.
    const isOwner = report.user_id === req.user.sub;
    if (isOwner && !hasPerm(req, 'REPORT_DELETE_ANY')) {
      const ageMs = Date.now() - new Date(report.created_at).getTime();
      if (ageMs > 24 * 60 * 60 * 1000) {
        return res.status(403)
          .json({ error: 'reports can only be deleted within 24 hours' });
      }
    }
```

- [ ] **Step 4: Add the four new handlers**

In `routes/reports.js`, add after `deleteReport`:
```js
// POST /api/reports/:uuid/flag {reason?} — HQ_USER/SYS_ADMIN only.
async function flagReport(req, res, next) {
  if (!['HQ_USER', 'SYS_ADMIN'].includes(req.user.role_code)) {
    return res.status(403).json({ error: 'forbidden' });
  }
  try {
    const [r] = await db.query(
      `UPDATE reports SET is_flagged = 1, flagged_by = ?, flagged_at = NOW()
        WHERE uuid = ?`, [req.user.user_id, req.params.uuid]);
    if (!r.affectedRows) return res.status(404).json({ error: 'no such report' });
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}

// POST /api/reports/:uuid/resolve {comment_id, resolution_note?} — HQ_USER/
// SYS_ADMIN, and only the user who authored that exact HQ comment.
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
    await db.query(
      `INSERT INTO comment_resolutions (report_uuid, comment_id, resolved_by, resolution_note)
        VALUES (?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE resolution_note = VALUES(resolution_note)`,
      [req.params.uuid, commentId, req.user.user_id, note || null]);
    await db.query(
      'UPDATE reports SET is_resolved = 1, resolved_at = NOW() WHERE uuid = ?',
      [req.params.uuid]);
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}

// POST /api/reports/:uuid/save — any authenticated user, idempotent.
async function saveReport(req, res, next) {
  try {
    const [r] = await db.query('SELECT 1 FROM reports WHERE uuid = ?', [req.params.uuid]);
    if (!r.length) return res.status(404).json({ error: 'no such report' });
    await db.query(
      'INSERT IGNORE INTO saved_reports (user_id, report_uuid) VALUES (?, ?)',
      [req.user.user_id, req.params.uuid]);
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}

// DELETE /api/reports/:uuid/save
async function unsaveReport(req, res, next) {
  try {
    await db.query(
      'DELETE FROM saved_reports WHERE user_id = ? AND report_uuid = ?',
      [req.user.user_id, req.params.uuid]);
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}
```
Register the routes and extend the export:
```js
router.post('/reports/:uuid/flag', flagReport);
router.post('/reports/:uuid/resolve', resolveReport);
router.post('/reports/:uuid/save', saveReport);
router.delete('/reports/:uuid/save', unsaveReport);

router.handlers = { createReport, editReport, deleteReport, resolveReportType,
  flagReport, resolveReport, saveReport, unsaveReport };
```

- [ ] **Step 5: Run tests to verify they pass**

```bash
node --env-file=.env --test tests/reports_edit_delete.test.js
```
Expected: all tests pass.

- [ ] **Step 6: Commit**

```bash
git add routes/reports.js tests/reports_edit_delete.test.js
git commit -m "feat: add resolve/flag/save endpoints and a 24h owner-delete window"
```

---

### Task 3: Feed query — flags + per-caller saved state

**Files:**
- Modify: `riverBackend/routes/feed.js`
- Modify: `lib/data/models/feed_item.dart`

**Interfaces:**
- Consumes: Task 1's `reports`/`saved_reports` columns/table; Plan 1's `comment_count` batch-query block.
- Produces: `/api/feed` rows gain `is_flagged`, `is_resolved`, `is_saved`, `has_hq_comment`; `FeedItem` gains matching bool fields (all default `false` so old cached JSON keeps working).

- [ ] **Step 1: Extend the main SELECT and the comment-count query**

In `riverBackend/routes/feed.js`, add `r.is_flagged, r.is_resolved,` to the main `SELECT` (next to the other `r.*` columns already there). Then find the `comment_count` block added in Plan 1 Task 7 and extend it to also compute per-report HQ-comment presence:
```js
      const [counts] = await db.query(
        `SELECT report_uuid, COUNT(*) AS n, SUM(is_hq_comment) AS hq_n
           FROM hq_comments
          WHERE report_uuid IN (?) AND is_deleted = 0
          GROUP BY report_uuid`, [uuids]);
      const countByUuid = new Map(counts.map((c) => [c.report_uuid, c.n]));
      const hqCountByUuid = new Map(counts.map((c) => [c.report_uuid, c.hq_n]));
      const [saved] = await db.query(
        `SELECT report_uuid FROM saved_reports
          WHERE user_id = ? AND report_uuid IN (?)`,
        [req.user.user_id, uuids]);
      const savedSet = new Set(saved.map((s) => s.report_uuid));
      for (const r of reports) {
        r.comment_count = countByUuid.get(r.report_uuid) || 0;
        r.has_hq_comment = (hqCountByUuid.get(r.report_uuid) || 0) > 0;
        r.is_saved = savedSet.has(r.report_uuid);
      }
```
(This replaces the smaller `comment_count`-only loop body Plan 1 added — same loop, more fields set per iteration.)

- [ ] **Step 2: Extend `FeedItem`**

In `lib/data/models/feed_item.dart`, add to the constructor, `fromJson`, fields, and `toJson`:
```dart
    this.isFlagged = false,
    this.isResolved = false,
    this.isSaved = false,
    this.hasHqComment = false,
```
```dart
        isFlagged: json['is_flagged'] == 1 || json['is_flagged'] == true,
        isResolved: json['is_resolved'] == 1 || json['is_resolved'] == true,
        isSaved: json['is_saved'] == 1 || json['is_saved'] == true,
        hasHqComment: json['has_hq_comment'] == 1 || json['has_hq_comment'] == true,
```
```dart
  final bool isFlagged;
  final bool isResolved;
  final bool isSaved;
  final bool hasHqComment;
```
```dart
        'is_flagged': isFlagged,
        'is_resolved': isResolved,
        'is_saved': isSaved,
        'has_hq_comment': hasHqComment,
```

- [ ] **Step 3: Run the existing Flutter feed test**

```bash
cd riverApp
flutter test test/feed_cubit_test.dart
```
Expected: PASS unchanged (all new fields default `false` via `as num?`/`== true` on a missing key).

- [ ] **Step 4: Commit**

```bash
git add riverBackend/routes/feed.js lib/data/models/feed_item.dart
git commit -m "feat: surface flagged/resolved/saved/has-hq-comment on the feed"
```

---

### Task 4: `ReportsService` client methods

**Files:**
- Modify: `lib/services/reports_service.dart`
- Test: `test/reports_service_test.dart`

**Interfaces:**
- Produces: `ReportsService.flag`, `.resolve`, `.save`, `.unsave` — Task 5 (`PostMenuSheet`) consumes these.

- [ ] **Step 1: Write the failing tests**

Add to `test/reports_service_test.dart`:
```dart
test('flag posts to /flag with an optional reason', () async {
  late http.Request captured;
  final service = ReportsService(
    baseUrl: 'http://api.test',
    client: MockClient((request) async {
      captured = request;
      return http.Response('{"ok":true}', 200);
    }),
  );
  expect(await service.flag('r-1', reason: 'unsafe'), isTrue);
  expect(captured.url.toString(), 'http://api.test/api/reports/r-1/flag');
  expect(jsonDecode(captured.body), {'reason': 'unsafe'});
});

test('resolve posts comment_id and an optional note', () async {
  late http.Request captured;
  final service = ReportsService(
    baseUrl: 'http://api.test',
    client: MockClient((request) async {
      captured = request;
      return http.Response('{"ok":true}', 200);
    }),
  );
  expect(await service.resolve('r-1', 5, note: 'fixed'), isTrue);
  expect(captured.url.toString(), 'http://api.test/api/reports/r-1/resolve');
  expect(jsonDecode(captured.body), {'comment_id': 5, 'resolution_note': 'fixed'});
});

test('save posts, unsave deletes, both to /save', () async {
  final requests = <http.Request>[];
  final service = ReportsService(
    baseUrl: 'http://api.test',
    client: MockClient((request) async {
      requests.add(request);
      return http.Response('{"ok":true}', 200);
    }),
  );
  expect(await service.save('r-1'), isTrue);
  expect(await service.unsave('r-1'), isTrue);
  expect(requests[0].method, 'POST');
  expect(requests[1].method, 'DELETE');
  expect(requests.every((r) => r.url.toString() == 'http://api.test/api/reports/r-1/save'),
      isTrue);
});
```
(This file's imports already cover `dart:convert`, `http`, `http/testing.dart`, and `ReportsService` — check the existing header before appending; add any missing import.)

- [ ] **Step 2: Run to verify failure**

```bash
flutter test test/reports_service_test.dart
```
Expected: FAIL — methods don't exist.

- [ ] **Step 3: Implement**

Add to `lib/services/reports_service.dart`:
```dart
  Future<bool> flag(String reportUuid, {String? reason}) async {
    final response = await _client
        .post(Uri.parse('$_baseUrl/api/reports/$reportUuid/flag'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({if (reason != null) 'reason': reason}))
        .timeout(const Duration(seconds: 30));
    return response.statusCode == 200;
  }

  Future<bool> resolve(String reportUuid, int commentId, {String? note}) async {
    final response = await _client
        .post(Uri.parse('$_baseUrl/api/reports/$reportUuid/resolve'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'comment_id': commentId,
              if (note != null) 'resolution_note': note,
            }))
        .timeout(const Duration(seconds: 30));
    return response.statusCode == 200;
  }

  Future<bool> save(String reportUuid) async {
    final response = await _client
        .post(Uri.parse('$_baseUrl/api/reports/$reportUuid/save'))
        .timeout(const Duration(seconds: 30));
    return response.statusCode == 200;
  }

  Future<bool> unsave(String reportUuid) async {
    final response = await _client
        .delete(Uri.parse('$_baseUrl/api/reports/$reportUuid/save'))
        .timeout(const Duration(seconds: 30));
    return response.statusCode == 200;
  }
```

- [ ] **Step 4: Run tests to verify they pass**

```bash
flutter test test/reports_service_test.dart
```
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/services/reports_service.dart test/reports_service_test.dart
git commit -m "feat: add flag/resolve/save/unsave to ReportsService"
```

---

### Task 5: `PostMenuSheet` (3-dot menu)

**Files:**
- Create: `lib/presentation/widgets/post_menu_sheet.dart`
- Test: `test/post_menu_sheet_test.dart`

**Interfaces:**
- Consumes: `ReportsService` (Task 4), `HqService.fetchForReport` (Plan 1 Task 4), `AuthService.instance` (existing), `FeedItem` (Task 3).
- Produces: `PostMenuSheet.show(BuildContext, {required FeedItem item, required VoidCallback onChanged})` — Task 6 wires this into the feed card.

- [ ] **Step 1: Write the failing widget tests**

Create `test/post_menu_sheet_test.dart`:
```dart
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:cmms_river/data/models/feed_item.dart';
import 'package:cmms_river/presentation/widgets/post_menu_sheet.dart';
import 'package:cmms_river/services/auth_service.dart';

FeedItem _item({bool isResolved = false, bool isSaved = false}) => FeedItem(
      reportUuid: 'r-1',
      userId: 'field.user',
      shelterCode: 'GOP-002',
      majorTaskName: 'Prep',
      uploadedAt: DateTime.now(),
      isResolved: isResolved,
      isSaved: isSaved,
    );

class _FakeTokenStore implements TokenStore {
  @override
  Future<void> deleteAll() async {}
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
}

Future<void> _open(WidgetTester tester, FeedItem item) async {
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => ElevatedButton(
        onPressed: () => PostMenuSheet.show(context, item: item, onChanged: () {}),
        child: const Text('open'),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    AuthService.instance = AuthService(storage: _FakeTokenStore());
  });

  testWidgets('Mark as Resolved is hidden for a non-HQ role', (tester) async {
    await _open(tester, _item());
    expect(find.text('Mark as Resolved'), findsNothing);
  });

  testWidgets('Mark as Resolved is hidden once the report is already resolved',
      (tester) async {
    await _open(tester, _item(isResolved: true));
    expect(find.text('Mark as Resolved'), findsNothing);
  });

  testWidgets('Save/Unsave label reflects current saved state', (tester) async {
    await _open(tester, _item());
    expect(find.text('Save Report'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close)); // dismiss, if any — no-op if absent
  });
}
```
`HqService`'s default constructor hits the real network in `_findMyHqComment`, which the first two tests exercise for a non-HQ/already-resolved item — both return early (`!_isHqOrAdmin || widget.item.isResolved`) before any HTTP call, so no fake server is needed for them.

- [ ] **Step 2: Run to verify it fails**

```bash
flutter test test/post_menu_sheet_test.dart
```
Expected: FAIL — file doesn't exist.

- [ ] **Step 3: Implement**

Create `lib/presentation/widgets/post_menu_sheet.dart`:
```dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/models/feed_item.dart';
import '../../services/auth_service.dart';
import '../../services/hq_service.dart';
import '../../services/reports_service.dart';

/// The feed card's 3-dot menu: save/unsave, flag, resolve, delete, copy,
/// share — each gated by role/ownership/state per the spec's security table.
class PostMenuSheet extends StatefulWidget {
  const PostMenuSheet({super.key, required this.item, required this.onChanged});

  final FeedItem item;
  /// Called after any action that changes report state, so the caller can
  /// refresh (mirrors the existing `ReportDetailPage` delete-then-refresh flow).
  final VoidCallback onChanged;

  static Future<void> show(BuildContext context,
      {required FeedItem item, required VoidCallback onChanged}) {
    return showModalBottomSheet(
      context: context,
      builder: (_) => PostMenuSheet(item: item, onChanged: onChanged),
    );
  }

  @override
  State<PostMenuSheet> createState() => _PostMenuSheetState();
}

class _PostMenuSheetState extends State<PostMenuSheet> {
  late final Future<int?> _myResolvableCommentId = _findMyHqComment();
  bool _busy = false;

  bool get _isOwner => widget.item.userId == AuthService.instance.userId;
  bool get _isHqOrAdmin =>
      const ['HQ_USER', 'SYS_ADMIN'].contains(AuthService.instance.roleCode);
  bool get _canDelete {
    if (!AuthService.instance
        .can(_isOwner ? 'REPORT_DELETE_OWN' : 'REPORT_DELETE_ANY')) {
      return false;
    }
    if (AuthService.instance.can('REPORT_DELETE_ANY')) return true; // admin bypasses the window
    return DateTime.now().difference(widget.item.uploadedAt) < const Duration(hours: 24);
  }

  /// The HQ comment the caller authored on this report, if any, un-resolved —
  /// "Mark as Resolved" only shows when one exists (see resolveReport server-side).
  Future<int?> _findMyHqComment() async {
    if (!_isHqOrAdmin || widget.item.isResolved) return null;
    final comments = await HqService().fetchForReport(widget.item.reportUuid);
    for (final c in comments) {
      if (c.isHqComment && !c.isDeleted &&
          c.commentedByUsername == AuthService.instance.userId) {
        return c.id;
      }
    }
    return null;
  }

  Future<void> _run(Future<bool> Function() action) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() => _busy = true);
    final ok = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      navigator.pop();
      widget.onChanged();
    } else {
      messenger.showSnackBar(const SnackBar(content: Text('That didn\'t work — try again.')));
    }
  }

  Future<void> _resolve(int commentId) async {
    final noteController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mark this report as resolved?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('The field user will be notified.'),
            const SizedBox(height: 12),
            TextField(
              controller: noteController,
              decoration: const InputDecoration(hintText: 'Resolution note (optional)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Confirm')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final note = noteController.text.trim();
    await _run(() => ReportsService()
        .resolve(widget.item.reportUuid, commentId, note: note.isEmpty ? null : note));
  }

  @override
  Widget build(BuildContext context) {
    if (_busy) {
      return const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()));
    }
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Icon(widget.item.isSaved ? Icons.bookmark : Icons.bookmark_outline),
            title: Text(widget.item.isSaved ? 'Unsave Report' : 'Save Report'),
            onTap: () => _run(() => widget.item.isSaved
                ? ReportsService().unsave(widget.item.reportUuid)
                : ReportsService().save(widget.item.reportUuid)),
          ),
          const Divider(height: 1),
          if (_isHqOrAdmin && !widget.item.isFlagged)
            ListTile(
              leading: const Icon(Icons.flag_outlined),
              title: const Text('Mark as Important'),
              onTap: () => _run(() => ReportsService().flag(widget.item.reportUuid)),
            ),
          FutureBuilder<int?>(
            future: _myResolvableCommentId,
            builder: (context, snapshot) {
              final commentId = snapshot.data;
              if (commentId == null) return const SizedBox.shrink();
              return ListTile(
                leading: const Icon(Icons.check_circle_outline),
                title: const Text('Mark as Resolved'),
                onTap: () => _resolve(commentId),
              );
            },
          ),
          const Divider(height: 1),
          if (_canDelete)
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('Delete Report', style: TextStyle(color: Colors.red)),
              onTap: () => _run(() => ReportsService().delete(widget.item.reportUuid)),
            ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.copy_outlined),
            title: const Text('Copy Shelter Code'),
            onTap: () {
              final messenger = ScaffoldMessenger.of(context);
              Clipboard.setData(ClipboardData(text: widget.item.shelterCode));
              Navigator.pop(context);
              messenger.showSnackBar(const SnackBar(content: Text('Shelter code copied')));
            },
          ),
          ListTile(
            leading: const Icon(Icons.share_outlined),
            title: const Text('Share Report'),
            // ponytail: no share_plus dependency yet — wire in a real share
            // sheet when sharing is actually requested.
            onTap: () {
              final messenger = ScaffoldMessenger.of(context);
              Navigator.pop(context);
              messenger.showSnackBar(const SnackBar(content: Text('Sharing coming soon')));
            },
          ),
        ],
      ),
    );
  }
}
```

- [ ] **Step 4: Run tests to verify they pass**

```bash
flutter test test/post_menu_sheet_test.dart
```
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/presentation/widgets/post_menu_sheet.dart test/post_menu_sheet_test.dart
git commit -m "feat: add PostMenuSheet (save/flag/resolve/delete/copy/share)"
```

---

### Task 6: Wire badges + menu + save icon into the feed card

**Files:**
- Modify: `lib/presentation/pages/feed_page.dart`

**Interfaces:**
- Consumes: `PostMenuSheet.show` (Task 5), `ReportsService.save/unsave` (Task 4), `FeedItem.isFlagged/isResolved/isSaved/hasHqComment` (Task 3).

- [ ] **Step 1: Replace the disabled placeholder menu**

In `_FeedCardState.build`, replace:
```dart
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_horiz, color: Colors.grey),
                itemBuilder: (_) => const [
                  PopupMenuItem(
                      value: 'report', enabled: false, child: Text('Report')),
                  PopupMenuItem(
                      value: 'hide', enabled: false, child: Text('Hide')),
                ],
              ),
```
with:
```dart
              IconButton(
                icon: const Icon(Icons.more_horiz, color: Colors.grey),
                onPressed: () => PostMenuSheet.show(context,
                    item: item,
                    onChanged: () => context.read<FeedCubit>().refresh()),
              ),
```
Add the import: `import '../widgets/post_menu_sheet.dart';`

- [ ] **Step 2: Add the HQ Pending / Resolved badges**

Right after the sub-task `Wrap`/"View N sub-tasks" block (before the `Text(item.comments...)` section), add:
```dart
            if (item.hasHqComment && !item.isResolved || item.isResolved) ...[
              const SizedBox(height: 6),
              Row(children: [
                if (item.hasHqComment && !item.isResolved)
                  const _StatusBadge(
                      text: 'HQ Pending', color: Colors.orange, icon: Icons.priority_high),
                if (item.isResolved)
                  const _StatusBadge(
                      text: 'Resolved', color: Colors.green, icon: Icons.check_circle),
              ]),
            ],
```
Add the small badge widget at the bottom of the file, alongside `_PhotoGrid`/`_ShimmerCard`:
```dart
class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.text, required this.color, required this.icon});

  final String text;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 4),
        Text(text, style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}
```

- [ ] **Step 3: Add the dedicated save/bookmark icon**

In the bottom action row added by Plan 1 Task 7 (the one with the 💬 comment button), add a bookmark icon next to it:
```dart
              const SizedBox(width: 4),
              IconButton(
                icon: Icon(item.isSaved ? Icons.bookmark : Icons.bookmark_outline,
                    size: 20, color: item.isSaved ? _feedGreen : Colors.grey),
                onPressed: () async {
                  final service = ReportsService();
                  final ok = item.isSaved
                      ? await service.unsave(item.reportUuid)
                      : await service.save(item.reportUuid);
                  if (ok && context.mounted) context.read<FeedCubit>().refresh();
                },
              ),
```
Add the import: `import '../../services/reports_service.dart';`

- [ ] **Step 4: Run the full Flutter test suite**

```bash
flutter test
```
Expected: all tests pass; no unused-import warnings.

- [ ] **Step 5: Commit**

```bash
git add lib/presentation/pages/feed_page.dart
git commit -m "feat: wire PostMenuSheet, status badges, and save icon into the feed card"
```

---

## Self-Review Notes

- **Spec coverage:** DB (1.6 reports columns, plus `comment_resolutions`, `saved_reports`) → Task 1. Resolve/flag/save/unsave endpoints + security rules (Part 6 table) → Task 2. Feed card badges (4.1 rows 2–3) → Task 6. 3-dot menu (4.3) with all listed options and their exact gating → Task 5. "Mark as Resolved" confirm dialog + optional note (4.3 flow) → Task 5. Delete report `<24h` rule (4.3) → Task 2.
- **Skipped by design (ponytail):** `report_status_log` (spec table with no writer anywhere in the spec), `SavedReportsCubit` + "My Saved Posts" page (spec explicitly defers this screen), real OS share sheet (no `share_plus` dependency yet, placeholder snackbar instead). Add each when actually requested.
