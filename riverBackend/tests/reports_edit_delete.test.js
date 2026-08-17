// Integration tests against the real local dev DB — same rationale and
// pattern as tests/auth_routes.test.js. Run with:
//   node --env-file=.env --test tests/reports_edit_delete.test.js
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('crypto');
const db = require('../db');
const { createReport, editReport, deleteReport, resolveReportType } =
  require('../routes/reports').handlers;

const call = (handler, r) => new Promise((resolve) => {
  const res = {
    status(c) { this.code = c; return this; },
    json(b) { resolve({ code: this.code || 200, body: b }); },
  };
  const next = (err) => resolve({ code: 500, body: { error: String(err) } });
  handler(r, res, next);
});
const userOf = (sub, roleCode, perms) =>
  ({ user: { sub, role_code: roleCode, permissions: perms } });

const FIELD_PERMS = ['REPORT_CREATE', 'REPORT_EDIT_OWN', 'REPORT_DELETE_OWN',
  'REPORT_VIEW_ASSIGNED', 'FEED_VIEW'];
const LAB_PERMS = FIELD_PERMS.map((p) => p); // same shape, LAB_TECH role
const ADMIN_PERMS = ['REPORT_CREATE', 'REPORT_EDIT_ANY', 'REPORT_DELETE_ANY',
  'REPORT_VIEW_ALL'];
const STAKEHOLDER_PERMS = ['REPORT_VIEW_ALL', 'FEED_VIEW'];

let shelterCode;
let majorTaskId;
const uuids = [];

test.before(async () => {
  const [[shelter]] = await db.query('SELECT shelter_code FROM shelters LIMIT 1');
  shelterCode = shelter.shelter_code;
  const [[task]] = await db.query(
    'SELECT id FROM major_tasks WHERE is_active = 1 LIMIT 1');
  majorTaskId = task.id;
});

test.after(async () => {
  if (uuids.length) {
    await db.query('DELETE FROM reports WHERE uuid IN (?)', [uuids]);
  }
  await db.end();
});

const draftReq = (overrides) => ({
  body: {
    report_uuid: crypto.randomUUID(),
    shelter_code: shelterCode,
    major_task_id: `${majorTaskId}`,
    comments: 'initial',
    sub_task_ids: '[]',
  },
  params: {},
  ...overrides,
});

test('resolveReportType forces FIELD/LAB by role, admin defaults FIELD', () => {
  assert.equal(resolveReportType(userOf('a', 'FIELD_SUPERVISOR', [])), 'FIELD');
  assert.equal(resolveReportType({ ...userOf('a', 'FIELD_SUPERVISOR', []),
    body: { report_type: 'LAB' } }), 'FIELD'); // ignored — role forces it
  assert.equal(resolveReportType(userOf('a', 'LAB_TECH', [])), 'LAB');
  assert.equal(resolveReportType({ ...userOf('a', 'SYS_ADMIN', []),
    body: { report_type: 'LAB' } }), 'LAB');
  assert.equal(resolveReportType({ ...userOf('a', 'SYS_ADMIN', []),
    body: {} }), 'FIELD');
});

test('createReport rejects callers without REPORT_CREATE', async () => {
  const req = { ...draftReq(), ...userOf('stake', 'STAKEHOLDER', STAKEHOLDER_PERMS) };
  const out = await call(createReport, req);
  assert.equal(out.code, 403);
});

test('createReport sets report_type per role and stores it', async () => {
  const req = { ...draftReq(), ...userOf('lab.tester', 'LAB_TECH', LAB_PERMS) };
  req.body.report_type = 'FIELD'; // client hint, must be ignored
  uuids.push(req.body.report_uuid);
  const out = await call(createReport, req);
  assert.equal(out.code, 200);
  const [[row]] = await db.query(
    'SELECT report_type, user_id FROM reports WHERE uuid = ?', [req.body.report_uuid]);
  assert.equal(row.report_type, 'LAB');
  assert.equal(row.user_id, 'lab.tester');
});

test('editReport: owner with _OWN can edit; a stranger without _ANY cannot',
  async () => {
    const req = { ...draftReq(), ...userOf('field.owner', 'FIELD_SUPERVISOR', FIELD_PERMS) };
    uuids.push(req.body.report_uuid);
    assert.equal((await call(createReport, req)).code, 200);

    const editReq = {
      params: { uuid: req.body.report_uuid },
      body: { comments: 'edited by owner' },
      ...userOf('field.owner', 'FIELD_SUPERVISOR', FIELD_PERMS),
    };
    const ok = await call(editReport, editReq);
    assert.equal(ok.code, 200);
    const [[row]] = await db.query(
      'SELECT comments FROM reports WHERE uuid = ?', [req.body.report_uuid]);
    assert.equal(row.comments, 'edited by owner');

    const strangerReq = {
      params: { uuid: req.body.report_uuid },
      body: { comments: 'should not land' },
      ...userOf('someone.else', 'FIELD_SUPERVISOR', FIELD_PERMS),
    };
    const forbidden = await call(editReport, strangerReq);
    assert.equal(forbidden.code, 403);

    const adminReq = {
      params: { uuid: req.body.report_uuid },
      body: { comments: 'edited by admin' },
      ...userOf('admin.river', 'SYS_ADMIN', ADMIN_PERMS),
    };
    const adminOk = await call(editReport, adminReq);
    assert.equal(adminOk.code, 200); // _ANY covers non-owner
  });

test('editReport 404s on an unknown uuid', async () => {
  const out = await call(editReport, {
    params: { uuid: crypto.randomUUID() },
    body: { comments: 'x' },
    ...userOf('admin.river', 'SYS_ADMIN', ADMIN_PERMS),
  });
  assert.equal(out.code, 404);
});

test('deleteReport: owner can delete their own; stranger cannot', async () => {
  const req = { ...draftReq(), ...userOf('field.owner2', 'FIELD_SUPERVISOR', FIELD_PERMS) };
  uuids.push(req.body.report_uuid);
  assert.equal((await call(createReport, req)).code, 200);

  const strangerDel = await call(deleteReport, {
    params: { uuid: req.body.report_uuid },
    ...userOf('someone.else', 'FIELD_SUPERVISOR', FIELD_PERMS),
  });
  assert.equal(strangerDel.code, 403);

  const ownerDel = await call(deleteReport, {
    params: { uuid: req.body.report_uuid },
    ...userOf('field.owner2', 'FIELD_SUPERVISOR', FIELD_PERMS),
  });
  assert.equal(ownerDel.code, 200);
  const [rows] = await db.query(
    'SELECT 1 FROM reports WHERE uuid = ?', [req.body.report_uuid]);
  assert.equal(rows.length, 0);
});
