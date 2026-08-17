// Generates the MySQL seed (schema.sql) and the Dart seed (seed_tasks.dart)
// from ONE canonical data source so the two can never diverge.
// Source: "River_Major Tasks_Sub Tasks 24-06-2025_Zia_Draft.docx".
// Cleanups applied vs the raw doc: list-letter prefixes stripped (major 1),
// "Ensure QA tests are performed" suffixes stripped from floor headers,
// multi-spaces collapsed, trailing commas / stray trailing "/" trimmed.
'use strict';
const fs = require('fs');

// rc: true => requires_comment
const M = (name, category, subs) => ({ name, category, subs });
const RC = (name) => ({ name, rc: true });

const majors = [
  M('Preparation of Building Works', 'Building', [
    'Existing Site Scenario.',
    'Site of Proposed Flood Shelter.',
    'Building or Objects to be dismantled.',
    'Ponds and ditch to be filled with palisading works',
    'Tree overhead Electrical line/cable/pole to be removed',
    'Connecting Road.',
    'Location of Temporary Tin Shed School.',
    'Location of Labor Shed with Toilet.',
    'Location of Materials Store Room.',
    'Location of site Office with Toilet.',
    'Sub soil Investigation Pictures.',
  ]),
  M('Preparation of Road Works', 'Road', [
    'Existing Site Scenario with Start and end.',
    'Location of U-Drains/Culverts/Bridge',
    'Location of Ponds/Khals Low land adjacent to road where palasiding work to be done.',
    'Line Diagram of Road Katcha or Pacca with chainage',
    'Existing Tree or other obstruction with in Right of way of road.',
  ]),
  M('Shelter Site Improvement', 'Building', [
    'Pre – Survey.',
    'Post – Survey.',
    'Palisading.',
    'Slope protection.',
  ]),
  M('Site Handover to Contractor', 'Site', [
    'No obstacle - Work can start immediately',
    RC('Minor obstacle - (Provide details in Comments)'),
    RC('Major obstacle - (Provide details in Comments)'),
    'Initial Earth Filling to get unique EGL throughout the proposed land.',
  ]),
  M('Initial Work', 'Building', [
    'Initial Work – Tube well, Toilets, Signboard, Safety Signs, Fencing, Demolition and waste disposal.',
    'Earth excavation and Pile Head breaking.',
    'Site Development as per EGL and FGL with boundary.',
    'Initial Work - Labor Shed, Temporary School, Materials Shed and Site Office',
    'Providing Layout / TBM/Temporary grid Lines / Pile Points',
  ]),
  M('Sub Structure', 'Building', [
    'Pre – Cast Pile Rebar fabrication',
    'Pre – Cast Pile Bed Preparation',
    'Pre – Cast Pile Shuttering',
    'Pre – Cast Pile casting.',
    'Pre – Cast Pile concreting',
    'Pre – Cast Pile curing.',
    'Pre – Cast Pile driving.',
    'Pre – Cast Pile testing.',
    'Cast in situ Piling Works – Boring, Washing and Casting',
    'Cast in situ Piling Works –Brick flat soling and polyethene laying for Grade Beam Concreting',
    'Pile Integrity Tests',
    'Pile Load Tests',
    'Mass Concrete / CC under the pile cap',
    'Shuttering, Laying Reinforcement - Pile Cap and Bracing Beam',
    'Brick work beneath the Grade Beam',
    'Concreting- Pile Cap and Bracing Beam',
    'Curing Work (28 days) - Pile Cap and Bracing Beam',
    'Shuttering, Laying Reinforcements - Pedestal Columns & Grade Beams',
    'Concreting- Pedestal Columns and Grade Beams',
    'Curing Work (28 days) - Pedestal Columns and Grade Beams',
    'Shuttering, Laying Reinforcements – Underground Water Tank',
    'Concreting – Underground Water Tank',
    'Curing Work (28 days) – Underground Water Tank',
    'Earth filling',
    'Sand filling',
    'Compaction',
  ]),
  M('Super Structure Works - Ground Floor', 'Building', [
    'Shuttering, Laying Reinforcements and electrical conduits - GF Columns - 1st Lift, Stair and Ramp',
    'Concreting - GF Columns - 1st Lift, Stair and Ramp',
    'Curing Work (28 days) - GF Columns - 1st Lift, Stair and Ramp',
    'Shuttering, Laying Reinforcements and electrical conduits - GF Columns -2nd Lift, Stair and Ramp',
    'Concreting- GF Columns -2nd Lift, Stair and Ramp',
    'Curing Work (28 days) - GF Columns -2nd Lift, Stair and Ramp',
    'Shuttering, Laying Reinforcements and electrical conduits - GF – Roof Beams and Slab',
    'Concreting- GF Roof Beams and Slab',
    'Curing Work (28 days) - GF Roof Beams and Slab',
  ]),
  M('Super Structure Works - First Floor', 'Building', [
    'Shuttering, Laying Reinforcements and electrical conduits - 1st Floor Columns - 1st Lift and Stair',
    'Concreting- 1st Floor Columns - 1st Lift and Stair',
    'Curing Work (28 days) - 1st Floor Columns - 1st Lift and Stair',
    'Shuttering, Laying Reinforcements and electrical conduits - 1st Floor Columns - 2nd Lift and Stair',
    'Concreting- 1st Floor Columns - 2nd Lift and Stair',
    'Curing Work (28 days) - 1st Floor Columns - 2nd Lift and Stair',
    'Shuttering, Laying Reinforcements and electrical conduits - FF Roof Beams and Slab',
    'Concreting- FF Roof Beams and Slab',
    'Curing Work (28 days) - FF Roof Beams and Slab',
  ]),
  M('Super Structure Works - Second Floor', 'Building', [
    'Shuttering, Laying Reinforcements and electrical conduits – SF Columns - 1st Lift and Stair',
    'Concreting- SF Columns - 1st Lift and Stair',
    'Curing Work (28 days) – SF Columns - 1st Lift and Stair',
    'Shuttering, Laying Reinforcements and electrical conduits - SF Columns - 2nd Lift and Stair',
    'Concreting- SF Columns - 2nd Lift and Stair',
    'Curing Work (28 days) – SF Columns - 2nd Lift and Stair',
    'Shuttering, Laying Reinforcements and electrical conduits – SF 3rd floor Beams , Rib Beam and Slab',
    'Concreting- SF Roof Beams and Slab',
    'Curing Work (28 days) - SF 3rd Floor Beams, Rib Beam and Slab',
  ]),
  M('Super Structure Works - Third Floor', 'Building', [
    'Shuttering, Laying Reinforcements and electrical conduits – 3rd FL Columns - 1st Lift and Stair',
    'Concreting- 3rd FL Columns - 1st Lift and Stair',
    'Curing Work (28 days) – 3rd FL Columns - 1st Lift and Stair',
    'Shuttering, Laying Reinforcements and electrical conduits - 3rd FL Columns - 2nd Lift and Stair',
    'Concreting- 3rd FL Columns - 2nd Lift and Stair',
    'Curing Work (28 days) –3rd FL Columns - 2nd Lift and Stair',
    'Shuttering, Laying Reinforcements and electrical conduits – 3rd FL Roof Beams and Slab',
    'Concreting- 3rd FL Roof Beams and Slab',
    'Curing Work (28 days) - 3rd FL Roof Floor Beams and Slab',
  ]),
  M('Super Structure Works – Roof', 'Building', [
    'Concreting- stub columns for extension',
    'Curing Work (28 days) – roof stub columns',
    'Concreting- chilekotha and overhead Tank',
    'RCC work for Filter tank and (Gazi) Plastic Water Tanks',
  ]),
  M('Concrete Works Others', 'Building', [
    'Parapet Walls, Drop Wall, Sunshade, Lintel, Railings',
    'Curing Work (28 days) - Parapet Walls, Drop Wall, Sunshade, Lintel, Railings',
    'Ground Floor Slab – BFS / Laying Reinforcements',
    'Ground Floor Slab – Concreting',
    'Curing Work (28 days) – Slab',
    'Concrete - surface drain',
    'Stair, handicapped Ramp FGL to GF level',
  ]),
  M('Finishing Works', 'Building', [
    'Brick Works',
    'Windows Grills',
    'Plumbing Ducting',
    'Inside Plastering Works using anti-saline / waterproofing',
    'Outside Plastering Works using anti-saline / waterproofing',
    'Painting Works – 3 Coats including Sealer Works.',
    'Painting work including: Plastic paint, Enamel paint, Weather coat, Varnishing and polishing work for Door frame and shutter',
    'Thai Windows',
    'Doors',
    'MS Gates and Collapsible Gate',
    'Patent Stones Ground Floor and 1st Floor',
    'Tiles - Toilet - Walls',
    'Tiles - Toilet -Floor, Stair',
    'Pavement tiles in ground floor',
    'Tiles in 1st,2nd,3rd Floor',
    'Tiles in roof',
    'All Finishing Tiles Doors and Windows',
    'Landscaping Works with Internal Road works',
    'Lintel and false slab (if any) concreting',
    'groove cutting and conduit laying for Electrical work for all floors',
    'Tiles work for 3rd floor',
    'Door frame and Door shutter fitting for all floors',
    'finishing work for Rooftop',
    'Inside and outside plastering work',
    'Hardware: Door lock, Hasp bolt, Tower bolt',
  ]),
  M('Electrical Works', 'MEP', [
    'Electrical Fittings Approval',
    'Electrical Wiring Systems with Earth Protection System',
    'Solar System Installation Works',
    'Lights, Fans - Finishing Works',
    'Electrical / Solar work Certification',
    'MDB',
    "SDB's",
    'Installation of Electrical pit',
    'Boring',
    'Earthing work',
  ]),
  M('Plumbing Works', 'MEP', [
    'Plumbing Fittings Approval',
    'Plumbing Certification',
    'Sanitary - Fixture Finishing Works',
    'Septic Tank',
    'Soak well',
    'Construction of inspection pit and water supply line',
    'Installation of submersible pump',
  ]),
  M('Furniture Works', 'Building', [
    'Furniture Supply Approval at Head Office',
    'Furniture Supply Approval at Sites',
  ]),
  M('Road Works', 'Road', [
    'Pre - Work',
    'External Road Construction Works - Embankment',
    'External Road Construction Works – Pavement Work',
    'Post Work',
    'Palisading Construction Works / Guide Wall / Retaining Walls',
    'Bridge Construction',
    'Road Side Palisading',
    'Culvert Construction Works',
    'Brick guide wall',
    'Retaining wall construction',
    'Embankment improvement',
    'Community Place Improvement',
    'Landing Station',
    'Road Work Widening',
    'Protective Walls',
  ]),
  M('Lab Test for Building Works', 'Lab', [
    'Slump Test / Workability test for concrete - Field',
    'Cylinder Test / Strength test for concrete - 7 days - Lab',
    'Cylinder Test / Strength test for concrete - 28 days – Lab',
    'Connecting Road',
    'Bricks - Field and Lab',
    'Coarse Aggregate - Field and Lab',
    'Fine Aggregate - Field and Lab',
    'Cement - Field and Lab',
    'Reinforcement - Lab',
    'Bentonite - Lab',
    'Water – Salinity - Lab',
    'Slurry Test - Density, Viscosity, pH Tests – Lab',
    'Bore hole wash – Sand content test – field',
    'Compaction Test',
    'Drinking water test – TDS, turbidity, arsenic, ph, iron, chlorine etc lab.',
  ]),
  M('Lab Test for Road Works', 'Lab', [
    'Road - Fill material - Atterberg limits, Plasticity, Optimum Moisture Content',
    'Road - Source Approval for Sand',
    'Road - Source Approval for Stone Aggregate',
    'Road - Source Approval for Brick',
    'Road - Source Approval for Bitumen',
    'Road - Onsite Testing of Sand',
    'Road - Onsite Testing of Stone Aggregate',
    'Road - Onsite Testing of Brick',
    'Road - Onsite Testing of Bitumen',
    'Road - Compaction Test for each layer',
    'Road - Gradation testing for sub base, base',
    'Road - CBR test for Sub Grade, ISG, Sub Base, Base',
    'Road - Asphalts / Bitumen Workable Temperature Testing',
  ]),
  M('Training', 'Social', [
    'Training at Headquarter',
    'Training at District',
    'Training at Site',
  ]),
  M('Social Works', 'Social', [
    'School Related Aspects',
    'Laborer’s Working and Living Condition',
    'Community Related Issues.',
    'Community Engagement.',
    'Land issues for school',
    'Land issues for temporary facilities',
    'Land Related Papers.',
  ]),
  M('Gender', 'Social', [
    'Gender related issues',
    'Separate toilet & tube well for Male & Female',
    'Breast feeding room',
  ]),
  M('Environmental Works', 'Social', [
    'Pollution and Visible Environmental Condition and Management',
    'Occupational Health and Safety Issues',
    'Visible Environment Aspect',
    'Community Health and Safety Aspect',
    'Health and Hygiene',
    'Hazard, Waste and Traffic Management',
  ]),
  M('Grievance', 'Social', [
    'Grievance Redress Committee',
    'Notice Board',
    'Grievance Register',
    'Complaint Box',
  ]),
  M('No Work at Site', 'Site', [
    'Site Clearance Issues',
    'Materials Issues',
    'Machinery Issues',
    'Labor shortage',
    'Shuttering shortage',
    'Timely Approvals from PMU',
    'Rain Water Ponding',
    'Design Changes due to Field Condition',
    'Availability of drawings',
    'Force Majeure - Weather, Earth Quake, Cyclone, Flood, Fire etc.',
    'Quality of Work / Poor Workmanship',
    'Festival Vacations',
    "Contractor's Issue - (Cash flow, Mobilization, Skill)",
    'Accident at site',
    'Delay in selecting Piles for PLT',
  ]),
  M('Shelter rectification Works', 'Building', [
    'Civil Work – Dismantling damaged components',
    'Civil Work - C.C / Soiling',
    'Civil Work – Plaster',
    'Civil Work – Window / Gate / Grill Repair',
    'Civil Work – Water proof concrete in Roof',
    'Electrical Work – Surface Wiring',
    'Electrical Work – Fitting / Fixtures',
    'Plumbing and Sanitary Work – Pipe Wiring',
    'Plumbing and Sanitary Work – Fitting Fixture furniture',
    'Finishing – Tiles',
    'Finishing – Painting',
    'Finishing – NCF',
    'Ready for Handover to SMC',
    'Handover to the "LGED/SMC"',
    'After Handover visit within the liability period',
  ]),
  M('Materials', 'Materials', [
    'Shuttering (Only Steel Shutter to be used)',
    'Reinforcements (Deformed bar as per specs.)',
    'Stone Chips (19 mm down well grade)',
    'Cement OPC (BDS 232 1974) or PCC (ASTM C150)',
    'Coarse Sand (FM - 2.2 mm)',
    'Medium Sand (FM 1.2 mm)',
    'Fine Sand (FM 0.5 mm)',
    'Bricks - 1st Class',
    'Brick Chips (Pickets) – Road',
    'Admixture - Water reducing',
    'Non-Saline Water',
    'Izonil cement – water proofing',
    'Admixture – Anti Saline & damp proofing',
    'Tiles',
    'Painting',
    'Bentonite',
    'Admixture- "Anti Saline."',
  ]),
  M('File Complaints', 'Admin', []),
  M('General Meeting', 'Admin', [
    'Meeting at Headquarter',
    'Meeting at Upazila Offices (Upazila Office)',
    'Meeting at shelter',
    'Meeting at District Offices (XEN Office)',
  ]),
  M('Shelter Handover to SMC', 'Admin', [
    'Ready for Handover to SMC',
    'Handover to the "LGED/SMC"',
    'After Handover visit within the liability period',
  ]),
  M('DRM, Damage and Needs Assessment Expert', 'Assessment', []),
  M('Miscellaneous /Others', 'Admin', [
    'External site visit – World Bank Team – FAFAD Audit – Internal Audit etc.',
    'Others',
  ]),
];

// ---- self-check: counts must match the source document exactly ----
const expected = [11, 5, 4, 4, 5, 26, 9, 9, 9, 9, 4, 7, 25, 10, 7, 2, 15, 15,
  13, 3, 7, 3, 6, 4, 15, 15, 17, 0, 4, 3, 0, 2];
if (majors.length !== 32) throw new Error(`majors: ${majors.length} != 32`);
majors.forEach((m, i) => {
  if (m.subs.length !== expected[i]) {
    throw new Error(`#${i + 1} "${m.name}": ${m.subs.length} != ${expected[i]}`);
  }
});
const rcCount = majors.flatMap((m) => m.subs).filter((s) => s.rc).length;
if (rcCount !== 2) throw new Error(`requires_comment count: ${rcCount} != 2`);
const total = expected.reduce((a, b) => a + b, 0);

// ---- flatten with deterministic ids shared by MySQL and sqflite ----
const subRows = []; // {id, majorId, order, name, rc}
let subId = 0;
majors.forEach((m, mi) => {
  m.subs.forEach((s, si) => {
    const o = typeof s === 'string' ? { name: s, rc: false } : s;
    subRows.push({ id: ++subId, majorId: mi + 1, order: si + 1, name: o.name, rc: !!o.rc });
  });
});

// ---- emit MySQL schema + seed ----
const sq = (s) => `'${s.replace(/'/g, "''")}'`;
const sql = `-- CMMS RIVER — task master data (MySQL 8 / utf8mb4)
-- GENERATED from "River_Major Tasks_Sub Tasks 24-06-2025_Zia_Draft.docx" by gen_tasks.js.
-- Ids are explicit (not AUTO_INCREMENT): the Flutter app seeds the same ids
-- locally, and report sync references them. Re-run this whole file to reset.

CREATE DATABASE IF NOT EXISTS cmms_river CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE cmms_river;

DROP TABLE IF EXISTS sub_tasks;
DROP TABLE IF EXISTS major_tasks;

CREATE TABLE major_tasks (
  id INT PRIMARY KEY,
  task_name VARCHAR(255) NOT NULL,
  task_code VARCHAR(32) NULL,
  display_order INT NOT NULL DEFAULT 0,
  category VARCHAR(32) NULL,
  is_active TINYINT(1) NOT NULL DEFAULT 1,
  created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

CREATE TABLE sub_tasks (
  id INT PRIMARY KEY,
  major_task_id INT NOT NULL,
  sub_task_name VARCHAR(255) NOT NULL,
  sub_task_code VARCHAR(32) NULL,
  display_order INT NOT NULL DEFAULT 0,
  requires_comment TINYINT(1) NOT NULL DEFAULT 0,
  is_active TINYINT(1) NOT NULL DEFAULT 1,
  created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT fk_sub_tasks_major FOREIGN KEY (major_task_id)
    REFERENCES major_tasks(id) ON DELETE CASCADE,
  INDEX idx_sub_tasks_major (major_task_id)
) ENGINE=InnoDB;

INSERT INTO major_tasks (id, task_name, display_order, category) VALUES
${majors.map((m, i) => `  (${i + 1}, ${sq(m.name)}, ${i + 1}, ${sq(m.category)})`).join(',\n')};

INSERT INTO sub_tasks (id, major_task_id, sub_task_name, display_order, requires_comment) VALUES
${subRows.map((r) => `  (${r.id}, ${r.majorId}, ${sq(r.name)}, ${r.order}, ${r.rc ? 1 : 0})`).join(',\n')};

-- Report submissions from the field app. IF NOT EXISTS and no FK to the
-- master tables above: master data is drop-reseeded by this file, and
-- submitted reports must survive that (and keep ids of since-deleted tasks).
CREATE TABLE IF NOT EXISTS reports (
  uuid CHAR(36) PRIMARY KEY,
  user_id VARCHAR(64) NOT NULL,
  shelter_code VARCHAR(32) NOT NULL,
  major_task_id INT NOT NULL,
  comments TEXT,
  device_info VARCHAR(64),
  created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS report_sub_tasks (
  report_uuid CHAR(36) NOT NULL,
  sub_task_id INT NOT NULL,
  PRIMARY KEY (report_uuid, sub_task_id),
  CONSTRAINT fk_rst_report FOREIGN KEY (report_uuid)
    REFERENCES reports(uuid) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS report_photos (
  id INT AUTO_INCREMENT PRIMARY KEY,
  report_uuid CHAR(36) NOT NULL,
  file_path VARCHAR(255) NOT NULL,
  caption VARCHAR(255),
  CONSTRAINT fk_photo_report FOREIGN KEY (report_uuid)
    REFERENCES reports(uuid) ON DELETE CASCADE
) ENGINE=InnoDB;
`;
fs.mkdirSync('D:/riverBackend', { recursive: true });
fs.writeFileSync('D:/riverBackend/schema.sql', sql);

// ---- emit Dart seed ----
const dq = (s) => `'${s.replace(/\\/g, '\\\\').replace(/'/g, "\\'").replace(/\$/g, '\\$')}'`;
const dart = `// GENERATED from "River_Major Tasks_Sub Tasks 24-06-2025_Zia_Draft.docx"
// by riverBackend/tools/gen_tasks.js (which also emits riverBackend/schema.sql
// with the same ids) — regenerate, don't hand-edit.

/// (id, name, category) — display_order == id.
const seedMajorTasks = <(int, String, String)>[
${majors.map((m, i) => `  (${i + 1}, ${dq(m.name)}, ${dq(m.category)}),`).join('\n')}
];

/// (id, majorTaskId, displayOrder, name, requiresComment)
const seedSubTasks = <(int, int, int, String, bool)>[
${subRows.map((r) => `  (${r.id}, ${r.majorId}, ${r.order}, ${dq(r.name)}, ${r.rc}),`).join('\n')}
];
`;
fs.writeFileSync('D:/riverApp/lib/data/local/database/seed_tasks.dart', dart);

console.log(`OK: 32 major tasks, ${total} sub-tasks, ${rcCount} requires_comment.`);
