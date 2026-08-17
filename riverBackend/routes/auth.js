const router = require('express').Router();
const crypto = require('crypto');
const bcrypt = require('bcryptjs');
const db = require('../db');
const { signAccessToken, signPinToken, requireAuth } = require('../middleware/auth');

const LOCK_THRESHOLD = 5;
const LOCK_MINUTES = 15;
const REFRESH_TTL_DAYS = 7;

const hashToken = (t) => crypto.createHash('sha256').update(t).digest('hex');

async function permissionsFor(roleId) {
  const [rows] = await db.query(
    `SELECT p.permission_code FROM role_permissions rp
       JOIN permissions p ON p.id = rp.permission_id
      WHERE rp.role_id = ?`, [roleId]);
  return rows.map((r) => r.permission_code);
}

async function loadUserByUsername(username) {
  const [rows] = await db.query(
    `SELECT u.*, r.role_code FROM users u
       JOIN roles r ON r.id = u.role_id
      WHERE u.username = ? AND u.is_active = 1`, [username]);
  return rows[0];
}

async function audit(userId, usernameAttempted, action, req, details) {
  await db.query(
    `INSERT INTO login_audit_log
      (user_id, username_attempted, action, ip_address, user_agent, device_id, details)
     VALUES (?, ?, ?, ?, ?, ?, ?)`,
    [userId, usernameAttempted, action, req.ip,
      req.headers['user-agent'] || null, (req.body || {}).device_id || null,
      details || null]);
}

// user must have: id, username, full_name, role_id, role_code.
async function issueTokenPair(user, req) {
  const permissions = await permissionsFor(user.role_id);
  const accessToken = signAccessToken(user, permissions);
  const refreshToken = crypto.randomUUID();
  const expiresAt = new Date(Date.now() + REFRESH_TTL_DAYS * 86_400_000);
  await db.query(
    `INSERT INTO refresh_tokens (user_id, token_hash, device_id, ip_address, expires_at)
      VALUES (?, ?, ?, ?, ?)`,
    [user.id, hashToken(refreshToken), (req.body || {}).device_id || null,
      req.ip, expiresAt]);
  return { accessToken, refreshToken, permissions };
}

const profileOf = (user, permissions) => ({
  user_id: user.username,
  full_name: user.full_name,
  role_code: user.role_code,
  permissions,
  force_password_change: !!user.force_password_change,
  has_pin: !!user.pin_hash,
});

// POST /api/auth/login {username, password, device_id?}
async function login(req, res, next) {
  try {
    const { username, password } = req.body || {};
    if (!username || !password) {
      return res.status(401).json({ error: 'invalid credentials' });
    }
    const user = await loadUserByUsername(username);
    if (!user) {
      await audit(null, username, 'LOGIN_FAILURE', req, 'no such user');
      return res.status(401).json({ error: 'invalid credentials' });
    }
    // Locked accounts are rejected before the password is even checked —
    // this also means a locked user never learns whether their guess was right.
    if (user.locked_until && new Date(user.locked_until) > new Date()) {
      return res.status(423).json({ error: 'account locked' });
    }
    const ok = await bcrypt.compare(String(password), user.password_hash);
    if (!ok) {
      const attempts = user.failed_login_attempts + 1;
      if (attempts >= LOCK_THRESHOLD) {
        await db.query(
          `UPDATE users SET failed_login_attempts = ?,
              locked_until = DATE_ADD(NOW(), INTERVAL ? MINUTE) WHERE id = ?`,
          [attempts, LOCK_MINUTES, user.id]);
        await audit(user.id, username, 'ACCOUNT_LOCKED', req,
          `${attempts} failed attempts`);
      } else {
        await db.query(
          'UPDATE users SET failed_login_attempts = ? WHERE id = ?',
          [attempts, user.id]);
      }
      await audit(user.id, username, 'LOGIN_FAILURE', req, 'bad password');
      return res.status(401).json({ error: 'invalid credentials' });
    }

    await db.query(
      `UPDATE users SET failed_login_attempts = 0, locked_until = NULL,
          last_login_at = NOW(), last_login_ip = ?,
          device_id = COALESCE(?, device_id) WHERE id = ?`,
      [req.ip, (req.body || {}).device_id || null, user.id]);
    const { accessToken, refreshToken, permissions } =
      await issueTokenPair(user, req);
    await audit(user.id, username, 'LOGIN_SUCCESS', req, null);
    res.json({
      access_token: accessToken,
      refresh_token: refreshToken,
      expires_in: 900,
      user: profileOf(user, permissions),
    });
  } catch (err) {
    next(err);
  }
}

// POST /api/auth/refresh {refresh_token}
async function refresh(req, res, next) {
  try {
    const { refresh_token: refreshToken } = req.body || {};
    if (!refreshToken) return res.status(401).json({ error: 'invalid refresh token' });
    const [rows] = await db.query(
      `SELECT u.id, u.username, u.full_name, u.role_id, u.is_active,
              u.force_password_change, u.pin_hash, r.role_code,
              rt.id AS refresh_row_id, rt.expires_at, rt.revoked_at
         FROM refresh_tokens rt
         JOIN users u ON u.id = rt.user_id
         JOIN roles r ON r.id = u.role_id
        WHERE rt.token_hash = ?`, [hashToken(refreshToken)]);
    const row = rows[0];
    if (!row) return res.status(401).json({ error: 'invalid refresh token' });

    if (row.revoked_at) {
      // Reuse of an already-rotated token is a theft signal — burn every
      // live session for this user, not just the one that got replayed.
      await db.query(
        `UPDATE refresh_tokens SET revoked_at = NOW()
          WHERE user_id = ? AND revoked_at IS NULL`, [row.id]);
      await audit(row.id, row.username, 'ACCOUNT_LOCKED', req,
        'refresh token reuse detected — all sessions revoked');
      return res.status(401).json({ error: 'invalid refresh token' });
    }
    if (new Date(row.expires_at) < new Date() || !row.is_active) {
      return res.status(401).json({ error: 'invalid refresh token' });
    }

    await db.query('UPDATE refresh_tokens SET revoked_at = NOW() WHERE id = ?',
      [row.refresh_row_id]);
    const { accessToken, refreshToken: newRefresh, permissions } =
      await issueTokenPair(row, req);
    await audit(row.id, row.username, 'TOKEN_REFRESH', req, null);
    res.json({
      access_token: accessToken,
      refresh_token: newRefresh,
      expires_in: 900,
      user: profileOf(row, permissions),
    });
  } catch (err) {
    next(err);
  }
}

// POST /api/auth/logout {refresh_token} — no access token required, so a
// client with a stale/expired access token can still end its session.
async function logout(req, res, next) {
  try {
    const { refresh_token: refreshToken } = req.body || {};
    if (refreshToken) {
      const hash = hashToken(refreshToken);
      const [rows] = await db.query(
        'SELECT user_id FROM refresh_tokens WHERE token_hash = ?', [hash]);
      await db.query(
        `UPDATE refresh_tokens SET revoked_at = NOW()
          WHERE token_hash = ? AND revoked_at IS NULL`, [hash]);
      if (rows[0]) await audit(rows[0].user_id, null, 'LOGOUT', req, null);
    }
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}

// POST /api/auth/logout-all — revoke every refresh token for the caller.
async function logoutAll(req, res, next) {
  try {
    await db.query(
      `UPDATE refresh_tokens SET revoked_at = NOW()
        WHERE user_id = ? AND revoked_at IS NULL`, [req.user.user_id]);
    await audit(req.user.user_id, req.user.sub, 'LOGOUT', req, 'logout-all');
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}

// POST /api/auth/verify-pin {pin} — gates the app lock screen only.
async function verifyPin(req, res, next) {
  try {
    const { pin } = req.body || {};
    if (!pin) return res.status(401).json({ error: 'invalid pin' });
    const [rows] = await db.query(
      'SELECT pin_hash FROM users WHERE id = ?', [req.user.user_id]);
    const user = rows[0];
    if (!user?.pin_hash || !(await bcrypt.compare(String(pin), user.pin_hash))) {
      return res.status(401).json({ error: 'invalid pin' });
    }
    res.json({ pin_token: signPinToken(req.user.sub), expires_in: 8 * 3600 });
  } catch (err) {
    next(err);
  }
}

// POST /api/auth/change-password {current_password, new_password, refresh_token?}
async function changePassword(req, res, next) {
  try {
    const { current_password: current, new_password: next_,
      refresh_token: keep } = req.body || {};
    if (!current || !next_) {
      return res.status(400)
        .json({ error: 'current_password and new_password required' });
    }
    const [rows] = await db.query('SELECT * FROM users WHERE id = ?',
      [req.user.user_id]);
    const user = rows[0];
    if (!user || !(await bcrypt.compare(String(current), user.password_hash))) {
      return res.status(401).json({ error: 'invalid credentials' });
    }
    await db.query(
      `UPDATE users SET password_hash = ?, force_password_change = 0,
          password_changed_at = NOW() WHERE id = ?`,
      [await bcrypt.hash(String(next_), 12), user.id]);
    // Revoke every other session; keep the caller's own if it told us which
    // one that is, so changing your password doesn't also log you out.
    const keepHash = keep ? hashToken(keep) : null;
    await db.query(
      `UPDATE refresh_tokens SET revoked_at = NOW()
        WHERE user_id = ? AND revoked_at IS NULL AND token_hash <> COALESCE(?, '')`,
      [user.id, keepHash]);
    await audit(user.id, user.username, 'PASSWORD_CHANGE', req, null);
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}

function forgotPassword(req, res) {
  res.status(501).json({ error: 'not implemented' });
}

// GET /api/auth/me
async function me(req, res, next) {
  try {
    const user = await loadUserByUsername(req.user.sub);
    if (!user) return res.status(401).json({ error: 'unauthorized' });
    const permissions = await permissionsFor(user.role_id);
    res.json(profileOf(user, permissions));
  } catch (err) {
    next(err);
  }
}

router.post('/auth/login', login);
router.post('/auth/refresh', refresh);
router.post('/auth/logout', logout);
router.post('/auth/logout-all', requireAuth, logoutAll);
router.post('/auth/verify-pin', requireAuth, verifyPin);
router.post('/auth/change-password', requireAuth, changePassword);
router.post('/auth/forgot-password', forgotPassword);
router.get('/auth/me', requireAuth, me);

// Exposed for direct unit testing (see tests/auth_routes.test.js) —
// bypasses Express routing/rate-limiting, same pattern tests/auth.test.js
// already uses for middleware.
router.handlers = { login, refresh, logout, logoutAll, verifyPin,
  changePassword, forgotPassword, me };

module.exports = router;
