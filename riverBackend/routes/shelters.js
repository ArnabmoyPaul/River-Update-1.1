const router = require('express').Router();
const db = require('../db');

// GET /api/shelters — the master shelter list for the app's offline picker.
router.get('/shelters', async (req, res, next) => {
  try {
    const [rows] = await db.query(
      `SELECT id, shelter_code, shelter_name, district
         FROM shelters ORDER BY shelter_code`);
    res.json(rows);
  } catch (err) {
    next(err);
  }
});

module.exports = router;
