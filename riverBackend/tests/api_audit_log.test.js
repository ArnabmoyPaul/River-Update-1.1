const test = require('node:test');
const assert = require('node:assert');
const { shouldLog } = require('../middleware/api_audit_log');

test('shouldLog: GETs outside /api/auth are skipped, everything else logs', () => {
  assert.equal(shouldLog({ method: 'GET', path: '/api/feed' }), false);
  assert.equal(shouldLog({ method: 'GET', path: '/api/auth/me' }), true);
  assert.equal(shouldLog({ method: 'POST', path: '/api/reports' }), true);
  assert.equal(shouldLog({ method: 'POST', path: '/api/auth/login' }), true);
});
