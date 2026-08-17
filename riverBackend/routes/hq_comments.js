const router = require('express').Router();
const db = require('../db');
const { requirePermission, hasPerm } = require('../middleware/auth');

const SELECT_BASE = `SELECT c.id, c.report_uuid, c.comment, c.commented_by,
        c.created_at, c.is_read, r.shelter_code,
        m.task_name AS major_task_name
   FROM hq_comments c
   JOIN reports r ON r.uuid = c.report_uuid
   LEFT JOIN major_tasks m ON m.id = r.major_task_id`;

const GET_SQL = `${SELECT_BASE}
  WHERE r.user_id = ?
  ORDER BY c.created_at DESC, c.id DESC`;

// REPORT_VIEW_ALL holders (HQ_USER, STAKEHOLDER, SYS_ADMIN) may pass
// user_id to read anyone's inbox (default: their own); everyone else
// (REPORT_VIEW_ASSIGNED: FIELD_SUPERVISOR, LAB_TECH) is locked to their own.
const ownerFor = (req, requested) =>
  hasPerm(req, 'REPORT_VIEW_ALL') ? (requested || req.user.sub) : req.user.sub;

// GET /api/hq-comments — either the caller's inbox (comments on reports
// they own), or, with ?report_uuid=, the full thread on one report (what
// report_detail_page.dart shows, including comments the caller just
// posted themselves — those never land in their own inbox since they
// don't own the report they commented on).
async function getComments(req, res, next) {
  try {
    if (req.query.report_uuid) {
      // Same visibility rule as the inbox: REPORT_VIEW_ALL sees any
      // report's thread, everyone else only their own report's.
      const [rows] = await db.query(
        `${SELECT_BASE}
          WHERE c.report_uuid = ? AND (? OR r.user_id = ?)
          ORDER BY c.created_at ASC, c.id ASC`,
        [req.query.report_uuid, hasPerm(req, 'REPORT_VIEW_ALL') ? 1 : 0,
          req.user.sub]);
      return res.json({
        comments: rows,
        unread: rows.filter((c) => !c.is_read).length,
      });
    }
    const owner = ownerFor(req, req.query.user_id);
    const [rows] = await db.query(GET_SQL, [owner]);
    res.json({
      comments: rows,
      unread: rows.filter((c) => !c.is_read).length,
    });
  } catch (err) {
    next(err);
  }
}

router.get('/hq-comments', getComments);

// The user opened their inbox; everything addressed to them is now read.
router.post('/hq-comments/mark-read', async (req, res, next) => {
  try {
    const owner = ownerFor(req, req.body.user_id);
    await db.query(
      `UPDATE hq_comments c
         JOIN reports r ON r.uuid = c.report_uuid
          SET c.is_read = 1
        WHERE r.user_id = ? AND c.is_read = 0`,
      [owner]);
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
});

// POST /api/hq-comments {report_uuid, comment} — HQ replies from the app.
async function postComment(req, res, next) {
  try {
    const { report_uuid: reportUuid, comment } = req.body || {};
    if (!reportUuid || !comment) {
      return res.status(400)
        .json({ error: 'report_uuid and comment required' });
    }
    const [r] = await db.query(
      'SELECT uuid FROM reports WHERE uuid = ?', [reportUuid]);
    if (!r.length) return res.status(404).json({ error: 'no such report' });
    await db.query(
      `INSERT INTO hq_comments
        (report_uuid, comment, commented_by, commented_by_username, is_read)
        VALUES (?, ?, ?, ?, 0)`,
      [reportUuid, comment, req.user.name, req.user.sub]);
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}

router.post('/hq-comments', requirePermission('COMMENT_ADD'), postComment);

// Exposed for direct unit testing — same pattern as routes/auth.js.
router.handlers = { ownerFor, postComment, getComments };

module.exports = router;
