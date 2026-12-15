// Tests for URL detection in the pad (web/links.js). Run: node --test test/links.test.js
const test = require('node:test');
const assert = require('node:assert/strict');
const { findLinks } = require('../web/links.js');

const urls = text => findLinks(text).map(l => l.url);
const spans = text => findLinks(text).map(l => text.slice(l.start, l.end));

test('finds http and https URLs with paths, queries and fragments', () => {
  assert.deepEqual(urls('see https://example.com/a/b?x=1&y=2#top and http://10.0.0.5:8001/'),
    ['https://example.com/a/b?x=1&y=2#top', 'http://10.0.0.5:8001/']);
});

test('www. addresses open as https', () => {
  assert.deepEqual(urls('go to www.example.com/docs now'), ['https://www.example.com/docs']);
  assert.deepEqual(spans('go to www.example.com/docs now'), ['www.example.com/docs']);
});

test('sentence punctuation after a URL is left out', () => {
  assert.deepEqual(spans('Open https://example.com. Then https://a.io/x, and https://b.io/y!'),
    ['https://example.com', 'https://a.io/x', 'https://b.io/y']);
  assert.deepEqual(spans('"https://example.com/q"'), ['https://example.com/q']);
});

test('brackets around a URL are left out, brackets inside it are kept', () => {
  assert.deepEqual(spans('(see https://example.com/page)'), ['https://example.com/page']);
  assert.deepEqual(spans('https://en.wikipedia.org/wiki/Mercury_(planet)'), ['https://en.wikipedia.org/wiki/Mercury_(planet)']);
  assert.deepEqual(spans('[https://example.com]'), ['https://example.com']);
});

test('offsets point at the URL in the original text, across lines', () => {
  const text = 'line one\n  https://example.com/x\nend';
  const [l] = findLinks(text);
  assert.equal(text.slice(l.start, l.end), 'https://example.com/x');
});

test('things that only look like links are ignored', () => {
  assert.deepEqual(urls('example.com mailto:a@b.c ftp://x.y javascript:alert(1) https:// www. file:///etc/hosts'), []);
});
