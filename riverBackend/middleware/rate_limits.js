const { rateLimit } = require('express-rate-limit');
const { RedisStore } = require('rate-limit-redis');
const { createClient } = require('redis');

// requireAuth runs before the per-user limiters, so req.user is always set
// on those paths; login is keyed by IP (the default).
const byUser = (req) => req.user?.sub ?? 'anon';

const make = (opts) => rateLimit({
  standardHeaders: true, // RateLimit-* headers + Retry-After on the 429
  legacyHeaders: false,
  passOnStoreError: true, // redis dying mid-run must not 500 every request
  ...opts,
});

// Counters live in redis so all pm2 instances share one view. If redis is
// down at boot we fail open to per-instance memory counters.
// ponytail: memory fallback makes limits ~3x looser (one counter per
// instance); fine until redis is back — pm2 restart re-attaches it.
async function buildLimiters() {
  let store;
  try {
    const client = createClient({
      url: process.env.REDIS_URL || 'redis://127.0.0.1:6379',
      RESP: 2, // Windows redis build is 5.0 — no HELLO/RESP3
      // Fail fast at boot instead of retrying forever; a boot-time outage
      // means memory counters until the next pm2 restart.
      socket: { connectTimeout: 2000, reconnectStrategy: false },
    });
    client.on('error', (e) => console.warn('redis:', e.message));
    await client.connect();
    store = (prefix) => new RedisStore({
      prefix, sendCommand: (...args) => client.sendCommand(args),
    });
    console.log('rate limits: redis-backed');
  } catch {
    console.warn('rate limits: redis unreachable — per-instance memory');
  }
  const s = (prefix) => (store ? { store: store(prefix) } : {});
  return {
    login: make({ windowMs: 15 * 60_000, limit: 5, ...s('rl:login:') }),
    general: make({ windowMs: 60_000, limit: 1000,
      keyGenerator: byUser, ...s('rl:gen:') }),
    feed: make({ windowMs: 60_000, limit: 30,
      keyGenerator: byUser, ...s('rl:feed:') }),
    upload: make({ windowMs: 60 * 60_000, limit: 10,
      keyGenerator: byUser, ...s('rl:up:') }),
  };
}

module.exports = { buildLimiters };
