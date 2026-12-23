// Tests for the optional page auto-refresh (web/refresh.js). Run: node --test test/
const test = require('node:test');
const assert = require('node:assert/strict');
const { createAutoRefresh, saveView, restoreView } = require('../web/refresh.js');

function harness({ everyMs = 1000, canReload = () => true, check = async () => true } = {}) {
  const timers = [];
  const h = { reloads: 0, checks: 0, can: canReload };
  h.ar = createAutoRefresh({
    everyMs, retryMs: 100,
    canReload: () => h.can(),
    check: async () => { h.checks++; return check(); },
    reload: () => { h.reloads++; },
    setTimeout: (f, ms) => { timers.push({ f, ms }); return timers.length; },
    clearTimeout: () => {},
  });
  h.timers = timers;
  // Runs the most recent timer and lets its async work finish.
  h.tick = async () => { const t = timers.pop(); await t.f(); return t.ms; };
  return h;
}

test('off when everyMs is 0', () => {
  const h = harness({ everyMs: 0 });
  h.ar.start();
  assert.equal(h.timers.length, 0);
});

test('reloads after the interval when nothing would be lost', async () => {
  const h = harness();
  h.ar.start();
  assert.equal(h.timers[0].ms, 1000);
  await h.tick();
  assert.equal(h.reloads, 1);
});

test('waits while unsafe, then reloads once safe', async () => {
  const h = harness();
  let safe = false;
  h.can = () => safe;
  h.ar.start();
  await h.tick();
  assert.equal(h.reloads, 0);
  assert.equal(h.checks, 0, 'host not asked while unsafe');
  assert.equal(h.timers.at(-1).ms, 100, 'retries soon');
  safe = true;
  await h.tick();
  assert.equal(h.reloads, 1);
});

test("doesn't reload when the host can't be reached", async () => {
  const h = harness({ check: async () => { throw new Error('offline'); } });
  h.ar.start();
  await h.tick();
  assert.equal(h.reloads, 0);
  assert.equal(h.timers.at(-1).ms, 100);
});

test('an edit that starts while the host is asked stops the reload', async () => {
  let editing = false;
  const h = harness({ check: async () => { editing = true; return true; } });
  h.can = () => !editing;
  h.ar.start();
  await h.tick();
  assert.equal(h.reloads, 0);
});

test('caret, selection and scroll survive a reload', () => {
  const store = new Map();
  const storage = { setItem: (k, v) => store.set(k, v), getItem: k => store.get(k) ?? null, removeItem: k => store.delete(k) };
  let focused = null, scrolled = null;
  const doc = { activeElement: null };
  const win = { document: doc, scrollY: 40, scrollTo: (x, y) => { scrolled = y; } };
  const t = { value: 'hello world', selectionStart: 2, selectionEnd: 5, scrollTop: 7,
    focus() { focused = true; }, setSelectionRange(s, e) { this.selectionStart = s; this.selectionEnd = e; } };
  doc.activeElement = t;
  saveView(storage, t, win);

  const t2 = { ...t, value: 'hel', selectionStart: 0, selectionEnd: 0, scrollTop: 0 };
  assert.equal(restoreView(storage, t2, win), true);
  assert.equal(focused, true);
  assert.deepEqual([t2.selectionStart, t2.selectionEnd], [2, 3], 'clamped to the shorter text');
  assert.equal(t2.scrollTop, 7);
  assert.equal(scrolled, 40);
  assert.equal(restoreView(storage, t2, win), false, 'used once');
});
