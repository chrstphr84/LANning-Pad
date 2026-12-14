// Tests for the page's shared-files logic (web/files.js). Run: node --test test/files.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const { createFiles, formatSize } = require('../web/files.js');

const flush = async () => { for (let i = 0; i < 10; i++) await new Promise(r => setImmediate(r)); };

// Stand-in for the host's /files API plus a controllable XMLHttpRequest.
function setup({ maxFile = 100, total = 300 } = {}) {
  const host = { files: [], v: 0, maxFile, total, down: false, deletes: [], lists: 0, notModified: 0 };
  const used = () => host.files.reduce((n, f) => n + f.size, 0);
  const json = (status, body) => ({ status, ok: status < 300, json: async () => body });
  const fetch = async (url, opts = {}) => {
    if (host.down) throw new Error('offline');
    const u = new URL(url);
    if (opts.method === 'DELETE' && u.pathname === '/files') {
      const ids = u.searchParams.get('all') === '1' ? host.files.map(f => f.id) : u.searchParams.getAll('id');
      if (!ids.length) return json(400);
      host.deletes.push(...ids);
      host.files = host.files.filter(f => !ids.includes(f.id));
      host.v++;
      return json(204);
    }
    if (opts.method === 'DELETE') {
      const id = u.pathname.split('/').pop();
      host.deletes.push(id);
      const before = host.files.length;
      host.files = host.files.filter(f => f.id !== id);
      if (host.files.length !== before) host.v++;
      return json(204);
    }
    host.lists++;
    if (u.searchParams.get('since') === String(host.v)) { host.notModified++; return json(204); }
    return json(200, { files: host.files.slice(), v: String(host.v), maxFile: host.maxFile, available: host.total - used() });
  };

  const xhrs = [];
  const xhr = () => {
    const x = {
      upload: {}, status: 0, responseText: '', aborted: false,
      open(method, url) { this.method = method; this.url = new URL(url); },
      send(body) { this.body = body; },
      progress(n) { this.upload.onprogress({ lengthComputable: true, loaded: n }); },
      finish(status, body = {}) {
        this.status = status;
        this.responseText = JSON.stringify(body);
        if (status === 201) {
          host.files.push({ id: 'id' + host.files.length + 'x', name: this.url.searchParams.get('name'), size: this.body.size });
          host.v++;
        }
        this.onload();
      },
      fail() { this.onerror(); },
      abort() { this.aborted = true; this.onabort(); },
    };
    xhrs.push(x);
    return x;
  };

  let t = 0, seq = 0;
  const timers = new Map();
  const states = [];
  const files = createFiles({
    api: 'http://host/files', fetch, xhr,
    onChange: st => states.push(st),
    setTimeout(fn, ms) { const id = ++seq; timers.set(id, { at: t + ms, fn }); return id; },
    clearTimeout(id) { timers.delete(id); },
  });
  const advance = async ms => {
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
  };
  return { host, files, xhrs, states, last: () => states[states.length - 1], advance };
}

const file = (name, size) => ({ name, size });

test('list loads, then unchanged polls are 204 and cause no re-render', async () => {
  const s = setup();
  s.host.files = [{ id: 'a', name: 'a.txt', size: 3 }];
  s.files.start();
  await s.advance(0);
  assert.deepEqual(s.last().files.map(f => f.name), ['a.txt']);
  const renders = s.states.length;
  await s.advance(6000);
  assert.equal(s.host.notModified, 3);
  assert.equal(s.states.length, renders);
});

test('upload reports progress, then disappears into the host list', async () => {
  const s = setup();
  s.files.start();
  await s.advance(0);
  s.files.add([file('report.pdf', 40)]);
  const x = s.xhrs[0];
  assert.equal(x.method, 'POST');
  assert.equal(x.url.searchParams.get('name'), 'report.pdf');
  x.progress(10);
  assert.equal(s.last().uploads[0].loaded, 10);
  assert.equal(s.last().uploads[0].state, 'uploading');
  x.finish(201);
  await s.advance(0);
  assert.equal(s.last().uploads.length, 0);
  assert.deepEqual(s.last().files.map(f => f.name), ['report.pdf']);
});

test('uploads run one at a time', async () => {
  const s = setup();
  s.files.start();
  await s.advance(0);
  s.files.add([file('one', 10), file('two', 10)]);
  assert.equal(s.xhrs.length, 1);
  assert.deepEqual(s.last().uploads.map(u => u.state), ['uploading', 'queued']);
  s.xhrs[0].finish(201);
  await s.advance(0);
  assert.equal(s.xhrs.length, 2);
  assert.equal(s.xhrs[1].url.searchParams.get('name'), 'two');
});

test('a file over the per-file limit fails before uploading, without Retry', async () => {
  const s = setup({ maxFile: 100 });
  s.files.start();
  await s.advance(0);
  s.files.add([file('huge.iso', 101)]);
  assert.equal(s.xhrs.length, 0);
  const u = s.last().uploads[0];
  assert.equal(u.state, 'failed');
  assert.equal(u.canRetry, false);
  assert.match(u.error, /limit is 100 bytes per file/);
});

test('not enough room fails before uploading; Retry works once space is freed', async () => {
  const s = setup({ maxFile: 100, total: 100 });
  s.host.files = [{ id: 'old', name: 'old', size: 80 }];
  s.files.start();
  await s.advance(0);
  s.files.add([file('new', 50)]);
  assert.equal(s.xhrs.length, 0);
  assert.equal(s.last().uploads[0].canRetry, true);
  assert.match(s.last().uploads[0].error, /Not enough room: this file needs 50 bytes and 20 bytes is free/);

  assert.equal(await s.files.remove('old'), true);
  await s.advance(0);
  s.files.retry(s.last().uploads[0].key);
  assert.equal(s.xhrs.length, 1);
});

test('host refusal shows its message; interrupted uploads can be retried', async () => {
  const s = setup();
  s.files.start();
  await s.advance(0);
  s.files.add([file('a', 10)]);
  s.xhrs[0].finish(507, { error: 'Not enough room on the host.' });
  await s.advance(0);
  assert.equal(s.last().uploads[0].error, 'Not enough room on the host.');
  assert.equal(s.last().uploads[0].canRetry, true);

  s.files.retry(s.last().uploads[0].key);
  s.xhrs[1].fail();
  assert.match(s.last().uploads[0].error, /Couldn't reach the host/);
  s.files.retry(s.last().uploads[0].key);
  s.xhrs[2].finish(201);
  await s.advance(0);
  assert.equal(s.last().uploads.length, 0);
  assert.equal(s.host.files.length, 1);
});

test('413 from the host is not retryable', async () => {
  const s = setup();
  s.files.start();
  await s.advance(0);
  s.files.add([file('a', 10)]);
  s.xhrs[0].finish(413, { error: 'Too big.' });
  assert.equal(s.last().uploads[0].canRetry, false);
});

test('cancel aborts the upload and starts the next one', async () => {
  const s = setup();
  s.files.start();
  await s.advance(0);
  s.files.add([file('one', 10), file('two', 10)]);
  s.files.dismiss(s.last().uploads[0].key);
  assert.equal(s.xhrs[0].aborted, true);
  assert.deepEqual(s.last().uploads.map(u => u.name), ['two']);
  assert.equal(s.xhrs.length, 2);
});

test('folders are refused with a hint, not uploaded', async () => {
  const s = setup();
  s.files.start();
  await s.advance(0);
  s.files.add([{ name: 'Photos', size: 0, isFolder: true }]);
  assert.equal(s.xhrs.length, 0);
  assert.match(s.last().uploads[0].error, /Zip it first/);
});

test('remove deletes for everyone and reports failure when offline', async () => {
  const s = setup();
  s.host.files = [{ id: 'a', name: 'a', size: 1 }];
  s.files.start();
  await s.advance(0);
  assert.equal(await s.files.remove('a'), true);
  assert.deepEqual(s.host.deletes, ['a']);
  assert.equal(s.last().files.length, 0);

  s.host.files = [{ id: 'b', name: 'b', size: 1 }];
  s.host.v++;
  await s.advance(2000);
  s.host.down = true;
  assert.equal(await s.files.remove('b'), false);
  assert.equal(s.last().files.length, 1);
});

test('formatSize uses decimal units like Finder', () => {
  assert.equal(formatSize(999), '999 bytes');
  assert.equal(formatSize(1500), '1.5 KB');
  assert.equal(formatSize(1024 * 1024 * 1024), '1.1 GB');
  assert.equal(formatSize(4096 * 1024 * 1024), '4.3 GB');
  assert.equal(formatSize(250e6), '250 MB');
});

test('removeMany removes selected files or all of them in one request', async () => {
  const s = setup();
  s.host.files = [{ id: 'a', name: 'a', size: 1 }, { id: 'b', name: 'b', size: 1 }, { id: 'c', name: 'c', size: 1 }];
  s.files.start();
  await flush();
  assert.equal(await s.files.removeMany(['a', 'c']), true);
  assert.deepEqual(s.host.deletes, ['a', 'c']);
  await flush();
  assert.deepEqual(s.last().files.map(f => f.id), ['b']);
  assert.equal(await s.files.removeMany(null), true);
  await flush();
  assert.deepEqual(s.last().files, []);
  s.host.down = true;
  assert.equal(await s.files.removeMany(null), false);
  s.files.stop();
});
