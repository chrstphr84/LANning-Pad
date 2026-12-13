// Text sync between this page and the host. DOM-free so it can be tested in Node
// with a fake fetch and clock (see test/pad.test.js).
//
// Invariants:
// - savedText is what the host holds at revision `base`; the draft is "saved"
//   only when the editor text equals savedText.
// - Only one save is in flight. Its acknowledgement marks saved only the exact
//   text it sent; newer typing schedules another save.
// - Saves send If-Match: base. A 412 means another device changed the pad; the
//   draft is kept until the user picks a version.
// - A read is applied only if nothing changed locally while it was in flight
//   (epoch check) and there are no unsaved edits, so stale reads can't clobber typing.
function createSync(o) {
  const api = o.api;
  const debounceMs = o.debounceMs ?? 300;
  const pollMs = o.pollMs ?? 1000;
  const maxBackoffMs = o.maxBackoffMs ?? 30000;
  const setT = o.setTimeout, clearT = o.clearTimeout, now = o.now;

  const s = {
    loaded: false,
    base: null,
    savedText: '',
    inflight: null,      // text currently being sent
    unconfirmed: null,   // text of a save whose response was lost; it may or may not have landed
    conflict: null,      // host copy {text, v} after a rejected save
    error: null,
    failures: 0,
    retryAt: 0,
    epoch: 0,
    reachable: true,
  };
  let saveTimer = null, retryTimer = null, pollTimer = null, polling = false, stopped = false;

  function state() {
    if (!s.loaded) return s.reachable ? 'loading' : 'offline';
    if (s.conflict) return 'conflict';
    if (s.inflight !== null || saveTimer) return 'saving';
    if (o.getText() !== s.savedText) return 'unsaved';
    return 'saved';
  }

  function report() {
    o.onStatus({
      state: state(),
      error: s.error,
      reachable: s.reachable,
      retryInMs: retryTimer ? Math.max(0, s.retryAt - now()) : null,
      conflict: s.conflict,
    });
  }

  function adopt(text, v) {
    s.savedText = text;
    s.base = v;
    s.epoch++;
  }

  function scheduleSave(delay) {
    if (saveTimer) clearT(saveTimer);
    saveTimer = setT(() => { saveTimer = null; save(); }, delay);
  }

  function edited() {
    s.epoch++;
    if (s.loaded && !s.conflict && !retryTimer) scheduleSave(debounceMs);
    report();
  }

  function fail(msg, retry) {
    s.error = msg;
    s.failures++;
    if (retry) {
      const delay = Math.min(maxBackoffMs, 1000 * 2 ** (s.failures - 1));
      s.retryAt = now() + delay;
      retryTimer = setT(() => { retryTimer = null; save(); }, delay);
    }
    report();
  }

  function succeeded() {
    s.error = null;
    s.failures = 0;
    s.unconfirmed = null;
    if (o.getText() !== s.savedText) scheduleSave(0);
  }

  async function save() {
    if (stopped || s.inflight !== null || s.conflict || !s.loaded) return;
    if (retryTimer) { clearT(retryTimer); retryTimer = null; }
    const text = o.getText();
    if (text === s.savedText && s.unconfirmed === null) { s.error = null; report(); return; }
    s.inflight = text;
    report();
    let r, body;
    try {
      r = await o.fetch(api, { method: 'POST', headers: { 'If-Match': '"' + s.base + '"' }, body: text });
      body = await r.json().catch(() => ({}));
    } catch (e) {
      // The request may have reached the host; remember it so a 412 on retry can be reconciled.
      s.inflight = null;
      s.unconfirmed = text;
      s.reachable = false;
      return fail("Can't reach the host", true);
    }
    s.inflight = null;
    s.reachable = true;
    if (r.status === 200) {
      adopt(text, body.v);
      succeeded();
    } else if (r.status === 412) {
      if (body.text === text) {
        adopt(text, body.v);
        succeeded();
      } else if (s.unconfirmed !== null && body.text === s.unconfirmed) {
        // Our earlier save did land; build on it rather than reporting a conflict.
        adopt(body.text, body.v);
        succeeded();
      } else {
        s.unconfirmed = null;
        s.error = null;
        s.conflict = { text: body.text, v: body.v };
      }
    } else if (r.status === 413) {
      return fail('Too large to save (10 MB limit)', false);
    } else if (r.status === 401) {
      return fail('Password required — reload the page', false);
    } else {
      return fail('Host error ' + r.status, true);
    }
    report();
  }

  async function poll() {
    if (stopped || polling) return schedulePoll();
    polling = true;
    const epoch = s.epoch;
    const url = s.loaded && !s.conflict ? api + '?since=' + encodeURIComponent(s.base) : api;
    try {
      const r = await o.fetch(url);
      if (r.status !== 200 && r.status !== 204) throw new Error('status ' + r.status);
      const wasUnreachable = !s.reachable;
      s.reachable = true;
      if (r.status === 200) {
        const d = await r.json();
        if (!s.loaded) {
          o.setText(d.text);
          adopt(d.text, d.v);
          s.loaded = true;
          o.onLoaded?.();
        } else if (s.conflict) {
          s.conflict = { text: d.text, v: d.v };
        } else if (epoch === s.epoch && s.inflight === null && !saveTimer && o.getText() === s.savedText) {
          o.setText(d.text);
          adopt(d.text, d.v);
        }
      }
      // Host is back: retry a waiting save now instead of after the backoff.
      if (wasUnreachable && retryTimer) save();
    } catch (e) {
      s.reachable = false;
    } finally {
      polling = false;
    }
    report();
    schedulePoll();
  }

  function schedulePoll() {
    if (!stopped && !pollTimer) pollTimer = setT(() => { pollTimer = null; poll(); }, pollMs);
  }

  return {
    start() { report(); poll(); },
    stop() { stopped = true; [saveTimer, retryTimer, pollTimer].forEach(t => t && clearT(t)); },
    edited,
    refresh: report,
    retryNow() { save(); },
    keepMine() {
      if (!s.conflict) return;
      adopt(s.conflict.text, s.conflict.v);
      s.conflict = null;
      scheduleSave(0);
      report();
    },
    loadHost() {
      if (!s.conflict) return;
      o.setText(s.conflict.text);
      adopt(s.conflict.text, s.conflict.v);
      s.conflict = null;
      report();
    },
    _state: s,
  };
}

if (typeof module !== 'undefined') module.exports = { createSync };
