const router = require('express').Router();
const bcrypt = require('bcryptjs');
const db = require('../db');
const { requirePermission } = require('../middleware/auth');

// GET /api/users — admin only; list for the user-management screen.
async function listUsers(req, res, next) {
  try {
    const [rows] = await db.query(
      `SELECT u.username, u.full_name, u.email, u.phone, r.role_code,
              u.is_active, u.force_password_change, u.last_login_at,
              u.created_at
         FROM users u JOIN roles r ON r.id = u.role_id
        ORDER BY u.username`);
    res.json(rows);
  } catch (err) {
    next(err);
  }
}

// POST /api/users {username, full_name, role_code, password, pin?} — admin
// only. New accounts must change their password on first login; pin is
// optional (field/lab roles need one for the app lock screen, others may not).
async function createUser(req, res, next) {
  try {
    const { username, full_name: fullName, role_code: roleCode,
      password, pin } = req.body || {};
    if (!username || !fullName || !roleCode || !password) {
      return res.status(400)
        .json({ error: 'username, full_name, role_code, password required' });
    }
    const [[role]] = await db.query(
      'SELECT id FROM roles WHERE role_code = ?', [roleCode]);
    if (!role) return res.status(400).json({ error: 'bad role_code' });
    await db.query(
      `INSERT INTO users (username, full_name, role_id, password_hash, pin_hash,
          force_password_change, is_active)
        VALUES (?, ?, ?, ?, ?, 1, 1)`,
      [username, fullName, role.id, await bcrypt.hash(String(password), 12),
        pin ? await bcrypt.hash(String(pin), 10) : null]);
    res.json({ ok: true });
  } catch (err) {
    if (err.code === 'ER_DUP_ENTRY') {
      return res.status(409).json({ error: 'username taken' });
    }
    next(err);
  }
}

// PATCH /api/users/:username {is_active?, password?, pin?, role_code?} —
// admin only. Deactivate = {is_active: false}; reset password/PIN by
// passing a new value (a reset password also forces a change on next login).
async function updateUser(req, res, next) {
  try {
    const sets = [];
    const args = [];
    if (req.body.is_active !== undefined) {
      sets.push('is_active = ?');
      args.push(req.body.is_active ? 1 : 0);
    }
    if (req.body.password) {
      sets.push('password_hash = ?', 'force_password_change = 1');
      args.push(await bcrypt.hash(String(req.body.password), 12));
    }
    if (req.body.pin) {
      sets.push('pin_hash = ?');
      args.push(await bcrypt.hash(String(req.body.pin), 10));
    }
    if (req.body.role_code) {
      const [[role]] = await db.query(
        'SELECT id FROM roles WHERE role_code = ?', [req.body.role_code]);
      if (!role) return res.status(400).json({ error: 'bad role_code' });
      sets.push('role_id = ?');
      args.push(role.id);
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
}

// Shelter assignment (admin only) — backs REPORT_VIEW_ASSIGNED scoping in
// routes/feed.js for FIELD_SUPERVISOR/LAB_TECH.
async function listUserShelters(req, res, next) {
  try {
    const [[user]] = await db.query(
      'SELECT id FROM users WHERE username = ?', [req.params.username]);
    if (!user) return res.status(404).json({ error: 'no such user' });
    const [rows] = await db.query(
      `SELECT shelter_code FROM user_shelter_assignments
        WHERE user_id = ? ORDER BY shelter_code`, [user.id]);
    res.json(rows.map((r) => r.shelter_code));
  } catch (err) {
    next(err);
  }
}

// POST /api/users/:username/shelters {shelter_codes: [...]} — adds (does
// not replace) assignments.
async function assignShelters(req, res, next) {
  try {
    const codes = req.body?.shelter_codes;
    if (!Array.isArray(codes) || !codes.length) {
      return res.status(400)
        .json({ error: 'shelter_codes must be a non-empty array' });
    }
    const [[user]] = await db.query(
      'SELECT id FROM users WHERE username = ?', [req.params.username]);
    if (!user) return res.status(404).json({ error: 'no such user' });
    await db.query(
      `INSERT IGNORE INTO user_shelter_assignments
        (user_id, shelter_code, assigned_by) VALUES ?`,
      [codes.map((c) => [user.id, c, req.user.user_id])]);
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}

async function unassignShelter(req, res, next) {
  try {
    const [[user]] = await db.query(
      'SELECT id FROM users WHERE username = ?', [req.params.username]);
    if (!user) return res.status(404).json({ error: 'no such user' });
    await db.query(
      `DELETE FROM user_shelter_assignments
        WHERE user_id = ? AND shelter_code = ?`,
      [user.id, req.params.shelterCode]);
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}

router.get('/users', requirePermission('USER_MANAGE'), listUsers);
router.post('/users', requirePermission('USER_MANAGE'), createUser);
router.patch('/users/:username', requirePermission('USER_MANAGE'), updateUser);
router.get('/users/:username/shelters', requirePermission('USER_MANAGE'), listUserShelters);
router.post('/users/:username/shelters', requirePermission('USER_MANAGE'), assignShelters);
router.delete('/users/:username/shelters/:shelterCode', requirePermission('USER_MANAGE'), unassignShelter);

// Exposed for direct unit testing — same pattern as routes/auth.js.
router.handlers = { listUsers, createUser, updateUser, listUserShelters,
  assignShelters, unassignShelter };

module.exports = router;
