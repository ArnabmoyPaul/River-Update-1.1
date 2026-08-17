const router = require('express').Router();
const db = require('../db');
const { requirePermission, hasPerm } = require('../middleware/auth');

// Shared filters for /feed and /feed/districts: ?shelter_code= exact,
// ?district= exact, ?days=N (only reports from the last N days), plus
// REPORT_VIEW_ASSIGNED scoping — FIELD_SUPERVISOR/LAB_TECH only see
// shelters they're assigned; REPORT_VIEW_ALL holders see everything.
function feedFilters(req, query) {
  const where = [];
  const args = [];
  if (query.shelter_code) {
    where.push('r.shelter_code = ?');
    args.push(query.shelter_code);
  }
  if (query.district) {
    where.push('sh.district = ?');
    args.push(query.district);
  }
  const days = parseInt(query.days, 10);
  if (days > 0) {
    where.push('r.created_at >= NOW() - INTERVAL ? DAY');
    args.push(days);
  }
  if (!hasPerm(req, 'REPORT_VIEW_ALL')) {
    if (hasPerm(req, 'REPORT_VIEW_ASSIGNED')) {
      where.push(`r.shelter_code IN
        (SELECT shelter_code FROM user_shelter_assignments WHERE user_id = ?)`);
      args.push(req.user.user_id);
    } else {
      where.push('1 = 0'); // neither permission — nothing to show
    }
  }
  return { where: where.length ? `WHERE ${where.join(' AND ')}` : '', args };
}

// GET /api/feed — all uploaded reports, newest first, with the display
// fields joined in. Filters above plus ?sort=latest|oldest, ?page=
// (1-based), ?limit= (default 10, max 50).
router.get('/feed', requirePermission('FEED_VIEW'), async (req, res, next) => {
  try {
    const page = Math.max(parseInt(req.query.page, 10) || 1, 1);
    const limit = Math.min(Math.max(parseInt(req.query.limit, 10) || 10, 1), 50);
    const order = req.query.sort === 'oldest' ? 'ASC' : 'DESC';
    const { where, args } = feedFilters(req, req.query);

    // limit+1 rows: the extra row is only a has_more probe.
    const [rows] = await db.query(
      `SELECT r.uuid AS report_uuid, r.user_id, u.full_name AS user_name,
              r.shelter_code, sh.shelter_name, sh.district,
              sh.latitude, sh.longitude,
              m.task_name AS major_task_name, r.comments, r.report_type,
              r.created_at AS uploaded_at
         FROM reports r
         LEFT JOIN users u ON u.username = r.user_id
         LEFT JOIN shelters sh ON sh.shelter_code = r.shelter_code
         LEFT JOIN major_tasks m ON m.id = r.major_task_id
         ${where}
         ORDER BY r.created_at ${order}, r.uuid
         LIMIT ? OFFSET ?`,
      [...args, limit + 1, (page - 1) * limit]);

    const hasMore = rows.length > limit;
    const reports = rows.slice(0, limit);
    if (reports.length) {
      const uuids = reports.map((r) => r.report_uuid);
      const [subs] = await db.query(
        `SELECT rs.report_uuid, s.sub_task_name
           FROM report_sub_tasks rs
           JOIN sub_tasks s ON s.id = rs.sub_task_id
          WHERE rs.report_uuid IN (?)
          ORDER BY s.display_order`, [uuids]);
      const [photos] = await db.query(
        `SELECT report_uuid, file_path, caption FROM report_photos
          WHERE report_uuid IN (?) ORDER BY id`, [uuids]);
      for (const r of reports) {
        r.sub_task_names = subs
          .filter((s) => s.report_uuid === r.report_uuid)
          .map((s) => s.sub_task_name);
        const own = photos.filter((p) => p.report_uuid === r.report_uuid);
        r.photo_urls = own.map((p) => `/uploads/${p.file_path}`);
        r.photo_captions = own.map((p) => p.caption || '');
        r.photo_count = r.photo_urls.length;
      }
    }
    res.json({ reports, has_more: hasMore });
  } catch (err) {
    next(err);
  }
});

// GET /api/feed/districts — how many submissions each district has,
// most active first. Honors ?days= so the counters match the time filter.
router.get('/feed/districts', requirePermission('FEED_VIEW'), async (req, res, next) => {
  try {
    const { where, args } = feedFilters(req, req.query);
    const [rows] = await db.query(
      `SELECT COALESCE(sh.district, 'Unknown') AS district,
              COUNT(*) AS count
         FROM reports r
         LEFT JOIN shelters sh ON sh.shelter_code = r.shelter_code
         ${where}
         GROUP BY district
         ORDER BY count DESC, district`,
      args);
    res.json({ districts: rows });
  } catch (err) {
    next(err);
  }
});

// Exposed for direct unit testing — same pattern as routes/auth.js.
router.handlers = { feedFilters };

module.exports = router;
