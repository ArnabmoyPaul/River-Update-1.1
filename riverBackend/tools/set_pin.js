// node --env-file=.env tools/set_pin.js <username> <pin>
// Bootstraps/resets a user's PIN (the admin "reset PIN" tool — no UI).
const bcrypt = require('bcryptjs');
const db = require('../db');

(async () => {
  const [username, pin] = process.argv.slice(2);
  if (!username || !pin) {
    console.error('usage: node tools/set_pin.js <username> <pin>');
    process.exit(1);
  }
  const [r] = await db.query(
    'UPDATE users SET pin_hash = ? WHERE username = ?',
    [await bcrypt.hash(String(pin), 10), username]);
  console.log(r.affectedRows
    ? `PIN updated for ${username}` : `no such user: ${username}`);
  process.exit(0);
})();
