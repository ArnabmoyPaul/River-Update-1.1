const test = require('node:test');
const assert = require('node:assert');
const crypto = require('crypto');
const db = require('../db');
const { feedFilters } = require('../routes/feed').handlers;

test('feedFilters: REPORT_VIEW_ALL gets no shelter restriction', () => {
  const req = { user: { permissions: ['REPORT_VIEW_ALL'] } };
  const { where, args } = feedFilters(req, {});
  assert.equal(where, '');
  assert.deepEqual(args, []);
});

test('feedFilters: REPORT_VIEW_ASSIGNED is scoped to the caller\'s shelters', () => {
  const req = { user: { user_id: 42, permissions: ['REPORT_VIEW_ASSIGNED'] } };
  const { where, args } = feedFilters(req, {});
  assert.match(where, /user_shelter_assignments/);
  assert.deepEqual(args, [42]);
});

test('feedFilters: neither permission sees nothing', () => {
  const req = { user: { permissions: [] } };
  const { where } = feedFilters(req, {});
  assert.match(where, /1 = 0/);
});

test('feedFilters integration: an assigned user only sees their shelter\'s reports',
  async () => {
    const [shelters] = await db.query(
      `SELECT DISTINCT shelter_code FROM reports WHERE shelter_code IS NOT NULL LIMIT 2`);
    if (shelters.length < 2) return; // not enough seed data locally — skip
    const [inShelter, outShelter] = shelters.map((s) => s.shelter_code);

    const [[role]] = await db.query(
      "SELECT id FROM roles WHERE role_code = 'FIELD_SUPERVISOR'");
    const username = `test.feed.${crypto.randomBytes(4).toString('hex')}`;
    const [u] = await db.query(
      `INSERT INTO users (username, full_name, role_id, password_hash, is_active)
        VALUES (?, 'Feed Test User', ?, 'x', 1)`, [username, role.id]);
    const userId = u.insertId;
    await db.query(
      'INSERT INTO user_shelter_assignments (user_id, shelter_code) VALUES (?, ?)',
      [userId, inShelter]);

    try {
      const req = { user: { user_id: userId, permissions: ['REPORT_VIEW_ASSIGNED'] } };
      const { where, args } = feedFilters(req, {});
      const [rows] = await db.query(
        `SELECT DISTINCT shelter_code FROM reports r ${where}`, args);
      const seen = rows.map((r) => r.shelter_code);
      assert.ok(seen.includes(inShelter));
      assert.ok(!seen.includes(outShelter));
    } finally {
      await db.query('DELETE FROM users WHERE id = ?', [userId]);
      await db.end();
    }
  });
