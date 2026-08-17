// tools/migrate_phase2.js — idempotent; run:
//   node --env-file=.env tools/migrate_phase2.js
// Prints generated initial passwords ONCE (first run only) — record them.
const crypto = require('crypto');
const bcrypt = require('bcryptjs');
const db = require('../db');

const q = (sql, args) => db.query(sql, args);

async function has(table, column) {
  const [r] = await q(
    `SELECT 1 FROM information_schema.columns
      WHERE table_schema = DATABASE() AND table_name = ? AND column_name = ?`,
    [table, column]);
  return r.length > 0;
}

const ROLES = [
  ['System Admin', 'SYS_ADMIN', 'ICT Consultant, MIS Specialist, Database Specialist, Data Analyst — Full system access'],
  ['HQ User', 'HQ_USER', 'HQ staff — Can view all reports and add comments only'],
  ['Field Supervisor', 'FIELD_SUPERVISOR', 'Field supervisor — Can create/edit own reports, view assigned shelters'],
  ['Lab Technician', 'LAB_TECH', 'Lab technician — Can create lab test reports only'],
  ['Stakeholder', 'STAKEHOLDER', 'D&SC, Funder — Read-only access to reports and dashboard'],
];

// [code, description, [role_codes...]] — the spec's matrix, verbatim.
const PERMS = [
  ['REPORT_CREATE', 'Create new report', ['SYS_ADMIN', 'FIELD_SUPERVISOR', 'LAB_TECH']],
  ['REPORT_EDIT_OWN', 'Edit own reports', ['SYS_ADMIN', 'FIELD_SUPERVISOR', 'LAB_TECH']],
  ['REPORT_EDIT_ANY', 'Edit any report', ['SYS_ADMIN']],
  ['REPORT_DELETE_OWN', 'Delete own reports', ['SYS_ADMIN', 'FIELD_SUPERVISOR', 'LAB_TECH']],
  ['REPORT_DELETE_ANY', 'Delete any report', ['SYS_ADMIN']],
  ['REPORT_VIEW_ALL', 'View all reports', ['SYS_ADMIN', 'HQ_USER', 'STAKEHOLDER']],
  ['REPORT_VIEW_ASSIGNED', 'View assigned shelters only', ['FIELD_SUPERVISOR', 'LAB_TECH']],
  ['COMMENT_ADD', 'Add comments to reports', ['SYS_ADMIN', 'HQ_USER']],
  ['COMMENT_EDIT_OWN', 'Edit own comments', ['SYS_ADMIN', 'HQ_USER']],
  ['COMMENT_DELETE_ANY', 'Delete any comment', ['SYS_ADMIN']],
  ['USER_MANAGE', 'Create/edit/disable users', ['SYS_ADMIN']],
  ['ROLE_MANAGE', 'Assign roles to users', ['SYS_ADMIN']],
  ['SHELTER_MANAGE', 'Add/edit shelter codes', ['SYS_ADMIN']],
  ['FEED_VIEW', 'View feed page', ['SYS_ADMIN', 'HQ_USER', 'FIELD_SUPERVISOR', 'LAB_TECH', 'STAKEHOLDER']],
  ['EXPORT_DATA', 'Export reports/data', ['SYS_ADMIN', 'HQ_USER', 'STAKEHOLDER']],
  ['SYSTEM_CONFIG', 'Change system settings', ['SYS_ADMIN']],
];

const GROUPS = [
  ['D&SC', 'D&SC'], ['Funders', 'FUNDER'], ['Field Users', 'FIELD_USER'],
  ['HQ', 'HQ'], ['Administrators', 'ADMIN'],
];

(async () => {
  // --- tables (spec DDL, IF NOT EXISTS so re-runs are no-ops) ---
  await q(`CREATE TABLE IF NOT EXISTS roles (
    id INT PRIMARY KEY AUTO_INCREMENT,
    role_name VARCHAR(50) UNIQUE NOT NULL,
    role_code VARCHAR(20) UNIQUE NOT NULL,
    description TEXT,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP)`);

  await q(`CREATE TABLE IF NOT EXISTS user_groups (
    id INT PRIMARY KEY AUTO_INCREMENT,
    group_name VARCHAR(100) NOT NULL,
    group_type ENUM('D&SC','FUNDER','FIELD_USER','HQ','ADMIN') NOT NULL,
    description TEXT,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP)`);

  await q(`CREATE TABLE IF NOT EXISTS permissions (
    id INT PRIMARY KEY AUTO_INCREMENT,
    permission_code VARCHAR(40) UNIQUE NOT NULL,
    description VARCHAR(255),
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP)`);

  await q(`CREATE TABLE IF NOT EXISTS role_permissions (
    role_id INT NOT NULL,
    permission_id INT NOT NULL,
    PRIMARY KEY (role_id, permission_id),
    FOREIGN KEY (role_id) REFERENCES roles(id),
    FOREIGN KEY (permission_id) REFERENCES permissions(id))`);

  // Pre-Phase-2 base tables — originally created ad hoc and never checked
  // into schema.sql. Shaped to match the Phase-2-complete columns directly
  // (the addCols loop below no-ops on every column since they already
  // exist), so a fresh database only needs this script + schema.sql.
  await q(`CREATE TABLE IF NOT EXISTS users (
    id INT PRIMARY KEY AUTO_INCREMENT,
    username VARCHAR(50) UNIQUE NOT NULL,
    full_name VARCHAR(100),
    pin_hash VARCHAR(255),
    is_active TINYINT(1) DEFAULT 1,
    password_hash VARCHAR(255) NOT NULL,
    role_id INT NOT NULL,
    group_id INT,
    email VARCHAR(100) UNIQUE,
    phone VARCHAR(20),
    failed_login_attempts INT DEFAULT 0,
    locked_until TIMESTAMP NULL,
    last_login_at TIMESTAMP NULL,
    last_login_ip VARCHAR(45),
    password_changed_at TIMESTAMP NULL DEFAULT CURRENT_TIMESTAMP,
    force_password_change TINYINT(1) DEFAULT 0,
    device_id VARCHAR(255),
    fcm_token VARCHAR(255),
    is_verified TINYINT(1) DEFAULT 0,
    created_by INT,
    created_at TIMESTAMP NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
    INDEX idx_role (role_id),
    INDEX idx_active (is_active),
    CONSTRAINT fk_users_role FOREIGN KEY (role_id) REFERENCES roles(id),
    CONSTRAINT fk_users_group FOREIGN KEY (group_id) REFERENCES user_groups(id))`);

  await q(`CREATE TABLE IF NOT EXISTS shelters (
    id INT PRIMARY KEY AUTO_INCREMENT,
    shelter_code VARCHAR(20) UNIQUE NOT NULL,
    shelter_name VARCHAR(255),
    district VARCHAR(100),
    division VARCHAR(100),
    latitude DECIMAL(10,8),
    longitude DECIMAL(11,8),
    status ENUM('active','inactive') DEFAULT 'active',
    upazila VARCHAR(100),
    union_name VARCHAR(100),
    mouza VARCHAR(150),
    village VARCHAR(150),
    education_id VARCHAR(20),
    option_no TINYINT,
    note VARCHAR(255),
    created_at TIMESTAMP NULL DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_search (shelter_code, shelter_name))`);

  await q(`CREATE TABLE IF NOT EXISTS refresh_tokens (
    id INT PRIMARY KEY AUTO_INCREMENT,
    user_id INT NOT NULL,
    token_hash VARCHAR(255) NOT NULL,
    device_id VARCHAR(255),
    ip_address VARCHAR(45),
    expires_at TIMESTAMP NOT NULL,
    revoked_at TIMESTAMP NULL,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_token (token_hash),
    INDEX idx_user (user_id))`);

  await q(`CREATE TABLE IF NOT EXISTS login_audit_log (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    user_id INT,
    username_attempted VARCHAR(50),
    action ENUM('LOGIN_SUCCESS','LOGIN_FAILURE','LOGOUT','TOKEN_REFRESH','PASSWORD_CHANGE','ACCOUNT_LOCKED') NOT NULL,
    ip_address VARCHAR(45),
    user_agent TEXT,
    device_id VARCHAR(255),
    location VARCHAR(100),
    details TEXT,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_user (user_id),
    INDEX idx_action (action),
    INDEX idx_created (created_at))`);

  await q(`CREATE TABLE IF NOT EXISTS api_audit_log (
    id BIGINT PRIMARY KEY AUTO_INCREMENT,
    user_id INT,
    endpoint VARCHAR(255) NOT NULL,
    method VARCHAR(10) NOT NULL,
    request_body TEXT,
    response_status INT,
    ip_address VARCHAR(45),
    execution_time_ms INT,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_user (user_id),
    INDEX idx_endpoint (endpoint),
    INDEX idx_created (created_at))`);

  await q(`CREATE TABLE IF NOT EXISTS user_shelter_assignments (
    id INT PRIMARY KEY AUTO_INCREMENT,
    user_id INT NOT NULL,
    shelter_code VARCHAR(20) NOT NULL,
    assigned_by INT,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uniq_user_shelter (user_id, shelter_code),
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE)`);

  // --- seeds (INSERT IGNORE keyed on unique columns) ---
  for (const [name, code, desc] of ROLES) {
    await q(`INSERT IGNORE INTO roles (role_name, role_code, description)
              VALUES (?, ?, ?)`, [name, code, desc]);
  }
  for (const [code, desc] of PERMS) {
    await q(`INSERT IGNORE INTO permissions (permission_code, description)
              VALUES (?, ?)`, [code, desc]);
  }
  for (const [code, , roleCodes] of PERMS) {
    for (const rc of roleCodes) {
      await q(`INSERT IGNORE INTO role_permissions (role_id, permission_id)
                SELECT r.id, p.id FROM roles r, permissions p
                 WHERE r.role_code = ? AND p.permission_code = ?`, [rc, code]);
    }
  }
  for (const [name, type] of GROUPS) {
    await q(`INSERT IGNORE INTO user_groups (group_name, group_type)
              SELECT ?, ? FROM DUAL WHERE NOT EXISTS
              (SELECT 1 FROM user_groups WHERE group_type = ?)`,
      [name, type, type]);
  }

  // --- users: add Phase 2 columns (each guarded for idempotency) ---
  const addCols = [
    ['email', 'VARCHAR(100) NULL UNIQUE'],
    ['phone', 'VARCHAR(20) NULL'],
    ['password_hash', 'VARCHAR(255) NULL'],
    ['role_id', 'INT NULL'],
    ['group_id', 'INT NULL'],
    ['failed_login_attempts', 'INT DEFAULT 0'],
    ['locked_until', 'TIMESTAMP NULL'],
    ['last_login_at', 'TIMESTAMP NULL'],
    ['last_login_ip', 'VARCHAR(45) NULL'],
    ['password_changed_at', 'TIMESTAMP NULL DEFAULT CURRENT_TIMESTAMP'],
    ['force_password_change', 'BOOLEAN DEFAULT FALSE'],
    ['device_id', 'VARCHAR(255) NULL'],
    ['fcm_token', 'VARCHAR(255) NULL'],
    ['is_verified', 'BOOLEAN DEFAULT FALSE'],
    ['created_by', 'INT NULL'],
    ['created_at', 'TIMESTAMP NULL DEFAULT CURRENT_TIMESTAMP'],
    ['updated_at', 'TIMESTAMP NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP'],
  ];
  for (const [col, ddl] of addCols) {
    if (!(await has('users', col))) {
      await q(`ALTER TABLE users ADD COLUMN ${col} ${ddl}`);
      console.log(`users.${col} added`);
    }
  }

  // Backfill role_id from the old enum, then retire the enum.
  if (await has('users', 'role')) {
    await q(`UPDATE users u JOIN roles r ON r.role_code = CASE u.role
                WHEN 'field_engineer' THEN 'FIELD_SUPERVISOR'
                WHEN 'supervisor' THEN 'HQ_USER'
                WHEN 'admin' THEN 'SYS_ADMIN' END
              SET u.role_id = r.id WHERE u.role_id IS NULL`);
    await q('ALTER TABLE users DROP COLUMN role');
    console.log('users.role dropped (mapped into role_id)');
  }
  if (await has('users', 'last_login')) {
    await q(`UPDATE users SET last_login_at = last_login
              WHERE last_login_at IS NULL`);
    await q('ALTER TABLE users DROP COLUMN last_login');
    console.log('users.last_login dropped (moved to last_login_at)');
  }
  const [[fk]] = await q(
    `SELECT COUNT(*) AS n FROM information_schema.table_constraints
      WHERE table_schema = DATABASE() AND table_name = 'users'
        AND constraint_name = 'fk_users_role'`);
  if (!fk.n) {
    await q(`ALTER TABLE users
      MODIFY role_id INT NOT NULL,
      ADD CONSTRAINT fk_users_role FOREIGN KEY (role_id) REFERENCES roles(id),
      ADD CONSTRAINT fk_users_group FOREIGN KEY (group_id) REFERENCES user_groups(id),
      ADD INDEX idx_role (role_id), ADD INDEX idx_active (is_active)`);
    console.log('users role_id NOT NULL + FKs + indexes');
  }

  // --- reports.report_type + hq_comments (base table + column) ---
  if (!(await has('reports', 'report_type'))) {
    await q(`ALTER TABLE reports ADD COLUMN report_type
             ENUM('FIELD','LAB') NOT NULL DEFAULT 'FIELD'`);
    console.log('reports.report_type added');
  }
  // Another pre-Phase-2 base table with no schema.sql entry — same story
  // as users/shelters above.
  await q(`CREATE TABLE IF NOT EXISTS hq_comments (
    id INT PRIMARY KEY AUTO_INCREMENT,
    report_uuid VARCHAR(36) NOT NULL,
    comment TEXT NOT NULL,
    commented_by VARCHAR(100),
    created_at TIMESTAMP NULL DEFAULT CURRENT_TIMESTAMP,
    is_read TINYINT(1) DEFAULT 0)`);
  if (!(await has('hq_comments', 'commented_by_username'))) {
    await q(`ALTER TABLE hq_comments
             ADD COLUMN commented_by_username VARCHAR(50) NULL`);
    console.log('hq_comments.commented_by_username added');
  }

  // --- accounts ---
  const [[fieldGroup]] = await q(
    `SELECT id FROM user_groups WHERE group_type = 'FIELD_USER'`);
  const [[adminGroup]] = await q(
    `SELECT id FROM user_groups WHERE group_type = 'ADMIN'`);
  await q(`UPDATE users SET group_id = ? WHERE group_id IS NULL
            AND role_id = (SELECT id FROM roles WHERE role_code = 'FIELD_SUPERVISOR')`,
    [fieldGroup.id]);

  const [admins] = await q(
    `SELECT 1 FROM users WHERE username = 'admin.river'`);
  if (!admins.length) {
    const pw = crypto.randomBytes(9).toString('base64url');
    await q(`INSERT INTO users (username, full_name, role_id, group_id,
              password_hash, force_password_change, is_active)
             SELECT 'admin.river', 'System Administrator', r.id, ?, ?, 1, 1
               FROM roles r WHERE r.role_code = 'SYS_ADMIN'`,
      [adminGroup.id, await bcrypt.hash(pw, 12)]);
    console.log(`CREATED admin.river — initial password: ${pw}`);
  }
  // Any pre-Phase-2 user without a password gets one (printed once).
  const [nopw] = await q(
    'SELECT id, username FROM users WHERE password_hash IS NULL');
  for (const u of nopw) {
    const pw = crypto.randomBytes(9).toString('base64url');
    await q(`UPDATE users SET password_hash = ?, force_password_change = 1
              WHERE id = ?`, [await bcrypt.hash(pw, 12), u.id]);
    console.log(`SET PASSWORD ${u.username} — initial password: ${pw}`);
  }
  await q('ALTER TABLE users MODIFY password_hash VARCHAR(255) NOT NULL');

  // mis.river keeps working the moment assigned-scoping turns on.
  await q(`INSERT IGNORE INTO user_shelter_assignments
            (user_id, shelter_code, assigned_by)
           SELECT u.id, s.shelter_code, u.id FROM users u
            CROSS JOIN shelters s WHERE u.username = 'mis.river'`);

  const [[stats]] = await q(`SELECT
    (SELECT COUNT(*) FROM roles) AS roles,
    (SELECT COUNT(*) FROM permissions) AS perms,
    (SELECT COUNT(*) FROM role_permissions) AS role_perms,
    (SELECT COUNT(*) FROM user_groups) AS groups_,
    (SELECT COUNT(*) FROM user_shelter_assignments) AS assignments,
    (SELECT COUNT(*) FROM users WHERE password_hash IS NOT NULL) AS users_with_pw`);
  console.log('migrate_phase2 OK', stats);
  process.exit(0);
})().catch((e) => { console.error(e); process.exit(1); });
