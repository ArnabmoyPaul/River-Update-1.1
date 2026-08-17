const fs = require('fs');
const path = require('path');
const multer = require('multer');
const router = require('express').Router();
const db = require('../db');
const { hasPerm } = require('../middleware/auth');

const uploadDir = path.join(__dirname, '..', 'uploads');
fs.mkdirSync(uploadDir, { recursive: true });

const upload = multer({
  storage: multer.diskStorage({
    destination: uploadDir,
    filename: (req, file, cb) => cb(null,
      `${Date.now()}-${Math.round(Math.random() * 1e9)}${path.extname(file.originalname)}`),
  }),
  limits: { fileSize: 25 * 1024 * 1024, files: 20 },
});

// LAB_TECH and FIELD_SUPERVISOR are locked to one type each; SYS_ADMIN (the
// only other REPORT_CREATE holder) may pick either, defaulting to FIELD.
const FORCED_REPORT_TYPE = { LAB_TECH: 'LAB', FIELD_SUPERVISOR: 'FIELD' };
const resolveReportType = (req) =>
  FORCED_REPORT_TYPE[req.user.role_code]
  || (req.body.report_type === 'LAB' ? 'LAB' : 'FIELD');

// POST /api/reports — multipart, matching the app's SyncService contract:
// fields report_uuid, shelter_code, major_task_id, comments, report_type,
// sub_task_ids (JSON int array), device_info, caption_<i>; files "photos".
//
// Idempotent on report_uuid: the app marks a report synced only after a 200,
// so a resend after a lost response must overwrite, not duplicate or fail.
// ponytail: photo files from a superseded send are orphaned on disk; add a
// cleanup sweep if uploads/ ever grows into a problem.
async function createReport(req, res, next) {
  if (!hasPerm(req, 'REPORT_CREATE')) {
    return res.status(403).json({ error: 'forbidden' });
  }
  const f = req.body;
  // user_id comes from the verified token — a client can't submit as
  // someone else, whatever it puts in the form.
  if (!f.report_uuid || !f.shelter_code || !f.major_task_id) {
    return res.status(400).json({ error: 'missing required fields' });
  }
  let subTaskIds;
  try {
    subTaskIds = JSON.parse(f.sub_task_ids || '[]');
    if (!Array.isArray(subTaskIds) || !subTaskIds.every(Number.isInteger)) {
      throw new Error();
    }
  } catch {
    return res.status(400).json({ error: 'sub_task_ids must be a JSON array of ints' });
  }

  const conn = await db.getConnection();
  try {
    await conn.beginTransaction();
    await conn.query(
      `INSERT INTO reports (uuid, user_id, shelter_code, major_task_id, comments, device_info, report_type)
         VALUES (?, ?, ?, ?, ?, ?, ?) AS new
         ON DUPLICATE KEY UPDATE comments = new.comments, device_info = new.device_info,
           report_type = new.report_type`,
      [f.report_uuid, req.user.sub, f.shelter_code, f.major_task_id,
        f.comments || null, f.device_info || null, resolveReportType(req)]);
    await conn.query(
      'DELETE FROM report_sub_tasks WHERE report_uuid = ?', [f.report_uuid]);
    if (subTaskIds.length) {
      await conn.query(
        'INSERT INTO report_sub_tasks (report_uuid, sub_task_id) VALUES ?',
        [subTaskIds.map((id) => [f.report_uuid, id])]);
    }
    await conn.query(
      'DELETE FROM report_photos WHERE report_uuid = ?', [f.report_uuid]);
    if (req.files && req.files.length) {
      await conn.query(
        'INSERT INTO report_photos (report_uuid, file_path, caption) VALUES ?',
        [req.files.map((file, i) =>
          [f.report_uuid, file.filename, f[`caption_${i}`] || null])]);
    }
    await conn.commit();
    res.json({ ok: true });
  } catch (err) {
    await conn.rollback();
    next(err);
  } finally {
    conn.release();
  }
}

// Both edit and delete follow the same OWN-vs-ANY shape: check the cheap
// permission first (categorically blocks roles with neither), then load the
// report to find its owner and check the permission that actually applies.
async function authorizeReportAction(req, res, ownPerm, anyPerm) {
  if (!hasPerm(req, ownPerm) && !hasPerm(req, anyPerm)) {
    res.status(403).json({ error: 'forbidden' });
    return null;
  }
  const [rows] = await db.query(
    'SELECT user_id FROM reports WHERE uuid = ?', [req.params.uuid]);
  if (!rows.length) {
    res.status(404).json({ error: 'no such report' });
    return null;
  }
  const isOwner = rows[0].user_id === req.user.sub;
  if (!hasPerm(req, isOwner ? ownPerm : anyPerm)) {
    res.status(403).json({ error: 'forbidden' });
    return null;
  }
  return rows[0];
}

// PUT /api/reports/:uuid {comments?, major_task_id?, sub_task_ids?} — JSON
// body, text fields only. Re-submit via POST /api/reports to change photos.
async function editReport(req, res, next) {
  try {
    const report = await authorizeReportAction(
      req, res, 'REPORT_EDIT_OWN', 'REPORT_EDIT_ANY');
    if (!report) return;

    const { comments, major_task_id: majorTaskId,
      sub_task_ids: subTaskIdsRaw } = req.body || {};
    const sets = [];
    const args = [];
    if (comments !== undefined) { sets.push('comments = ?'); args.push(comments || null); }
    if (majorTaskId !== undefined) { sets.push('major_task_id = ?'); args.push(majorTaskId); }
    if (sets.length) {
      await db.query(`UPDATE reports SET ${sets.join(', ')} WHERE uuid = ?`,
        [...args, req.params.uuid]);
    }
    if (subTaskIdsRaw !== undefined) {
      if (!Array.isArray(subTaskIdsRaw) || !subTaskIdsRaw.every(Number.isInteger)) {
        return res.status(400).json({ error: 'sub_task_ids must be an array of ints' });
      }
      await db.query(
        'DELETE FROM report_sub_tasks WHERE report_uuid = ?', [req.params.uuid]);
      if (subTaskIdsRaw.length) {
        await db.query(
          'INSERT INTO report_sub_tasks (report_uuid, sub_task_id) VALUES ?',
          [subTaskIdsRaw.map((id) => [req.params.uuid, id])]);
      }
    }
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}

// DELETE /api/reports/:uuid — cascades report_sub_tasks/report_photos rows
// (FK ON DELETE CASCADE); hq_comments has no FK here so it's cleared
// explicitly; photo files are best-effort unlinked.
async function deleteReport(req, res, next) {
  try {
    const report = await authorizeReportAction(
      req, res, 'REPORT_DELETE_OWN', 'REPORT_DELETE_ANY');
    if (!report) return;

    const [photos] = await db.query(
      'SELECT file_path FROM report_photos WHERE report_uuid = ?', [req.params.uuid]);
    await db.query('DELETE FROM hq_comments WHERE report_uuid = ?', [req.params.uuid]);
    await db.query('DELETE FROM reports WHERE uuid = ?', [req.params.uuid]);
    for (const p of photos) {
      fs.unlink(path.join(uploadDir, p.file_path), () => {}); // best-effort
    }
    res.json({ ok: true });
  } catch (err) {
    next(err);
  }
}

router.post('/reports', upload.array('photos'), createReport);
router.put('/reports/:uuid', editReport);
router.delete('/reports/:uuid', deleteReport);

// Exposed for direct unit testing — same pattern as routes/auth.js.
router.handlers = { createReport, editReport, deleteReport, resolveReportType };

module.exports = router;
