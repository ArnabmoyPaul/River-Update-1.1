// Integration tests against the real local dev DB (no test-DB abstraction
// exists in this codebase yet — see routes/reports.js etc, all use the
// shared `db` pool directly). Run with: node --env-file=.env --test
// tests/auth_routes.test.js
//
// Handlers are called directly (same pattern as tests/auth.test.js uses for
// middleware) rather than through Express/HTTP — no supertest dependency
// needed for what a few fake req/res objects can do.
const test = require('node:test');
const assert = require('node:assert');
const bcrypt = require('bcryptjs');
const db = require('../db');
const { login, refresh, logout, logoutAll, verifyPin, changePassword,
  forgotPassword, me } = require('../routes/auth').handlers;

const USERNAME = 'test.phase2.auth';
const PASSWORD = 'CorrectHorse1!';
const PIN = '4321';
const IP = '203.0.113.7'; // TEST-NET-3 — never a real caller

const call = (handler, r) => new Promise((resolve) => {
  const res = {
    status(c) { this.code = c; return this; },
    json(b) { resolve({ code: this.code || 200, body: b }); },
  };
  const next = (err) => resolve({ code: 500, body: { error: String(err) } });
  handler(r, res, next);
});
const req = (overrides) => ({ ip: IP, headers: {}, body: {}, ...overrides });

let userId;

test.before(async () => {
  await db.query('DELETE FROM users WHERE username = ?', [USERNAME]);
  const [[role]] = await db.query(
    "SELECT id FROM roles WHERE role_code = 'FIELD_SUPERVISOR'");
  const [r] = await db.query(
    `INSERT INTO users (username, full_name, role_id, password_hash, pin_hash, is_active)
      VALUES (?, 'Test Phase2 User', ?, ?, ?, 1)`,
    [USERNAME, role.id, await bcrypt.hash(PASSWORD, 12),
      await bcrypt.hash(PIN, 10)]);
  userId = r.insertId;
});

test.after(async () => {
  await db.query('DELETE FROM users WHERE id = ?', [userId]);
  await db.query('DELETE FROM login_audit_log WHERE user_id = ?', [userId]);
  await db.end();
});

test('login: 5 wrong passwords lock the account for 15 minutes', async () => {
  for (let i = 0; i < 5; i++) {
    const out = await call(login,
      req({ body: { username: USERNAME, password: 'wrong' } }));
    assert.equal(out.code, 401);
  }
  const locked = await call(login,
    req({ body: { username: USERNAME, password: PASSWORD } })); // correct
  assert.equal(locked.code, 423);

  await db.query(
    `UPDATE users SET failed_login_attempts = 0, locked_until = NULL
      WHERE id = ?`, [userId]);
});

test('login succeeds, refresh rotates the token, reuse revokes all sessions',
  async () => {
    const loginOut = await call(login,
      req({ body: { username: USERNAME, password: PASSWORD } }));
    assert.equal(loginOut.code, 200);
    assert.ok(loginOut.body.access_token);
    const firstRefresh = loginOut.body.refresh_token;

    const r1 = await call(refresh, req({ body: { refresh_token: firstRefresh } }));
    assert.equal(r1.code, 200);
    const secondRefresh = r1.body.refresh_token;
    assert.notEqual(secondRefresh, firstRefresh);

    // Replaying the now-rotated-away token must fail...
    const reuse = await call(refresh, req({ body: { refresh_token: firstRefresh } }));
    assert.equal(reuse.code, 401);

    // ...and burn the second (still-valid-looking) token too.
    const afterReuse = await call(refresh, req({ body: { refresh_token: secondRefresh } }));
    assert.equal(afterReuse.code, 401);
  });

test('me returns the FIELD_SUPERVISOR permission set', async () => {
  const out = await call(me, req({ user: { sub: USERNAME } }));
  assert.equal(out.code, 200);
  assert.equal(out.body.role_code, 'FIELD_SUPERVISOR');
  assert.deepEqual(out.body.permissions.slice().sort(), [
    'FEED_VIEW', 'REPORT_CREATE', 'REPORT_DELETE_OWN', 'REPORT_EDIT_OWN',
    'REPORT_VIEW_ASSIGNED',
  ]);
});

test('change-password requires the current password, then rejects the old one',
  async () => {
    const bad = await call(changePassword, req({
      user: { user_id: userId },
      body: { current_password: 'nope', new_password: 'NewPass1!' } }));
    assert.equal(bad.code, 401);

    const ok = await call(changePassword, req({
      user: { user_id: userId },
      body: { current_password: PASSWORD, new_password: 'NewPass1!' } }));
    assert.equal(ok.code, 200);

    const oldPw = await call(login,
      req({ body: { username: USERNAME, password: PASSWORD } }));
    assert.equal(oldPw.code, 401);
    const newPw = await call(login,
      req({ body: { username: USERNAME, password: 'NewPass1!' } }));
    assert.equal(newPw.code, 200);
  });

test('verify-pin checks the PIN and issues a pin token', async () => {
  const bad = await call(verifyPin, req({
    user: { user_id: userId, sub: USERNAME }, body: { pin: '0000' } }));
  assert.equal(bad.code, 401);
  const ok = await call(verifyPin, req({
    user: { user_id: userId, sub: USERNAME }, body: { pin: PIN } }));
  assert.equal(ok.code, 200);
  assert.ok(ok.body.pin_token);
});

test('logout revokes the given token; logout-all revokes every session',
  async () => {
    const first = await call(login,
      req({ body: { username: USERNAME, password: 'NewPass1!' } }));
    const rt = first.body.refresh_token;
    const out = await call(logout, req({ body: { refresh_token: rt } }));
    assert.equal(out.code, 200);
    const afterLogout = await call(refresh, req({ body: { refresh_token: rt } }));
    assert.equal(afterLogout.code, 401);

    const second = await call(login,
      req({ body: { username: USERNAME, password: 'NewPass1!' } }));
    await call(login,
      req({ body: { username: USERNAME, password: 'NewPass1!' } })); // 3rd session
    const all = await call(logoutAll,
      req({ user: { user_id: userId, sub: USERNAME } }));
    assert.equal(all.code, 200);
    const afterAll = await call(refresh,
      req({ body: { refresh_token: second.body.refresh_token } }));
    assert.equal(afterAll.code, 401);
  });

test('forgot-password is not implemented', async () => {
  const out = await call(forgotPassword, req());
  assert.equal(out.code, 501);
});
