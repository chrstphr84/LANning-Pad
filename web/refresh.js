// Optional periodic reload of the pad page, so open pages pick up a newer page from the host.
// It waits until reloading can't lose anything (canReload) and the host answers (check);
// otherwise it tries again shortly. Works in browsers and in Node tests.
function createAutoRefresh(o) {
  const setT = o.setTimeout, clearT = o.clearTimeout;
  const retryMs = o.retryMs ?? 15000;
  let timer = null, stopped = false;

  function schedule(ms) {
    if (stopped) return;
    if (timer) clearT(timer);
    timer = setT(fire, ms);
  }

  async function fire() {
    timer = null;
    if (stopped) return;
    if (!o.canReload()) return schedule(retryMs);
    let ok = false;
    try { ok = await o.check(); } catch (e) {}
    if (stopped) return;
    // Re-check: an edit or upload may have started while the host was being asked.
    if (ok && o.canReload()) {
      stopped = true;
      o.reload();
    } else {
      schedule(retryMs);
    }
  }

  return {
    start() { if (o.everyMs > 0) schedule(o.everyMs); },
    stop() { stopped = true; if (timer) clearT(timer); },
  };
}

// The caret, selection and scroll position survive a reload through sessionStorage.
function saveView(storage, t, win) {
  try {
    storage.setItem('lanpad-view', JSON.stringify({
      focused: win.document.activeElement === t,
      start: t.selectionStart, end: t.selectionEnd,
      scrollTop: t.scrollTop, pageY: win.scrollY,
    }));
  } catch (e) {}
}

function restoreView(storage, t, win) {
  let v = null;
  try {
    v = JSON.parse(storage.getItem('lanpad-view'));
    storage.removeItem('lanpad-view');
  } catch (e) {}
  if (!v) return false;
  const len = t.value.length;
  if (v.focused) t.focus();
  t.setSelectionRange(Math.min(v.start, len), Math.min(v.end, len));
  t.scrollTop = v.scrollTop;
  win.scrollTo(0, v.pageY);
  return true;
}

if (typeof module !== 'undefined') module.exports = { createAutoRefresh, saveView, restoreView };
