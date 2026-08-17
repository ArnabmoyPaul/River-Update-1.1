// Integration tests against the real local dev DB — same pattern as
// tests/auth_routes.test.js. Run with:
//   node --env-file=.env --test tests/users.test.js
const test = require('node:test');
const assert = require('node:assert');
const bcrypt = require('bcryptjs');
const db = require('../db');
const { listUsers, createUser, updateUser, listUserShelters, assignShelters,
  unassignShelter } = require('../routes/users').handlers;

const call = (handler, r) => new Promise((resolve) => {
  const res = {
    status(c) { this.code = c; return this; },
    json(b) { resolve({ code: this.code || 200, body: b }); },
  };
  const next = (err) => resolve({ code: 500, body: { error: String(err) } });
  handler(r, res, next);
});

const USERNAME = 'test.phase2.users';
const req = (overrides) => ({ user: { user_id: 1 }, body: {}, params: {}, ...overrides });

test.after(async () => {
  await db.query('DELETE FROM users WHERE username = ?', [USERNAME]);
  await db.end();
});

test('createUser: rejects a bad role_code, then succeeds and rejects a dup',
  async () => {
    const bad = await call(createUser, req({ body: {
      username: USERNAME, full_name: 'Test User', role_code: 'NOT_A_ROLE',
      password: 'Passw0rd!' } }));
    assert.equal(bad.code, 400);

    const ok = await call(createUser, req({ body: {
      username: USERNAME, full_name: 'Test User', role_code: 'HQ_USER',
      password: 'Passw0rd!' } }));
    assert.equal(ok.code, 200);

    const dup = await call(createUser, req({ body: {
      username: USERNAME, full_name: 'Test User', role_code: 'HQ_USER',
      password: 'Passw0rd!' } }));
    assert.equal(dup.code, 409);

    const [[row]] = await db.query(
      'SELECT force_password_change, pin_hash FROM users WHERE username = ?',
      [USERNAME]);
    assert.equal(row.force_password_change, 1);
    assert.equal(row.pin_hash, null);
  });

test('createUser appears in listUsers', async () => {
  const out = await call(listUsers, req());
  assert.equal(out.code, 200);
  assert.ok(out.body.some((u) => u.username === USERNAME && u.role_code === 'HQ_USER'));
});

test('updateUser: deactivates, resets password (forces change), changes role',
  async () => {
    const deactivated = await call(updateUser,
      req({ params: { username: USERNAME }, body: { is_active: false } }));
    assert.equal(deactivated.code, 200);

    const resetPw = await call(updateUser, req({
      params: { username: USERNAME }, body: { password: 'NewPassw0rd!' } }));
    assert.equal(resetPw.code, 200);

    const roleChange = await call(updateUser, req({
      params: { username: USERNAME }, body: { role_code: 'STAKEHOLDER' } }));
    assert.equal(roleChange.code, 200);

    const [[row]] = await db.query(
      `SELECT u.is_active, u.password_hash, u.force_password_change, r.role_code
         FROM users u JOIN roles r ON r.id = u.role_id WHERE u.username = ?`,
      [USERNAME]);
    assert.equal(row.is_active, 0);
    assert.equal(row.force_password_change, 1);
    assert.equal(row.role_code, 'STAKEHOLDER');
    assert.ok(await bcrypt.compare('NewPassw0rd!', row.password_hash));

    const noSuchUser = await call(updateUser, req({
      params: { username: 'nope.nobody' }, body: { is_active: true } }));
    assert.equal(noSuchUser.code, 404);

    const nothing = await call(updateUser,
      req({ params: { username: USERNAME }, body: {} }));
    assert.equal(nothing.code, 400);
  });

test('shelter assignment: assign, list, unassign', async () => {
  const [[shelter]] = await db.query('SELECT shelter_code FROM shelters LIMIT 1');
  const assign = await call(assignShelters, req({
    params: { username: USERNAME }, body: { shelter_codes: [shelter.shelter_code] } }));
  assert.equal(assign.code, 200);

  const list = await call(listUserShelters, req({ params: { username: USERNAME } }));
  assert.equal(list.code, 200);
  assert.ok(list.body.includes(shelter.shelter_code));

  const remove = await call(unassignShelter, req({
    params: { username: USERNAME, shelterCode: shelter.shelter_code } }));
  assert.equal(remove.code, 200);

  const listAfter = await call(listUserShelters, req({ params: { username: USERNAME } }));
  assert.ok(!listAfter.body.includes(shelter.shelter_code));
});
