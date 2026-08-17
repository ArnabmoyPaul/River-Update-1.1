const test = require('node:test');
const assert = require('node:assert');
const crypto = require('crypto');
const db = require('../db');
const { ownerFor, postComment, getComments } = require('../routes/hq_comments').handlers;

const call = (handler, r) => new Promise((resolve) => {
  const res = {
    status(c) { this.code = c; return this; },
    json(b) { resolve({ code: this.code || 200, body: b }); },
  };
  const next = (err) => resolve({ code: 500, body: { error: String(err) } });
  handler(r, res, next);
});

test('ownerFor: REPORT_VIEW_ALL may target anyone, others are locked to self', () => {
  const hq = { user: { sub: 'hq.person', permissions: ['REPORT_VIEW_ALL'] } };
  assert.equal(ownerFor(hq, 'mis.river'), 'mis.river');
  assert.equal(ownerFor(hq, undefined), 'hq.person'); // default self

  const field = { user: { sub: 'mis.river', permissions: ['REPORT_VIEW_ASSIGNED'] } };
  assert.equal(ownerFor(field, 'someone.else'), 'mis.river'); // ignored
});

test('postComment: 400 without report_uuid/comment, 404 on unknown report',
  async () => {
    const missing = await call(postComment,
      { body: {}, user: { name: 'HQ Person', sub: 'hq.person' } });
    assert.equal(missing.code, 400);

    const unknown = await call(postComment, {
      body: { report_uuid: crypto.randomUUID(), comment: 'hi' },
      user: { name: 'HQ Person', sub: 'hq.person' },
    });
    assert.equal(unknown.code, 404);
  });

test('getComments: ?report_uuid= shows the thread even to a poster whose own inbox would be empty',
  async () => {
    const [[report]] = await db.query('SELECT uuid, user_id FROM reports LIMIT 1');
    const poster = { sub: 'hq.person.thread.test', name: 'HQ Person' };

    await call(postComment, {
      body: { report_uuid: report.uuid, comment: 'thread test comment' },
      user: poster,
    });

    // Root cause of the original bug: the poster doesn't own this report,
    // so their own inbox (no report_uuid) never shows what they just posted.
    const inbox = await call(getComments,
      { query: {}, user: { ...poster, permissions: ['REPORT_VIEW_ALL'] } });
    assert.ok(!inbox.body.comments.some((c) => c.comment === 'thread test comment'));

    // The report-scoped thread does show it, for a REPORT_VIEW_ALL caller...
    const thread = await call(getComments, {
      query: { report_uuid: report.uuid },
      user: { ...poster, permissions: ['REPORT_VIEW_ALL'] },
    });
    assert.equal(thread.code, 200);
    assert.ok(thread.body.comments.some((c) => c.comment === 'thread test comment'));

    // ...and for the report's actual owner, even without REPORT_VIEW_ALL...
    const owner = await call(getComments, {
      query: { report_uuid: report.uuid },
      user: { sub: report.user_id, permissions: ['REPORT_VIEW_ASSIGNED'] },
    });
    assert.ok(owner.body.comments.some((c) => c.comment === 'thread test comment'));

    // ...but not for an unrelated REPORT_VIEW_ASSIGNED caller who owns
    // neither the report nor REPORT_VIEW_ALL.
    const stranger = await call(getComments, {
      query: { report_uuid: report.uuid },
      user: { sub: 'someone.else', permissions: ['REPORT_VIEW_ASSIGNED'] },
    });
    assert.deepEqual(stranger.body.comments, []);

    await db.query(
      `DELETE FROM hq_comments WHERE report_uuid = ? AND commented_by_username = ?`,
      [report.uuid, poster.sub]);
  });

test('postComment inserts with commented_by + commented_by_username', async () => {
  const [[report]] = await db.query('SELECT uuid FROM reports LIMIT 1');
  const out = await call(postComment, {
    body: { report_uuid: report.uuid, comment: 'test comment' },
    user: { name: 'HQ Person', sub: 'hq.person' },
  });
  assert.equal(out.code, 200);
  const [[row]] = await db.query(
    `SELECT commented_by, commented_by_username FROM hq_comments
      WHERE report_uuid = ? ORDER BY id DESC LIMIT 1`, [report.uuid]);
  assert.equal(row.commented_by, 'HQ Person');
  assert.equal(row.commented_by_username, 'hq.person');
  await db.query(
    `DELETE FROM hq_comments WHERE report_uuid = ? AND commented_by_username = 'hq.person'`,
    [report.uuid]);
  await db.end();
});
