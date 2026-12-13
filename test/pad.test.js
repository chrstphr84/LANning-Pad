// Regression tests for the page's sync engine (web/pad.js). Run: node --test test/
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { createSync } = require('../web/pad.js');

const rev = text => crypto.createHash('sha256').update(text).digest('hex').slice(0, 16);
const flush = async () => { for (let i = 0; i < 10; i++) await new Promise(r => setImmediate(r)); };

function makeClock() {
  let t = 0, seq = 0;
  const timers = new Map();
  return {
    now: () => t,
    setTimeout(fn, ms) { const id = ++seq; timers.set(id, { at: t + ms, fn }); return id; },
    clearTimeout(id) { timers.delete(id); },
    async advance(ms) {
      const end = t + ms;
      await flush();
      for (;;) {
        let next = null;
        for (const [id, tm] of timers) if (tm.at <= end && (!next || tm.at < next[1].at)) next = [id, tm];
        if (!next) break;
        timers.delete(next[0]);
        t = next[1].at;
        next[1].fn();
        await flush();
      }
      t = end;
      await flush();
    },
  };
}

// In-memory stand-in for the Go server's /text API. Requests are processed when
// they arrive; `hold` delays only the response, so a held GET carries old state.
function makeHost(text = '', maxBody = Infinity) {
  const h = {
    text, v: rev(text), down: false, loseNextResponse: false, hold: {}, held: [],
    gets: 0, posts: 0, notModified: 0,
    handle(url, opts = {}) {
      if (opts.method === 'POST') {
        h.posts++;
        const body = opts.body;
        if (body.length > maxBody) return [413, { error: 'body too large' }];
        const ifMatch = (opts.headers?.['If-Match'] || '').replace(/"/g, '');
        if (ifMatch && ifMatch !== h.v) return [412, { text: h.text, v: h.v }];
        h.text = body; h.v = rev(body);
        return [200, { v: h.v }];
      }
      h.gets++;
      const since = new URL(url).searchParams.get('since');
      if (since && since === h.v) { h.notModified++; return [204, null]; }
      return [200, { text: h.text, v: h.v }];
    },
    fetch(url, opts = {}) {
      if (h.down) return Promise.reject(new TypeError('Failed to fetch'));
      const [status, body] = h.handle(url, opts);
      if (opts.method === 'POST' && h.loseNextResponse) {
        h.loseNextResponse = false;
        return Promise.reject(new TypeError('network connection was lost'));
      }
      const res = { status, json: async () => body };
      const method = opts.method || 'GET';
      if (h.hold[method]) return new Promise(r => h.held.push(() => r(res)));
      return Promise.resolve(res);
    },
    async release() { const q = h.held.splice(0); q.forEach(f => f()); await flush(); },
    // Another device writing directly.
    set(text) { h.text = text; h.v = rev(text); },
  };
  return h;
}

function makeClient(host, clock) {
  const ed = { value: '' };
  const c = { ed, status: null, statuses: [] };
  c.sync = createSync({
    api: 'http://host/text',
    fetch: (u, o) => host.fetch(u, o),
    getText: () => ed.value,
    setText: v => { ed.value = v; },
    onStatus: st => { c.status = st; c.statuses.push(st.state); },
    setTimeout: clock.setTimeout, clearTimeout: clock.clearTimeout, now: clock.now,
  });
  c.type = s => { ed.value = s; c.sync.edited(); };
  c.sync.start();
  return c;
}

async function setup(text = '') {
  const clock = makeClock(), host = makeHost(text);
  const c = makeClient(host, clock);
  await clock.advance(0);
  return { clock, host, c };
}

test('initial load shows host text and nothing is saved before it arrives', async () => {
  const clock = makeClock(), host = makeHost('from host');
  host.down = true;
  const c = makeClient(host, clock);
  await clock.advance(0);
  assert.equal(c.status.state, 'offline');
  c.type('typed too early'); // the page keeps the textarea read-only; the engine must not save either
  await clock.advance(5000);
  assert.equal(host.posts, 0);
  host.down = false;
  await clock.advance(1000);
  assert.equal(c.ed.value, 'from host');
  assert.equal(c.status.state, 'saved');
});

test('failed save keeps the draft, retries with backoff, and saves on reconnect', async () => {
  const { clock, host, c } = await setup('start');
  host.down = true;
  c.type('start + edit');
  await clock.advance(300);
  assert.equal(c.status.state, 'unsaved');
  assert.match(c.status.error, /reach the host/);
  assert.ok(c.status.retryInMs > 0, 'a retry is scheduled');
  assert.equal(c.ed.value, 'start + edit');
  await clock.advance(10_000); // still down: backoff keeps retrying
  assert.equal(c.status.state, 'unsaved');
  host.down = false;
  await clock.advance(1000); // next poll succeeds and triggers the retry immediately
  assert.equal(host.text, 'start + edit');
  assert.equal(c.status.state, 'saved');
  assert.equal(c.status.error, null);
});

test('ack for an older save does not mark newer typing as saved', async () => {
  const { clock, host, c } = await setup('');
  host.hold.POST = true;
  c.type('a');
  await clock.advance(300); // POST "a" in flight
  c.type('ab');
  await clock.advance(1000); // polls during the in-flight save must not touch the editor
  assert.equal(c.ed.value, 'ab');
  host.hold.POST = false;
  await host.release(); // ack for "a"
  assert.notEqual(c.status.state, 'saved');
  assert.equal(c.ed.value, 'ab');
  await clock.advance(1000);
  assert.equal(host.text, 'ab');
  assert.equal(c.ed.value, 'ab');
  assert.equal(c.status.state, 'saved');
});

test('a read that overlaps local typing is ignored', async () => {
  const { clock, host, c } = await setup('');
  host.set('from other device');
  host.hold.GET = true;
  await clock.advance(1000); // poll GET processed with the remote text; response held
  c.type('mine');
  await host.release();
  assert.equal(c.ed.value, 'mine', 'stale read did not replace typing');
  host.hold.GET = false;
  await clock.advance(300);
  assert.equal(c.status.state, 'conflict');
  assert.equal(c.ed.value, 'mine');
  assert.equal(host.text, 'from other device', 'nothing overwritten without a choice');
});

test('a read that returns after a newer save is ignored', async () => {
  const { clock, host, c } = await setup('');
  host.set('older remote');
  host.hold.GET = true;
  await clock.advance(1000); // GET captures "older remote"; response held
  host.set(''); // the other device reverts before this client saves
  c.type('newer local');
  await clock.advance(300); // POST succeeds (POSTs aren't held)
  assert.equal(host.text, 'newer local');
  assert.equal(c.status.state, 'saved');
  await host.release(); // the stale GET arrives last
  assert.equal(c.ed.value, 'newer local');
  assert.equal(c.status.state, 'saved');
});

test('server restart with the same text does not cause a conflict', async () => {
  const { clock, host, c } = await setup('hello');
  host.down = true;
  c.type('hello world');
  await clock.advance(300);
  assert.equal(c.status.state, 'unsaved');
  host.down = false; // restarted: revision is derived from the text, so it is unchanged
  await clock.advance(1000);
  assert.equal(host.text, 'hello world');
  assert.equal(c.status.state, 'saved');
});

test('lost response: retry reconciles instead of overwriting or conflicting', async () => {
  const { clock, host, c } = await setup('');
  host.loseNextResponse = true;
  c.type('a');
  await clock.advance(300); // "a" lands on the host but the client never hears back
  assert.equal(host.text, 'a');
  assert.equal(c.status.state, 'unsaved');
  c.type('ab');
  await clock.advance(2000);
  assert.ok(!c.statuses.includes('conflict'), 'no false conflict');
  assert.equal(host.text, 'ab');
  assert.equal(c.status.state, 'saved');
});

test('concurrent edits from two clients: keep mine', async () => {
  const clock = makeClock(), host = makeHost('');
  const a = makeClient(host, clock), b = makeClient(host, clock);
  await clock.advance(0);
  a.type('from A');
  b.type('from B');
  await clock.advance(300);
  const [winner, loser] = host.text === 'from A' ? [a, b] : [b, a];
  assert.equal(loser.status.state, 'conflict');
  assert.equal(loser.ed.value, loser === a ? 'from A' : 'from B', 'loser keeps its draft');
  assert.equal(winner.status.state, 'saved');
  loser.sync.keepMine();
  await clock.advance(1000);
  assert.equal(host.text, loser.ed.value);
  assert.equal(winner.ed.value, loser.ed.value, 'other client picks up the kept version');
  assert.equal(loser.status.state, 'saved');
});

test('concurrent edits from two clients: load host copy', async () => {
  const clock = makeClock(), host = makeHost('');
  const a = makeClient(host, clock), b = makeClient(host, clock);
  await clock.advance(0);
  a.type('from A');
  await clock.advance(300);
  b.type('from B'); // B hasn't polled since A saved
  await clock.advance(300);
  assert.equal(b.status.state, 'conflict');
  host.set('from A, edited again'); // host keeps changing during the conflict
  await clock.advance(1000);
  b.sync.loadHost();
  assert.equal(b.ed.value, 'from A, edited again', 'loads the latest host copy');
  await clock.advance(1000);
  assert.equal(b.status.state, 'saved');
  assert.equal(host.text, 'from A, edited again');
});

test('oversized save is reported and not retried automatically', async () => {
  const clock = makeClock(), host = makeHost('', 10);
  const c = makeClient(host, clock);
  await clock.advance(0);
  c.type('this is longer than ten bytes');
  await clock.advance(300);
  assert.equal(c.status.state, 'unsaved');
  assert.match(c.status.error, /Too large/);
  const posts = host.posts;
  await clock.advance(60_000);
  assert.equal(host.posts, posts);
  assert.equal(c.ed.value, 'this is longer than ten bytes');
});

test('unchanged polls skip sending the pad', async () => {
  const { clock, host } = await setup('big text');
  await clock.advance(5000);
  assert.equal(host.gets, 6);
  assert.equal(host.notModified, 5);
});
