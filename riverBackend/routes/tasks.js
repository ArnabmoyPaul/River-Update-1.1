const router = require('express').Router();
const db = require('../db');

// GET /api/major-tasks — active majors in display order
router.get('/major-tasks', async (req, res, next) => {
  try {
    const [rows] = await db.query(
      'SELECT * FROM major_tasks WHERE is_active = 1 ORDER BY display_order');
    res.json(rows);
  } catch (err) {
    next(err);
  }
});

// GET /api/sub-tasks/:majorTaskId — active sub-tasks of one major
router.get('/sub-tasks/:majorTaskId', async (req, res, next) => {
  try {
    const [rows] = await db.query(
      `SELECT * FROM sub_tasks
        WHERE is_active = 1 AND major_task_id = ?
        ORDER BY display_order`,
      [req.params.majorTaskId]);
    res.json(rows);
  } catch (err) {
    next(err);
  }
});

// GET /api/tasks/all — majors with nested sub_tasks, for offline sync
router.get('/tasks/all', async (req, res, next) => {
  try {
    const [majors] = await db.query(
      'SELECT * FROM major_tasks WHERE is_active = 1 ORDER BY display_order');
    const [subs] = await db.query(
      `SELECT * FROM sub_tasks WHERE is_active = 1
        ORDER BY major_task_id, display_order`);
    const byMajor = new Map(majors.map((m) => [m.id, { ...m, sub_tasks: [] }]));
    for (const s of subs) byMajor.get(s.major_task_id)?.sub_tasks.push(s);
    res.json([...byMajor.values()]);
  } catch (err) {
    next(err);
  }
});

module.exports = router;
