// One-shot import of the shelter master list (tools/shelters_raw.txt,
// pasted from the HQ Excel) into the shelters table. Idempotent: upserts
// on shelter_code. Run: node --env-file=.env tools/import_shelters.js
const fs = require('fs');
const path = require('path');
const db = require('../db');

// "25°23'14.20\"N" / "24°43'57.23\"" / "25. 42410" / "24.11144," → decimal
function toDecimal(raw) {
  const s = raw.replace(/\s+/g, '').replace(/,$/, '');
  const dms = s.match(/^(\d+)°(\d+)'([\d.]+)"?([NSEW])?$/);
  if (dms) {
    const deg = +dms[1] + +dms[2] / 60 + +dms[3] / 3600;
    return dms[4] === 'S' || dms[4] === 'W' ? -deg : deg;
  }
  const n = parseFloat(s);
  return Number.isFinite(n) ? n : null;
}

const isLat = (t) => {
  const d = toDecimal(t);
  return d !== null && /[.°]/.test(t) && d >= 20 && d <= 27.5;
};

function parseLine(line) {
  const tokens = line.trim().split(/\t+| {2,}/).map((t) => t.trim())
    .filter((t) => t !== '');
  if (tokens.length < 8) return null;
  const [, code, district] = tokens;
  const latIdx = tokens.findIndex(isLat);
  if (latIdx < 4) throw new Error(`no latitude found: ${line.slice(0, 60)}`);

  // tokens[3 .. latIdx-1] are upazila/union/mouza/village with blanks
  // collapsed away; extras (a field that split) merge into mouza.
  const place = tokens.slice(3, latIdx);
  const upazila = place[0] || null;
  const union = place[1] || null;
  const village = place.length >= 4 ? place[place.length - 1] : place[2] || null;
  const mouza = place.length >= 4 ? place.slice(2, -1).join(' ') : place[2] || null;

  const lat = toDecimal(tokens[latIdx]);
  const lng = toDecimal(tokens[latIdx + 1]);
  const educationId = tokens[latIdx + 2];
  const name = tokens[latIdx + 3];
  const rest = tokens.slice(latIdx + 4);
  const optionNo = ['1', '2', '5'].includes(rest[0]) && rest.length > 1
    ? +rest.shift() : null;
  rest.shift(); // running total serial — not stored
  const note = rest.length ? rest.join(' ') : null;

  if (!/^[A-Z]{3,4}[- ]?\d+$/.test(code)) throw new Error(`bad code: ${code}`);
  if (lng === null || lng < 88 || lng > 93.5) {
    throw new Error(`bad longitude for ${code}: ${tokens[latIdx + 1]}`);
  }
  return { code, district, upazila, union, mouza, village, lat, lng,
    educationId, name, optionNo, note };
}

async function main() {
  const raw = fs.readFileSync(
    path.join(__dirname, 'shelters_raw.txt'), 'utf8');
  const rows = raw.split(/\r?\n/).filter((l) => l.trim()).map(parseLine)
    .filter(Boolean);

  const codes = new Set();
  const dupes = rows.filter((r) => codes.size === codes.add(r.code).size);
  console.log(`parsed ${rows.length} rows, ${dupes.length} duplicate codes`,
    dupes.map((d) => d.code));
  if (rows.length !== 525) throw new Error(`expected 525 rows, got ${rows.length}`);

  const alters = [
    "ADD COLUMN upazila VARCHAR(100) NULL",
    "ADD COLUMN union_name VARCHAR(100) NULL",
    "ADD COLUMN mouza VARCHAR(150) NULL",
    "ADD COLUMN village VARCHAR(150) NULL",
    "ADD COLUMN education_id VARCHAR(20) NULL",
    "ADD COLUMN option_no TINYINT NULL",
    "ADD COLUMN note VARCHAR(255) NULL",
  ];
  for (const a of alters) {
    try { await db.query(`ALTER TABLE shelters ${a}`); }
    catch (e) { if (e.code !== 'ER_DUP_FIELDNAME') throw e; }
  }

  for (const r of rows) {
    await db.query(
      `INSERT INTO shelters (shelter_code, shelter_name, district, upazila,
          union_name, mouza, village, latitude, longitude, education_id,
          option_no, note)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) AS new
       ON DUPLICATE KEY UPDATE shelter_name = new.shelter_name,
          district = new.district, upazila = new.upazila,
          union_name = new.union_name, mouza = new.mouza,
          village = new.village, latitude = new.latitude,
          longitude = new.longitude, education_id = new.education_id,
          option_no = new.option_no, note = new.note`,
      [r.code, r.name, r.district, r.upazila, r.union, r.mouza, r.village,
        r.lat, r.lng, r.educationId, r.optionNo, r.note]);
  }

  const [[{ n }]] = await db.query('SELECT COUNT(*) n FROM shelters');
  const [byDistrict] = await db.query(
    'SELECT district, COUNT(*) c FROM shelters GROUP BY district ORDER BY c DESC');
  console.log(`shelters table now has ${n} rows`);
  console.table(byDistrict);
  await db.end();
}

main().catch((e) => { console.error(e); process.exit(1); });
