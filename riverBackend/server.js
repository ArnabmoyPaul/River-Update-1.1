const path = require('path');
const express = require('express');
const helmet = require('helmet');
const { requireAuth } = require('./middleware/auth');
const { buildLimiters } = require('./middleware/rate_limits');
const { apiAuditLog } = require('./middleware/api_audit_log');

(async () => {
  const app = express();
  app.set('trust proxy', 1); // nginx sits in front; req.ip = X-Forwarded-For
  app.use(helmet());
  app.use(express.json());
  app.use(apiAuditLog);

  const rl = await buildLimiters();

  app.get('/health', (req, res) => res.json({ ok: true }));

  // Only the credential-guessing surfaces get the strict login limiter —
  // the rest of /api/auth (refresh, me, logout...) would starve under it.
  app.use('/api/auth/login', rl.login);
  app.use('/api/auth/verify-pin', rl.login);
  app.use('/api', require('./routes/auth'));

  // Everything below needs a valid token; per-user limits after auth.
  app.use('/api', requireAuth, rl.general);
  app.use('/api/feed', rl.feed);
  app.use('/api/reports', rl.upload);
  // /uploads is exempt from per-user JSON limits (a feed screen loads
  // dozens of photos) — nginx's per-IP zone still covers it.
  app.use('/uploads', requireAuth,
    express.static(path.join(__dirname, 'uploads')));

  app.use('/api', require('./routes/tasks'));
  app.use('/api', require('./routes/reports'));
  app.use('/api', require('./routes/feed'));
  app.use('/api', require('./routes/hq_comments'));
  app.use('/api', require('./routes/users'));
  app.use('/api', require('./routes/shelters'));

  app.use((err, req, res, next) => {
    console.error(err);
    res.status(500).json({ error: 'internal server error' });
  });

  const port = process.env.PORT || 3000;
  const server = app.listen(port,
    () => console.log(`river-backend listening on :${port}`));
  // pm2 stop/reload: stop accepting new connections, drain, then exit.
  process.on('SIGINT', () => server.close(() => process.exit(0)));
})();
