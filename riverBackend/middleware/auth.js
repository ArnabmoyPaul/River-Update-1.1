const jwt = require('jsonwebtoken');

// user = row from users JOIN roles (id, username, full_name, role_code).
// Permissions ride in the token: a permission change takes effect at the
// next refresh (≤15 min) — accepted in the spec.
const signAccessToken = (user, permissions) => jwt.sign(
  { sub: user.username, user_id: user.id, name: user.full_name,
    role_code: user.role_code, permissions, typ: 'access' },
  process.env.JWT_SECRET, { expiresIn: '15m' });

// Gates the app's lock screen only; requireAuth refuses typ:'pin'.
const signPinToken = (username) => jwt.sign(
  { sub: username, typ: 'pin' },
  process.env.JWT_SECRET, { expiresIn: '8h' });

function requireAuth(req, res, next) {
  const token = (req.headers.authorization || '').replace(/^Bearer /, '');
  try {
    const payload = jwt.verify(token, process.env.JWT_SECRET);
    if (payload.typ !== 'access') throw new Error('wrong token type');
    req.user = payload;
    next();
  } catch {
    res.status(401).json({ error: 'unauthorized' });
  }
}

const hasPerm = (req, code) =>
  Array.isArray(req.user?.permissions) && req.user.permissions.includes(code);

const requirePermission = (code) => (req, res, next) => (
  hasPerm(req, code) ? next() : res.status(403).json({ error: 'forbidden' }));

module.exports = { signAccessToken, signPinToken, requireAuth,
  requirePermission, hasPerm };
