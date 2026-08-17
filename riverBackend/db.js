const mysql = require('mysql2/promise');

// ponytail: env vars over a config layer; add dotenv when deploys need it.
module.exports = mysql.createPool({
  host: process.env.DB_HOST || 'localhost',
  user: process.env.DB_USER || 'root',
  password: process.env.DB_PASSWORD || '',
  database: process.env.DB_NAME || 'cmms_river',
});
