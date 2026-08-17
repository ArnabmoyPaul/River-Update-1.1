const test = require('node:test');
const assert = require('node:assert');

process.env.JWT_SECRET = 'test-secret';

const jwt = require('jsonwebtoken');
const { signAccessToken, signPinToken, requireAuth, requirePermission,
  hasPerm } = require('../middleware/auth');

const USER = { id: 7, username: 'mis.river', full_name: 'Arnob Moy Paul',
  role_code: 'FIELD_SUPERVISOR' };
const PERMS = ['REPORT_CREATE', 'FEED_VIEW'];

// Runs an express-style middleware against a fake req; resolves with the
// status code it answered (200 = called next()).
const run = (mw, req) => new Promise((resolve) => {
  const res = {
    status(c) { this.code = c; return this; },
    json() { resolve({ req, code: this.code }); },
  };
  mw(req, res, () => resolve({ req, code: 200 }));
});
const reqWith = (token) =>
  ({ headers: token ? { authorization: `Bearer ${token}` } : {} });

test('access token carries the full contract', () => {
  const t = jwt.verify(signAccessToken(USER, PERMS), 'test-secret');
  assert.equal(t.sub, 'mis.river');
  assert.equal(t.user_id, 7);
  assert.equal(t.role_code, 'FIELD_SUPERVISOR');
  assert.deepEqual(t.permissions, PERMS);
  assert.equal(t.typ, 'access');
  assert.equal(t.exp - t.iat, 15 * 60);
});

test('requireAuth rejects missing and garbage tokens', async () => {
  assert.equal((await run(requireAuth, reqWith(null))).code, 401);
  assert.equal((await run(requireAuth, reqWith('garbage'))).code, 401);
});

test('requireAuth accepts a valid access token and attaches req.user', async () => {
  const out = await run(requireAuth,
    reqWith(signAccessToken(USER, PERMS)));
  assert.equal(out.code, 200);
  assert.equal(out.req.user.sub, 'mis.river');
  assert.equal(out.req.user.user_id, 7);
  assert.deepEqual(out.req.user.permissions, PERMS);
});

test('requireAuth rejects a PIN token — not an API credential', async () => {
  const out = await run(requireAuth, reqWith(signPinToken('mis.river')));
  assert.equal(out.code, 401);
});

test('requireAuth rejects expired tokens', async () => {
  const dead = jwt.sign({ sub: 'x', typ: 'access' }, 'test-secret',
    { expiresIn: '-1s' });
  assert.equal((await run(requireAuth, reqWith(dead))).code, 401);
});

test('requirePermission gates on the permissions array', async () => {
  const req = { user: { permissions: PERMS } };
  assert.equal((await run(requirePermission('REPORT_CREATE'), req)).code, 200);
  assert.equal((await run(requirePermission('USER_MANAGE'), req)).code, 403);
  assert.equal((await run(requirePermission('X'), {})).code, 403); // no req.user
  assert.ok(hasPerm(req, 'FEED_VIEW'));
  assert.ok(!hasPerm(req, 'REPORT_EDIT_ANY'));
});

test('PIN token shape', () => {
  const t = jwt.verify(signPinToken('mis.river'), 'test-secret');
  assert.equal(t.sub, 'mis.river');
  assert.equal(t.typ, 'pin');
  assert.equal(t.exp - t.iat, 8 * 60 * 60);
});
