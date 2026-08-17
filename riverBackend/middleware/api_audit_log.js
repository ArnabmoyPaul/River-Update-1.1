const db = require('../db');

// GET requests are noisy (feed polling) and low-risk; log everything else,
// plus the whole /api/auth surface since that's where account state changes.
const shouldLog = (req) =>
  req.method !== 'GET' || req.path.startsWith('/api/auth');

// Fire-and-forget: audit logging must never slow down or fail a request.
// req.user isn't set yet when this middleware runs (it's mounted before
// requireAuth), but the insert happens on res.on('finish') — by then any
// downstream requireAuth has already attached req.user, if the route needed it.
function apiAuditLog(req, res, next) {
  if (!shouldLog(req)) return next();
  const start = Date.now();
  res.on('finish', () => {
    const body = req.path.startsWith('/api/auth')
      ? '[REDACTED]'
      : JSON.stringify(req.body || {}).slice(0, 2000);
    db.query(
      `INSERT INTO api_audit_log
        (user_id, endpoint, method, request_body, response_status, ip_address, execution_time_ms)
       VALUES (?, ?, ?, ?, ?, ?, ?)`,
      [req.user?.user_id ?? null, req.path, req.method, body,
        res.statusCode, req.ip, Date.now() - start])
      .catch((e) => console.warn('api_audit_log insert failed:', e.message));
  });
  next();
}

module.exports = { apiAuditLog, shouldLog };
