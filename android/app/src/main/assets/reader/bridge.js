// Bridge between the native Folio app and epub.js. Native → JS via window.folio.*, JS → native via webkit.messageHandlers.folio.
(function () {
  const post = (type, data) => { try { window.FolioAndroid.postMessage(JSON.stringify(Object.assign({ type }, data || {}))); } catch (e) {} };
  window.onerror = (m) => post('error', { message: String(m) });
  const THEMES = { paper: ['#24211c', '#a5641a', 'light'], sepia: ['#3f3121', '#9a5a12', 'light'], dusk: ['#dcd6cb', '#eaa53c', 'dark'], night: ['#cdc6b8', '#eaa53c', 'dark'], oled: ['#b4ad9f', '#eaa53c', 'dark'] };
  const FONTS = { publisher: '', newyork: "ui-serif, 'New York', Georgia, serif", literata: "'Literata', Georgia, serif", georgia: "Georgia, serif", charter: "Charter, Georgia, serif", sans: "-apple-system, system-ui, sans-serif", atkinson: "'Atkinson Hyperlegible', sans-serif", opendyslexic: "'OpenDyslexic', sans-serif" };
  const FACES = `@font-face{font-family:'Literata';src:url(https://appassets.androidplatform.net/assets/reader/literata-latin-400-normal.woff2)}@font-face{font-family:'Literata';font-weight:700;src:url(https://appassets.androidplatform.net/assets/reader/literata-latin-700-normal.woff2)}@font-face{font-family:'Literata';font-style:italic;src:url(https://appassets.androidplatform.net/assets/reader/literata-latin-400-italic.woff2)}@font-face{font-family:'OpenDyslexic';src:url(https://appassets.androidplatform.net/assets/reader/opendyslexic-latin-400-normal.woff2)}@font-face{font-family:'OpenDyslexic';font-weight:700;src:url(https://appassets.androidplatform.net/assets/reader/opendyslexic-latin-700-normal.woff2)}@font-face{font-family:'Atkinson Hyperlegible';src:url(https://appassets.androidplatform.net/assets/reader/atkinson-hyperlegible-latin-400-normal.woff2)}@font-face{font-family:'Atkinson Hyperlegible';font-weight:700;src:url(https://appassets.androidplatform.net/assets/reader/atkinson-hyperlegible-latin-700-normal.woff2)}`;
  let book, rendition, prefs = {}, toc = [], loc = null, speech = [], speakContents = null;
  const landscape = () => window.innerWidth > window.innerHeight;
  const sizeFor = (p) => (landscape() && p.sizeLandscape ? p.sizeLandscape : p.size);
  // Page turns: with a native animation (curl/slide) the app snapshots first, then calls folio.next/prev.
  const turn = (dir) => { if (prefs.pageAnim && prefs.pageAnim !== 'none' && prefs.flow !== 'scrolled') post('turn', { dir }); else dir > 0 ? rendition.next() : rendition.prev(); };
  // Keep the exact place across rotation: re-anchor to the current CFI after re-pagination.
  let rt, wasLandscape = landscape();
  window.addEventListener('resize', () => {
    const anchor = loc && loc.cfi; clearTimeout(rt);
    rt = setTimeout(() => { if (!rendition || !anchor) return; if (landscape() !== wasLandscape) { wasLandscape = landscape(); rendition.themes.fontSize(sizeFor(prefs) + '%'); } rendition.resize(); rendition.display(anchor); }, 250);
  });

  function css(p) {
    const [fg, link, scheme] = THEMES[p.theme] || THEMES.paper; const fam = FONTS[p.font];
    return `${FACES}
html{-webkit-text-size-adjust:100%;color-scheme:${scheme}}html,body{background:transparent!important;color:${fg}!important}
body *{color:inherit!important;background-color:transparent!important}
${p.publisherStyles ? `${fam ? `body,p{font-family:${fam}}` : ''}p{line-height:${p.lineHeight}!important}` : `${fam ? `body,p,li,blockquote,dd,dt,div,span,td,em,i,b,strong,a,h1,h2,h3,h4,h5,h6{font-family:${fam}!important}` : ''}
p,li,blockquote,dd,div{line-height:${p.lineHeight}!important}
p,li,blockquote,dd{text-align:${p.justify ? 'justify' : 'start'}!important;hyphens:auto;-webkit-hyphens:auto}`}
a,a *{color:${link}!important}img,svg{max-width:100%!important;height:auto}
::selection{background:rgba(234,165,60,.32)}.folio-tts{background:rgba(234,165,60,.38)!important;border-radius:3px}`;
  }
  function apply(contents) {
    const doc = contents.document; let st = doc.getElementById('folio-style');
    if (!st) { st = doc.createElement('style'); st.id = 'folio-style'; doc.head.appendChild(st); }
    st.textContent = css(prefs);
  }
  function bind(contents) {
    const doc = contents.document, win = contents.window;
    let t0 = null;
    doc.addEventListener('touchstart', e => { const t = e.changedTouches[0]; t0 = { x: t.clientX, y: t.clientY, at: Date.now() }; }, { passive: true });
    doc.addEventListener('touchend', e => {
      if (!t0) return; const t = e.changedTouches[0]; const dx = t.clientX - t0.x, dy = t.clientY - t0.y;
      if (prefs.flow !== 'scrolled' && Math.abs(dx) > 40 && Math.abs(dx) > Math.abs(dy) * 1.4 && Date.now() - t0.at < 700 && !win.getSelection().toString()) { t0.swiped = Date.now(); turn(dx < 0 ? 1 : -1); }
      window.__swiped = t0.swiped || 0; t0 = null;
    }, { passive: true });
    doc.addEventListener('click', e => {
      if (Date.now() - (window.__swiped || 0) < 400 || win.getSelection().toString() || e.target.closest('a[href]')) return;
      const ir = win.frameElement.getBoundingClientRect(); const x = (ir.left + e.clientX) / window.innerWidth;
      const zone = prefs.flow === 'scrolled' ? 'center' : x < 0.28 ? 'left' : x > 0.72 ? 'right' : 'center';
      if (zone === 'left') turn(-1); else if (zone === 'right') turn(1);
      post('tap', { zone });
    });
  }
  function relocated(l) {
    const s = l.start; if (!s) return; const e = l.end && l.end.index === s.index ? l.end : s;
    const total = (e.displayed && e.displayed.total) || 1, page = (e.displayed && e.displayed.page) || 1;
    const frac = Math.min(1, page / total);
    const percent = book.locations.length() ? book.locations.percentageFromCfi(s.cfi) : (s.index + frac) / Math.max(1, book.spine.length);
    const ch = toc.slice().reverse().find(t => t.index != null && t.index <= s.index);
    loc = { cfi: s.cfi, endCfi: l.end && l.end.cfi, index: s.index, frac, percent, chapterTitle: ch ? ch.label : '', page: (s.displayed && s.displayed.page) || 1, pages: total };
    post('relocated', loc);
    if (window.__ttsContinue) { window.__ttsContinue = false; setTimeout(() => folio.sentences(), 300); }
  }

  function applyHighlightTheme(p) {
    const dark = (THEMES[p.theme] || THEMES.paper)[2] === 'dark';
    let st = document.getElementById('folio-hl-theme');
    if (!st) { st = document.createElement('style'); st.id = 'folio-hl-theme'; document.head.appendChild(st); }
    st.textContent = `.folio-hl, .folio-hl rect { mix-blend-mode: ${dark ? 'screen' : 'multiply'} !important; fill-opacity: ${dark ? '0.32' : '0.35'} !important; }`;
  }

  window.folio = {
    async open(o) {
      try {
        prefs = o.prefs;
        applyHighlightTheme(prefs);
        const buf = await (await fetch(o.url)).arrayBuffer();
        book = ePub(buf);
        rendition = book.renderTo('viewer', { width: '100%', height: '100%', flow: prefs.flow === 'scrolled' ? 'scrolled-doc' : 'paginated', spread: prefs.spread === 'none' ? 'none' : 'auto', minSpreadWidth: 900, allowScriptedContent: false });
        rendition.themes.fontSize(sizeFor(prefs) + '%');
        rendition.hooks.content.register(c => { apply(c); bind(c); });
        await book.ready;
        const walk = (items, d) => items.forEach(i => { const sp = book.spine.get(i.href.split('#')[0]); toc.push({ label: i.label.trim(), href: i.href, depth: d, index: sp ? sp.index : null }); if (i.subitems && i.subitems.length) walk(i.subitems, d + 1); });
        walk((book.navigation && book.navigation.toc) || [], 0);
        post('toc', { items: toc });
        rendition.on('relocated', relocated);
        rendition.on('selected', (cfi, contents) => {
          const r = contents.range(cfi), rect = r.getBoundingClientRect(), ir = contents.window.frameElement.getBoundingClientRect();
          post('selected', { cfi, text: r.toString().trim(), x: ir.left + rect.left + rect.width / 2, y: ir.top + rect.top });
        });
        try { await rendition.display(o.locator || undefined); } catch (e) { await rendition.display(); }
        post('opened', {});
        if (o.locations) book.locations.load(o.locations);
        else { await book.locations.generate(1200); post('locations', { data: book.locations.save() }); }
        const cur = rendition.currentLocation(); if (cur && cur.start) relocated(cur);
      } catch (e) { post('error', { message: e.message || String(e) }); }
    },
    next() { rendition.next(); }, prev() { rendition.prev(); },
    display(t) { return rendition.display(t); },
    displayPercent(p) { if (book.locations.length()) rendition.display(book.locations.cfiFromPercentage(p)); },
    setPrefs(p) {
      const old = prefs; prefs = p;
      applyHighlightTheme(p);
      rendition.getContents().forEach(apply);
      rendition.themes.fontSize(sizeFor(p) + '%');
      if (old.flow !== p.flow) rendition.flow(p.flow === 'scrolled' ? 'scrolled-doc' : 'paginated');
      if (old.spread !== p.spread) rendition.spread(p.spread === 'none' ? 'none' : 'auto', 900);
      const cfi = loc && loc.cfi;
      setTimeout(async () => { rendition.resize(); if (cfi) await rendition.display(cfi); await Promise.all(rendition.getContents().map(c => c.document.fonts.ready)); rendition.resize(); if (cfi) rendition.display(cfi); }, 60);
    },
    highlight(a) {
      const dark = (THEMES[prefs.theme] || THEMES.paper)[2] === 'dark';
      try { rendition.annotations.highlight(a.locator, { id: a.id }, () => post('highlightTapped', { id: a.id }), 'folio-hl', { fill: a.fill, 'fill-opacity': dark ? '0.32' : '0.35', 'mix-blend-mode': dark ? 'screen' : 'multiply' }); } catch (e) {}
    },
    removeHighlight(cfi) { try { rendition.annotations.remove(cfi, 'highlight'); } catch (e) {} },
    clearSelection() { rendition.getContents().forEach(c => c.window.getSelection().removeAllRanges()); },
    // Read-aloud: collect sentences from the current location to the end of the section
    sentences() {
      folio.clearSpeak();
      const contents = rendition.getContents().find(c => c.sectionIndex === (loc && loc.index)) || rendition.getContents()[0];
      if (!contents) return post('sentences', { items: [] });
      speakContents = contents; const doc = contents.document; let from = null; try { from = contents.range(loc.cfi); } catch (e) {}
      const BL = 'p,h1,h2,h3,h4,h5,h6,li,blockquote,dd,dt,figcaption,td,pre,div';
      const blocks = [...doc.body.querySelectorAll(BL)].filter(el => !el.querySelector(BL) && el.textContent.trim())
        .filter(el => !from || el.contains(from.startContainer) || (el.compareDocumentPosition(from.startContainer) & Node.DOCUMENT_POSITION_PRECEDING));
      speech = [];
      for (const el of blocks) {
        const text = el.textContent; const re = /[^.!?…]+(?:[.!?…]+["'”’)\]]*|$)\s*/g; let m;
        while ((m = re.exec(text))) {
          if (!m[0]) { re.lastIndex++; continue; } if (!m[0].trim()) continue;
          const r = rangeFor(el, m.index, m.index + m[0].length); if (!r) continue;
          if (from && from.comparePoint(r.endContainer, r.endOffset) === -1) continue;
          speech.push({ text: m[0].trim(), range: r });
        }
      }
      post('sentences', { items: speech.map(s => s.text) });
    },
    speakIndex(i) {
      const s = speech[i]; if (!s) return;
      const win = speakContents.window;
      if (win.CSS && win.CSS.highlights && win.Highlight) { win.CSS.highlights.set('folio-tts', new win.Highlight(s.range)); ensureHlStyle(speakContents.document); }
      try {
        const r0 = s.range.cloneRange(); r0.collapse(true); const cfi = speakContents.cfiFromRange(r0); const cur = rendition.currentLocation();
        if (prefs.flow !== 'scrolled' && cur && cur.end && new ePub.CFI().compare(cfi, cur.end.cfi) > 0) rendition.next();
      } catch (e) {}
    },
    sectionDone() { window.__ttsContinue = true; rendition.next(); },
    clearSpeak() { rendition && rendition.getContents().forEach(c => c.window.CSS && c.window.CSS.highlights && c.window.CSS.highlights.delete('folio-tts')); },
    labelAt(p) {
      try { const cfi = book.locations.cfiFromPercentage(p); const idx = book.spine.get(cfi).index; const ch = toc.slice().reverse().find(t => t.index != null && t.index <= idx); return ch ? ch.label : ''; } catch (e) { return ''; }
    },
    sentenceAround(cfi) {
      for (const c of rendition.getContents()) {
        try {
          const r = c.range(cfi); if (!r) continue;
          const node = r.startContainer.nodeType === 1 ? r.startContainer : r.startContainer.parentElement;
          const el = node && node.closest('p,li,blockquote,div');
          if (el) return el.textContent.slice(0, 400);
        } catch (e) {}
      }
      return '';
    },
    isBookmarked(cfis) {
      if (!loc) return null;
      const C = new ePub.CFI();
      return cfis.find(c => { try { return C.compare(c, loc.cfi) >= 0 && (!loc.endCfi || C.compare(c, loc.endCfi) <= 0); } catch (e) { return false; } }) || null;
    },
  };
  function ensureHlStyle(doc) { if (doc.getElementById('folio-hl-style')) return; const s = doc.createElement('style'); s.id = 'folio-hl-style'; s.textContent = '::highlight(folio-tts){background-color:rgba(234,165,60,.38)}'; doc.head.appendChild(s); }
  function rangeFor(el, start, end) {
    const w = el.ownerDocument.createTreeWalker(el, NodeFilter.SHOW_TEXT); const r = el.ownerDocument.createRange(); let pos = 0, n, ok = false;
    while ((n = w.nextNode())) { const len = n.textContent.length; if (!ok && start <= pos + len) { r.setStart(n, Math.max(0, start - pos)); ok = true; } if (ok && end <= pos + len) { r.setEnd(n, Math.max(0, end - pos)); return r; } pos += len; }
    return ok ? r : null;
  }
  post('ready', {});
})();
