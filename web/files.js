// Shared files: the host's list plus this page's uploads. DOM-free so it can be
// tested in Node with a fake fetch, XHR and clock (see test/files.test.js).
//
// - The list polls with ?since=<rev>, so an unchanged list costs a 204.
// - Uploads run one at a time as raw bodies (the name goes in ?name=), which
//   gives progress events and lets the host refuse an oversized file before
//   any bytes are sent.
// - A failed upload keeps its File so Retry needs no re-picking; limits known
//   from the host are checked first so obvious failures don't upload at all.
function createFiles(o) {
  const api = o.api;
  const pollMs = o.pollMs ?? 2000;
  const setT = o.setTimeout, clearT = o.clearTimeout;

  let files = [], rev = null, maxFile = null, available = null, reachable = true;
  let uploads = [], nextKey = 1, active = null, pollTimer = null, stopped = false;

  function change() {
    o.onChange({ files: files.slice(), uploads: uploads.map(u => ({ ...u, file: undefined })), reachable });
  }

  async function poll() {
    clearT(pollTimer);
    pollTimer = null;
    try {
      const r = await o.fetch(api + (rev ? '?since=' + encodeURIComponent(rev) : ''));
      if (r.status === 200) {
        const d = await r.json();
        files = d.files || [];
        rev = d.v;
        maxFile = d.maxFile;
        available = d.available;
        reachable = true;
        change();
      } else if (r.status === 204) {
        if (!reachable) { reachable = true; change(); }
      } else {
        throw new Error('HTTP ' + r.status);
      }
    } catch (e) {
      if (reachable) { reachable = false; change(); }
    }
    if (!stopped) pollTimer = setT(poll, pollMs);
  }

  function refresh() {
    rev = null; // force a full list so `available` is current
    return poll();
  }

  function preflight(u) {
    if (u.isFolder) return { error: "Folders can't be shared. Zip it first, then add the zip file.", retry: false };
    if (maxFile != null && u.size > maxFile) {
      return { error: `Too big: the limit is ${formatSize(maxFile)} per file.`, retry: false };
    }
    if (available != null && u.size > available) {
      let free = formatSize(available), need = formatSize(u.size);
      if (free === need) { free = available.toLocaleString('en-US') + ' bytes'; need = u.size.toLocaleString('en-US') + ' bytes'; }
      return { error: `Not enough room: this file needs ${need} and ${free} is free. Remove some shared files first.`, retry: true };
    }
    return null;
  }

  function add(items) {
    for (const it of items) {
      uploads.push({ key: nextKey++, name: it.name, size: it.size, loaded: 0, state: 'queued',
        error: null, canRetry: false, isFolder: !!it.isFolder, file: it });
    }
    change();
    pump();
  }

  function pump() {
    if (active) return;
    const u = uploads.find(x => x.state === 'queued');
    if (!u) return;
    const bad = preflight(u);
    if (bad) {
      fail(u, bad.error, bad.retry);
      return pump();
    }
    u.state = 'uploading';
    u.loaded = 0;
    active = u;
    change();

    const x = o.xhr();
    u.xhr = x;
    x.open('POST', api + '?name=' + encodeURIComponent(u.name));
    x.upload.onprogress = e => { if (e.lengthComputable) { u.loaded = e.loaded; change(); } };
    x.onload = () => {
      if (x.status === 201) {
        uploads = uploads.filter(y => y !== u);
        done();
        refresh();
        return;
      }
      let msg = 'The host refused the file (HTTP ' + x.status + ').';
      try { msg = JSON.parse(x.responseText).error || msg; } catch (e) {}
      // 413 won't change on retry; space and interruptions might.
      fail(u, msg, x.status !== 413);
      done();
      refresh();
    };
    x.onerror = () => { fail(u, "Couldn't reach the host. Check the connection, then retry.", true); done(); };
    x.onabort = () => { uploads = uploads.filter(y => y !== u); done(); };
    x.send(u.file);
  }

  function fail(u, msg, canRetry) {
    u.state = 'failed';
    u.error = msg;
    u.canRetry = canRetry;
    change();
  }

  function done() {
    if (active) active.xhr = null;
    active = null;
    change();
    pump();
  }

  function retry(key) {
    const u = uploads.find(x => x.key === key);
    if (!u || u.state !== 'failed') return;
    u.state = 'queued';
    u.error = null;
    change();
    pump();
  }

  function dismiss(key) {
    const u = uploads.find(x => x.key === key);
    if (!u) return;
    if (u.xhr) return u.xhr.abort(); // onabort removes it and moves on
    uploads = uploads.filter(x => x !== u);
    change();
  }

  async function remove(id) {
    try {
      const r = await o.fetch(api + '/' + encodeURIComponent(id), { method: 'DELETE' });
      if (!r.ok && r.status !== 404) throw new Error('HTTP ' + r.status);
      files = files.filter(f => f.id !== id);
      change();
      return true;
    } catch (e) {
      return false;
    } finally {
      refresh();
    }
  }

  // Removes the given files, or every file when ids is null, in one request.
  async function removeMany(ids) {
    const q = ids === null ? 'all=1' : ids.map(id => 'id=' + encodeURIComponent(id)).join('&');
    if (!q) return true;
    try {
      const r = await o.fetch(api + '?' + q, { method: 'DELETE' });
      if (!r.ok) throw new Error('HTTP ' + r.status);
      files = ids === null ? [] : files.filter(f => !ids.includes(f.id));
      change();
      return true;
    } catch (e) {
      return false;
    } finally {
      refresh();
    }
  }

  return {
    start: () => { stopped = false; poll(); },
    stop: () => { stopped = true; clearT(pollTimer); },
    add, retry, dismiss, remove, removeMany, refresh,
    downloadURL: id => api + '/' + encodeURIComponent(id),
  };
}

function formatSize(n) {
  if (n < 1000) return n + ' bytes';
  const units = ['KB', 'MB', 'GB', 'TB'];
  let v = n, i = -1;
  do { v /= 1000; i++; } while (v >= 1000 && i < units.length - 1);
  return (v >= 100 ? v.toFixed(0) : v.toFixed(1)).replace(/\.0$/, '') + ' ' + units[i];
}

if (typeof module !== 'undefined') module.exports = { createFiles, formatSize };
