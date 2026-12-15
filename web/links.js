// Clickable URLs in the pad. The textarea stays a plain textarea; a layer behind it
// repeats the text invisibly and underlines the URLs, so editing, sync and undo are untouched.

const URL_RE = /\b(?:https?:\/\/|www\.)[^\s<>"'`]+/gi;

// Each http(s) URL or www. address in text: { start, end, url }.
function findLinks(text) {
  const out = [];
  for (const m of text.matchAll(URL_RE)) {
    let s = m[0];
    // Punctuation that ends a sentence, or closes brackets opened before the URL, isn't part of it.
    for (;;) {
      const last = s.slice(-1);
      if ('.,;:!?\'"*'.includes(last)) { s = s.slice(0, -1); continue; }
      const pair = { ')': '(', ']': '[', '}': '{' }[last];
      if (pair && s.split(pair).length < s.split(last).length) { s = s.slice(0, -1); continue; }
      break;
    }
    const url = /^www\./i.test(s) ? 'https://' + s : s;
    if (s.length < 5 || /^(https?:\/\/|www\.)$/i.test(s)) continue;
    try {
      const u = new URL(url);
      if (!u.hostname) continue;
    } catch (e) { continue; }
    out.push({ start: m.index, end: m.index + s.length, url });
  }
  return out;
}

// Pads bigger than this keep plain text rather than slow down typing.
const MAX_CHARS = 500000;

// Wires the layer to the textarea. open(url) opens a link; onHover(url or '') reports the
// link under the pointer (the Mac app uses it for its right-click menu).
function createLinkLayer({ textarea: t, layer, open, onHover = () => {}, isMac = false }) {
  const copied = ['fontFamily', 'fontSize', 'fontWeight', 'fontStyle', 'lineHeight', 'letterSpacing', 'wordSpacing',
    'tabSize', 'textIndent', 'paddingTop', 'paddingRight', 'paddingBottom', 'paddingLeft',
    'borderTopWidth', 'borderRightWidth', 'borderBottomWidth', 'borderLeftWidth'];
  let hasLinks = false;
  let queued = false;
  let point = null; // last pointer position over the textarea
  let modifier = false;
  let hovered = '';

  // Same box and type as the textarea, measured each time: the Mac app restyles the page.
  function fit() {
    const cs = getComputedStyle(t);
    for (const p of copied) layer.style[p] = cs[p];
    layer.style.borderStyle = 'solid';
    layer.style.borderColor = 'transparent';
    layer.style.left = t.offsetLeft + 'px';
    layer.style.top = t.offsetTop + 'px';
    // clientWidth leaves out a scrollbar, so lines wrap where the textarea wraps them.
    const bx = parseFloat(cs.borderLeftWidth) + parseFloat(cs.borderRightWidth);
    const by = parseFloat(cs.borderTopWidth) + parseFloat(cs.borderBottomWidth);
    layer.style.width = (t.clientWidth + bx) + 'px';
    layer.style.height = (t.clientHeight + by) + 'px';
    scroll();
  }

  function scroll() {
    layer.scrollTop = t.scrollTop;
    layer.scrollLeft = t.scrollLeft;
  }

  function render() {
    queued = false;
    const text = t.value;
    const links = text.length > MAX_CHARS ? [] : findLinks(text);
    if (!links.length) {
      if (hasLinks) layer.replaceChildren();
      hasLinks = false;
      update();
      return;
    }
    hasLinks = true;
    const parts = [];
    let i = 0;
    for (const l of links) {
      parts.push(text.slice(i, l.start));
      const a = document.createElement('span');
      a.className = 'lp-link';
      a.textContent = text.slice(l.start, l.end);
      a.dataset.url = l.url;
      parts.push(a);
      i = l.end;
    }
    // A textarea shows a last empty line after a trailing newline; a div needs something on it.
    parts.push(text.slice(i) + '​');
    layer.replaceChildren(...parts);
    fit();
    update();
  }

  function refresh() {
    if (queued) return;
    queued = true;
    requestAnimationFrame(render);
  }

  function linkAt(x, y) {
    if (!hasLinks) return '';
    const box = t.getBoundingClientRect();
    if (x < box.left || x > box.left + t.clientWidth || y < box.top || y > box.top + t.clientHeight) return '';
    for (const a of layer.querySelectorAll('.lp-link')) {
      for (const r of a.getClientRects()) {
        if (x >= r.left && x <= r.right && y >= r.top && y <= r.bottom) return a.dataset.url;
      }
    }
    return '';
  }

  // Pointer and tooltip follow the link under the mouse and whether ⌘ (Ctrl elsewhere) is held.
  function update() {
    const url = point ? linkAt(point.x, point.y) : '';
    t.style.cursor = url && modifier ? 'pointer' : '';
    t.title = url ? `${isMac ? '⌘' : 'Ctrl'}-click to open ${url}` : '';
    if (url !== hovered) { hovered = url; onHover(url); }
  }

  const held = e => (isMac ? e.metaKey : e.ctrlKey);

  t.addEventListener('mousedown', e => {
    if (e.button !== 0 || !held(e)) return;
    const url = linkAt(e.clientX, e.clientY);
    if (!url) return;
    // Keeps the caret and selection where they were.
    e.preventDefault();
    open(url);
  });
  t.addEventListener('mousemove', e => {
    point = { x: e.clientX, y: e.clientY };
    modifier = held(e);
    update();
  });
  t.addEventListener('mouseleave', () => { point = null; update(); });
  for (const type of ['keydown', 'keyup']) {
    addEventListener(type, e => {
      if (held(e) === modifier) return;
      modifier = held(e);
      update();
    });
  }
  addEventListener('blur', () => { modifier = false; update(); });
  t.addEventListener('scroll', () => { scroll(); update(); });
  t.addEventListener('input', refresh);
  new ResizeObserver(() => { if (hasLinks) fit(); }).observe(t);
  // The Mac app's appearance settings arrive as a style sheet; text may wrap differently after.
  new MutationObserver(() => { if (hasLinks) fit(); })
    .observe(document.head, { childList: true, subtree: true, characterData: true });

  return { refresh, linkAt };
}

if (typeof module !== 'undefined') module.exports = { findLinks, createLinkLayer };
