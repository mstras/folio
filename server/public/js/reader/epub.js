import { html, useState, useEffect, useRef } from '/vendor/preact-htm.mjs';
import { get, post, put, del, prefs as getPrefs, setPrefs, sizeFor } from '../api.js';
import { Sheet } from '../ui.js';
import { Icon } from '../icons.js';
import { toast } from '../ui.js';
import { useSession, useWakeLock } from './session.js';
import { Panel, TypePanel, TtsBar, READER_THEMES, FONTS, HL_COLORS, resolveTheme } from './chrome.js';
import { Speaker, splitSentences, rangeForOffsets, textBlocks } from './tts.js';
import { exitReader, useRecapFlow, fetchBookFile, Loading } from './common.js';

const script = (src) => new Promise((ok, bad) => { if (document.querySelector(`script[src="${src}"]`)) return ok(); const s = document.createElement('script'); s.src = src; s.onload = ok; s.onerror = () => bad(new Error('Failed to load ' + src)); document.head.appendChild(s); });
let libs = null;
const loadLibs = () => (libs ||= script('/vendor/jszip.min.js').then(() => script('/vendor/epub.min.js')));

function bookCss(p) {
  const t = READER_THEMES[resolveTheme(p.theme)];
  const fam = FONTS[p.font]?.family;
  return `
html { -webkit-text-size-adjust: 100%; color-scheme: ${['paper', 'sepia'].includes(resolveTheme(p.theme)) ? 'light' : 'dark'}; }
html, body { background: transparent !important; color: ${t.fg} !important; }
body * { color: inherit !important; background-color: transparent !important; border-color: color-mix(in srgb, ${t.fg} 25%, transparent) !important; }
${p.publisherStyles
  ? `${fam ? `body, p { font-family: ${fam}; }` : ''}\np { line-height: ${p.lineHeight} !important; }`
  : `${fam ? `body, p, li, blockquote, dd, dt, div, span, td, em, i, b, strong, a, h1, h2, h3, h4, h5, h6 { font-family: ${fam} !important; }` : ''}
p, li, blockquote, dd, div { line-height: ${p.lineHeight} !important; }
p, li, blockquote, dd { text-align: ${p.justify ? 'justify' : 'start'} !important; hyphens: auto; -webkit-hyphens: auto; }`}
a, a * { color: ${t.link} !important; }
img, svg, video { max-width: 100% !important; height: auto; }
::selection { background: rgba(234, 165, 60, .32); }
::highlight(folio-tts) { background-color: rgba(234, 165, 60, .38); }
`;
}

const isLandscapeNow = () => window.innerWidth > window.innerHeight;

function applyToContents(contents, p) {
  const doc = contents.document; if (!doc?.head) return;
  const f = FONTS[p.font];
  if (f?.css && !doc.getElementById('folio-font-' + p.font)) {
    for (const w of ['400', '400-italic', '700', '700-italic']) {
      const l = doc.createElement('link'); l.rel = 'stylesheet'; l.href = `${location.origin}/fonts/${f.css}/${w}.css`; if (w === '400') l.id = 'folio-font-' + p.font; doc.head.appendChild(l);
    }
  }
  let st = doc.getElementById('folio-style');
  if (!st) { st = doc.createElement('style'); st.id = 'folio-style'; doc.head.appendChild(st); }
  st.textContent = bookCss(p);
}

export function EpubReader({ book }) {
  const rootRef = useRef(); const viewerRef = useRef();
  const R = useRef({}); // rendition, epub, speaker, flags
  const [p, setP] = useState(getPrefs());
  const pRef = useRef(p); pRef.current = p;
  const [status, setStatus] = useState({ text: 'Downloading from your library…' });
  const [chrome, setChrome] = useState(false);
  const [loc, setLoc] = useState(null);
  const [toc, setToc] = useState([]);
  const [panel, setPanel] = useState(null);
  const [back, setBack] = useState(null);
  const [sel, setSel] = useState(null);
  const [anns, setAnns] = useState([]);
  const [tts, setTts] = useState({ on: false, playing: false });
  const [slider, setSlider] = useState(null);
  const [defn, setDefn] = useState(null);
  const session = useSession(book.id);
  useWakeLock(p.keepAwake);
  const ready = !!loc;
  const recap = useRecapFlow(book, ready, () => (R.current.loc ? { chapterIndex: R.current.loc.index, chapterFraction: R.current.loc.frac } : undefined));
  const theme = resolveTheme(p.theme);

  const set = (patch) => setP(setPrefs(patch));

  // ---------- open book ----------
  useEffect(() => {
    let dead = false; let saveTimer;
    (async () => {
      try {
        const [buf] = await Promise.all([fetchBookFile(book, f => setStatus({ text: `Downloading… ${Math.round(f * 100)}%` })), loadLibs()]);
        if (dead) return;
        setStatus({ text: 'Opening…' });
        const eb = window.ePub(buf);
        const rendition = eb.renderTo(viewerRef.current, { width: '100%', height: '100%', flow: pRef.current.flow === 'scrolled' ? 'scrolled-doc' : 'paginated', spread: pRef.current.spread === 'none' ? 'none' : 'auto', minSpreadWidth: 960, allowScriptedContent: false });
        Object.assign(R.current, { eb, rendition });
        rendition.themes.fontSize(sizeFor(pRef.current) + '%');
        rendition.hooks.content.register((contents) => { applyToContents(contents, pRef.current); bindContents(contents); });
        await eb.ready;
        const flat = []; const walk = (items, depth) => items.forEach(i => { flat.push({ label: i.label.trim(), href: i.href, depth, index: eb.spine.get(i.href.split('#')[0])?.index }); if (i.subitems?.length) walk(i.subitems, depth + 1); });
        walk(eb.navigation?.toc || [], 0);
        R.current.toc = flat; setToc(flat);

        rendition.on('relocated', (l) => onRelocated(l, saveTimer, (t) => (saveTimer = t)));
        rendition.on('selected', onSelected);
        rendition.on('keyup', onKey);
        try { await rendition.display(book.progress.locator || undefined); } catch { await rendition.display(); }
        if (dead) return;
        setStatus(null);

        // Annotations
        get(`/api/books/${book.id}/annotations`).then(list => { setAnns(list); list.filter(a => a.kind === 'highlight').forEach(drawHighlight); }).catch(() => {});

        // Locations for accurate percentages (cached per book)
        const key = 'folio.loc.' + book.id; const cached = localStorage.getItem(key);
        if (cached) eb.locations.load(cached);
        else { await eb.locations.generate(1200); try { localStorage.setItem(key, eb.locations.save()); } catch {} }
        if (!dead && rendition.currentLocation()?.start) onRelocated(rendition.currentLocation(), saveTimer, t => (saveTimer = t), true);
      } catch (e) { console.error(e); if (!dead) setStatus({ error: e.message || 'This book could not be opened.' }); }
    })();
    const k = (e) => onKey(e);
    addEventListener('keyup', k);
    // Keep the exact place across rotation/resizes: epub.js re-paginates and can drift a page.
    let rt; let wasLandscape = isLandscapeNow();
    const onResize = () => {
      const anchor = R.current.loc?.cfi; clearTimeout(rt);
      rt = setTimeout(() => {
        const r = R.current.rendition; if (!r || !anchor) return;
        const nowLandscape = isLandscapeNow();
        if (nowLandscape !== wasLandscape) { wasLandscape = nowLandscape; r.themes.fontSize(sizeFor(pRef.current) + '%'); }
        r.resize(); r.display(anchor);
      }, 250);
    };
    addEventListener('resize', onResize);
    return () => { dead = true; removeEventListener('keyup', k); removeEventListener('resize', onResize); clearTimeout(rt); R.current.speaker?.stop(); try { R.current.rendition?.destroy(); R.current.eb?.destroy(); } catch {} };
  }, []);

  function onRelocated(l, saveTimer, setTimer, quiet) {
    const { eb } = R.current; const start = l.start; if (!start) return;
    const end = l.end?.index === start.index ? l.end : start;
    const total = end.displayed?.total || 1; const page = end.displayed?.page || 1;
    const frac = Math.min(1, page / total);
    const percent = eb.locations.length() ? eb.locations.percentageFromCfi(start.cfi) : (start.index + frac) / Math.max(1, eb.spine.length);
    const chapter = [...(R.current.toc || [])].reverse().find(t => t.index != null && t.index <= start.index);
    const next = { cfi: start.cfi, endCfi: l.end?.cfi, index: start.index, frac, percent, chapterTitle: chapter?.label || '', page: start.displayed?.page || 1, pages: total };
    R.current.loc = next; setLoc(next);
    if (!quiet) session.page();
    session.progress(percent);
    clearTimeout(saveTimer);
    setTimer(setTimeout(() => put(`/api/books/${book.id}/progress`, { locator: next.cfi, percent, chapterIndex: next.index, chapterTitle: next.chapterTitle, chapterFraction: frac }).catch(() => {}), 1200));
    // Read-aloud continuity
    if (R.current.ttsContinue) { R.current.ttsContinue = false; setTimeout(startSpeaking, 350); }
    else if (R.current.ttsPlaying && !R.current.ttsTurning) setTimeout(startSpeaking, 200);
    R.current.ttsTurning = false;
  }

  const turn = (dir) => {
    const r = R.current.rendition; if (!r) return; setSel(null); setDefn(null);
    const go = dir > 0 ? r.next() : r.prev();
    if (pRef.current.pageAnim === 'slide' && pRef.current.flow !== 'scrolled' && !matchMedia('(prefers-reduced-motion: reduce)').matches) {
      Promise.resolve(go).then(() => viewerRef.current?.animate([{ opacity: 0.35, transform: `translateX(${dir * 26}px)` }, { opacity: 1, transform: 'none' }], { duration: 220, easing: 'cubic-bezier(.2,.8,.2,1)' }));
    }
  };
  function onKey(e) {
    if (e.target?.tagName === 'INPUT' || e.target?.tagName === 'SELECT') return;
    if (e.key === 'ArrowRight' || e.key === 'PageDown' || (e.key === ' ' && !e.shiftKey)) turn(1);
    else if (e.key === 'ArrowLeft' || e.key === 'PageUp' || (e.key === ' ' && e.shiftKey)) turn(-1);
    else if (e.key === 'Escape') setChrome(c => !c);
  }

  function bindContents(contents) {
    const doc = contents.document; const win = contents.window;
    doc.addEventListener('keyup', onKey);
    let touch = null;
    doc.addEventListener('touchstart', e => { const t = e.changedTouches[0]; touch = { x: t.clientX, y: t.clientY, at: Date.now() }; }, { passive: true });
    doc.addEventListener('touchend', e => {
      if (!touch) return; const t = e.changedTouches[0]; const dx = t.clientX - touch.x, dy = t.clientY - touch.y;
      if (pRef.current.flow !== 'scrolled' && Math.abs(dx) > 50 && Math.abs(dx) > Math.abs(dy) * 1.5 && Date.now() - touch.at < 700 && !win.getSelection()?.toString()) { R.current.swiped = Date.now(); turn(dx < 0 ? 1 : -1); }
      touch = null;
    }, { passive: true });
    doc.addEventListener('click', e => {
      if (Date.now() - (R.current.swiped || 0) < 400) return;
      if (win.getSelection()?.toString()) return;
      if (e.target.closest?.('a[href]')) return;
      setSel(null);
      if (pRef.current.flow === 'scrolled') return setChrome(c => !c);
      const vr = viewerRef.current.getBoundingClientRect(); const ir = win.frameElement.getBoundingClientRect();
      const rx = (ir.left + e.clientX - vr.left) / vr.width;
      if (rx < 0.28) turn(-1); else if (rx > 0.72) turn(1); else setChrome(c => !c);
    });
  }

  function onSelected(cfiRange, contents) {
    try {
      const range = contents.range(cfiRange); const rect = range.getBoundingClientRect();
      const ir = contents.window.frameElement.getBoundingClientRect(); const rr = rootRef.current.getBoundingClientRect();
      setSel({ cfi: cfiRange, text: range.toString().trim(), x: Math.min(rr.width - 120, Math.max(120, ir.left + rect.left + rect.width / 2 - rr.left)), y: Math.max(70, ir.top + rect.top - rr.top), contents });
    } catch {}
  }

  function drawHighlight(a) {
    try {
      R.current.rendition.annotations.highlight(a.locator, { id: a.id }, () => {
        if (confirm(`Remove this highlight?${a.note ? `\n\nNote: ${a.note}` : ''}`)) removeAnnotation(a);
      }, 'folio-hl', { fill: HL_COLORS[a.color] || HL_COLORS.yellow, 'fill-opacity': '0.35', 'mix-blend-mode': 'multiply' });
    } catch {}
  }
  async function addHighlight(color, withNote) {
    const s = sel; if (!s) return;
    const note = withNote ? prompt('Add a note') || '' : '';
    const a = await post(`/api/books/${book.id}/annotations`, { kind: 'highlight', locator: s.cfi, text: s.text, color, note, chapterTitle: R.current.loc?.chapterTitle });
    setAnns(x => [...x, a]); drawHighlight(a);
    s.contents.window.getSelection()?.removeAllRanges(); setSel(null);
  }
  async function lookUp() {
    const s = sel; if (!s) return;
    let context = '';
    try { context = s.contents.range(s.cfi).startContainer.parentElement?.closest('p,li,blockquote,div')?.textContent || ''; } catch {}
    setDefn({ x: s.x, y: s.y, word: s.text, loading: true }); setSel(null);
    try { const d = await get(`/api/define?word=${encodeURIComponent(s.text)}&context=${encodeURIComponent(context.slice(0, 400))}&lang=${(document.documentElement.lang || 'en').slice(0, 2)}`); setDefn({ x: s.x, y: s.y, ...d }); }
    catch (e) { setDefn({ x: s.x, y: s.y, word: s.text, error: e.message }); }
  }
  async function removeAnnotation(a) {
    await del(`/api/annotations/${a.id}`); setAnns(x => x.filter(y => y.id !== a.id));
    if (a.kind === 'highlight') try { R.current.rendition.annotations.remove(a.locator, 'highlight'); } catch {}
  }

  const cfiCmp = (a, b) => new window.ePub.CFI().compare(a, b);
  const pageBookmark = loc && anns.find(a => a.kind === 'bookmark' && cfiCmp(a.locator, loc.cfi) >= 0 && (!loc.endCfi || cfiCmp(a.locator, loc.endCfi) <= 0));
  const toggleBookmark = async () => {
    if (pageBookmark) return removeAnnotation(pageBookmark);
    const a = await post(`/api/books/${book.id}/annotations`, { kind: 'bookmark', locator: loc.cfi, text: `${loc.chapterTitle || 'Bookmark'} · ${Math.round(loc.percent * 100)}%`, chapterTitle: loc.chapterTitle });
    setAnns(x => [...x, a]); toast('Bookmarked');
  };
  const jump = (target) => { if (R.current.loc) setBack(R.current.loc.cfi); setPanel(null); R.current.rendition.display(target); };

  // ---------- prefs changes ----------
  const first = useRef(true);
  useEffect(() => {
    if (first.current) { first.current = false; return; }
    const r = R.current.rendition; if (!r) return;
    r.getContents().forEach(c => applyToContents(c, p));
    r.themes.fontSize(sizeFor(p) + '%');
    const flow = p.flow === 'scrolled' ? 'scrolled-doc' : 'paginated';
    if (r.settings.flow !== flow) r.flow(flow);
    const spread = p.spread === 'none' ? 'none' : 'auto';
    if (r.settings.spread !== spread) r.spread(spread, 960);
    const cfi = R.current.loc?.cfi;
    clearTimeout(R.current.reflow);
    const relayout = () => { r.resize(); if (cfi) r.display(cfi); };
    R.current.reflow = setTimeout(async () => {
      relayout();
      // Web fonts load asynchronously inside the book's iframe; re-paginate once they are ready.
      await Promise.all(r.getContents().map(c => c.document.fonts?.ready).filter(Boolean));
      setTimeout(relayout, 60);
    }, 80);
  }, [p.theme, p.font, p.size, p.sizeLandscape, p.lineHeight, p.margin, p.justify, p.flow, p.spread, p.publisherStyles]);

  useEffect(() => {
    if (p.orientationLock === 'auto' || !screen.orientation?.lock) { try { screen.orientation?.unlock?.(); } catch {} return; }
    screen.orientation.lock(p.orientationLock).catch(() => {});
    return () => { try { screen.orientation.unlock(); } catch {} };
  }, [p.orientationLock]);

  // ---------- read aloud ----------
  function currentContents() { const r = R.current.rendition; const idx = R.current.loc?.index; return r.getContents().find(c => c.sectionIndex === idx) || r.getContents()[0]; }
  function startSpeaking() {
    const { rendition } = R.current; const contents = currentContents(); const l = R.current.loc;
    if (!contents || !l) return;
    let from = null; try { from = contents.range(l.cfi); } catch {}
    const items = [];
    for (const block of textBlocks(contents.document, from)) {
      for (const s of splitSentences(block.textContent)) {
        const r = rangeForOffsets(block, s.start, s.end); if (!r) continue;
        if (from && from.comparePoint(r.endContainer, r.endOffset) === -1) continue;
        items.push({ text: s.text, range: r, contents });
      }
    }
    if (!R.current.speaker) R.current.speaker = new Speaker({
      onSentence: (item) => {
        const win = item.contents.window;
        if (win.CSS?.highlights && win.Highlight) win.CSS.highlights.set('folio-tts', new win.Highlight(item.range));
        try {
          const r0 = item.range.cloneRange(); r0.collapse(true);
          const cfi = item.contents.cfiFromRange(r0); const cur = rendition.currentLocation();
          if (pRef.current.flow !== 'scrolled' && cur?.end?.cfi && cfiCmp(cfi, cur.end.cfi) > 0) { R.current.ttsTurning = true; rendition.next(); }
        } catch {}
      },
      onEnd: () => { R.current.ttsContinue = true; R.current.ttsTurning = true; rendition.next(); },
      onState: (playing) => { R.current.ttsPlaying = playing; session.playing(playing); setTts(t => ({ ...t, playing })); },
    });
    if (!items.length) { R.current.ttsContinue = true; rendition.next(); return; }
    R.current.speaker.load(items); R.current.speaker.play({ voice: pRef.current.voice, rate: pRef.current.rate });
  }
  const clearTtsHighlight = () => R.current.rendition?.getContents().forEach(c => c.window.CSS?.highlights?.delete('folio-tts'));
  const toggleSpeak = () => { if (R.current.ttsPlaying) { R.current.speaker.pause(); clearTtsHighlight(); } else startSpeaking(); };
  const closeTts = () => { R.current.speaker?.stop(); R.current.ttsPlaying = false; clearTtsHighlight(); setTts({ on: false, playing: false }); session.playing(false); };
  useEffect(() => { if (R.current.ttsPlaying) startSpeaking(); }, [p.voice, p.rate]);

  function scrubLabel(v) {
    try {
      const { eb } = R.current; const cfi = eb.locations.cfiFromPercentage(v / 1000);
      const idx = eb.spine.get(cfi)?.index;
      return [...(R.current.toc || [])].reverse().find(t => t.index != null && t.index <= idx)?.label || `${Math.round(v / 10)}%`;
    } catch { return ''; }
  }

  // ---------- render ----------
  const pct = loc ? Math.round(loc.percent * 100) : 0;
  const pagesLeft = loc ? Math.max(0, loc.pages - loc.page) : 0;
  const hasLocations = !!R.current.eb?.locations?.length();
  return html`<div class=${'reader' + (chrome ? ' chrome' : '') + (p.texture ? ' textured' : '')} data-rt=${theme} ref=${rootRef} style=${{ '--rm': `${p.margin}vw` }}>
    ${p.lineGuide && html`<div class="line-guide" aria-hidden="true"><i></i></div>`}
    ${p.flow !== 'scrolled' && html`<div class="r-run top"><span>${loc?.chapterTitle || book.title}</span></div>`}
    <div class=${'viewer' + (p.flow === 'scrolled' ? ' scrolled' : '')} ref=${viewerRef}></div>
    ${p.flow !== 'scrolled' && html`
      <div class="r-run bottom"><span>${loc ? (pagesLeft ? `${pagesLeft} page${pagesLeft === 1 ? '' : 's'} left in chapter` : 'Last page in chapter') : ''}</span><span>·</span><span>${pct}%</span></div>
      <div class="tap l" onClick=${() => turn(-1)}></div><div class="tap r" onClick=${() => turn(1)}></div>`}
    ${status && html`<${Loading} book=${book} text=${status.text} error=${status.error} />`}

    <div class="r-bar top">
      <button class="icon-btn" onClick=${exitReader} aria-label="Back to library">${Icon.back()}</button>
      <button class="icon-btn" onClick=${() => setPanel('toc')} aria-label="Contents">${Icon.toc()}</button>
      <div class="r-title"><b>${book.title}</b><small>${book.authors}</small></div>
      <button class="icon-btn" onClick=${recap.open} title="Story so far" aria-label="Story so far">${Icon.sparkle()}</button>
      <button class="icon-btn" onClick=${() => setPanel('chars')} title="Characters" aria-label="Characters">${Icon.user()}</button>
      <button class=${'icon-btn' + (tts.on ? ' on' : '')} onClick=${() => { if (tts.on) closeTts(); else { setTts({ on: true, playing: false }); startSpeaking(); } }} title="Read aloud" aria-label="Read aloud">${Icon.speaker()}</button>
      <button class=${'icon-btn' + (pageBookmark ? ' on' : '')} onClick=${toggleBookmark} title="Bookmark" aria-label="Bookmark">${Icon.bookmark({ fill: pageBookmark ? 'currentColor' : 'none' })}</button>
      <button class="icon-btn" onClick=${() => setPanel('type')} aria-label="Appearance">${Icon.type()}</button>
    </div>
    <div class="r-bar bottom">
      ${back && html`<button class="btn sm r-back" onClick=${() => { const b = back; setBack(null); R.current.rendition.display(b); }}>${Icon.back({ size: 16 })} Back to where you were</button>`}
      <div class="r-slider">
        <span>${slider != null ? `${Math.round(slider / 10)}%` : loc?.chapterTitle || ''}</span>
        <span style="position:relative;flex:1;display:flex">
        ${slider != null && html`<span class="scrub-bubble" style=${{ left: `${slider / 10}%` }}>${scrubLabel(slider)} · ${Math.round(slider / 10)}%</span>`}
        <input type="range" min="0" max="1000" value=${slider ?? Math.round((loc?.percent || 0) * 1000)} disabled=${!hasLocations} style=${{ '--fill': `${(slider ?? Math.round((loc?.percent || 0) * 1000)) / 10}%` }}
          onInput=${e => setSlider(Number(e.target.value))}
          onChange=${e => { const v = Number(e.target.value); setSlider(null); jump(R.current.eb.locations.cfiFromPercentage(v / 1000)); }} /></span>
        <span>${hasLocations ? `${pct}%` : 'Indexing…'}</span>
      </div>
    </div>

    ${sel && html`<div class="sel-pop" style=${{ left: sel.x, top: sel.y }}>
      ${Object.entries(HL_COLORS).map(([k, c]) => html`<button class="c" style=${{ background: c }} title=${`Highlight ${k}`} onClick=${() => addHighlight(k)}></button>`)}
      <button class="icon-btn" title="Highlight with note" onClick=${() => addHighlight('yellow', true)}>${Icon.highlight({ size: 17 })}</button>
      ${sel.text.split(/\s+/).length <= 4 && html`<button class="icon-btn" title="Look up" onClick=${lookUp} style="width:auto;padding:0 8px;font-size:13px;font-weight:600">Define</button>`}
      <button class="icon-btn" title="Copy" onClick=${() => { navigator.clipboard?.writeText(sel.text); toast('Copied'); setSel(null); }}>⧉</button>
    </div>`}

    ${defn && html`<div style="position:absolute;inset:0;z-index:8" onClick=${() => setDefn(null)}></div>
      <div class="def-pop" style=${{ left: Math.min(Math.max(defn.x, 190), innerWidth - 190), top: Math.min(defn.y + 30, innerHeight - 300) }}>
        <h4>${defn.word}</h4>${defn.phonetic && html`<div class="faint" style="font-size:13px">${defn.phonetic}</div>`}
        ${defn.loading ? html`<div class="spin" style="margin-top:12px"></div>` : defn.error ? html`<div class="muted" style="margin-top:8px">${defn.error}</div>`
          : defn.meanings.map(m => html`${m.partOfSpeech && html`<div class="pos">${m.partOfSpeech}</div>`}<ol>${m.definitions.map(d => html`<li>${d}</li>`)}</ol>`)}
        ${defn.source === 'ai' && html`<div class="faint" style="font-size:11.5px;margin-top:10px">Explained by AI from the sentence around it.</div>`}
      </div>`}
    ${tts.on && html`<${TtsBar} playing=${tts.playing} onToggle=${toggleSpeak} onClose=${closeTts} p=${p} set=${set} />`}
    ${panel === 'type' && html`<${TypePanel} p=${p} set=${set} onClose=${() => setPanel(null)} />`}
    ${panel === 'chars' && html`<${CharactersPanel} book=${book} pos=${R.current.loc ? { chapterIndex: R.current.loc.index, chapterFraction: R.current.loc.frac } : null} onClose=${() => setPanel(null)} />`}
    ${panel === 'toc' && html`<${TocPanel} toc=${toc} loc=${loc} anns=${anns} onJump=${jump} onRemove=${removeAnnotation} bookId=${book.id} onClose=${() => setPanel(null)} />`}
    ${recap.ui}
  </div>`;
}

function TocPanel({ toc, loc, anns, onJump, onRemove, onClose, bookId }) {
  const [tab, setTab] = useState('toc');
  const cur = [...toc].reverse().find(t => t.index != null && loc && t.index <= loc.index);
  const hls = anns.filter(a => a.kind === 'highlight'); const bms = anns.filter(a => a.kind === 'bookmark');
  return html`<${Panel} title="Contents" onClose=${onClose}>
    <div class="seg" style="margin-bottom:14px;width:100%">${[['toc', 'Chapters'], ['bm', `Bookmarks${bms.length ? ` (${bms.length})` : ''}`], ['hl', `Highlights${hls.length ? ` (${hls.length})` : ''}`]].map(([k, l]) => html`<button style="flex:1" class=${tab === k ? 'on' : ''} onClick=${() => setTab(k)}>${l}</button>`)}</div>
    ${tab === 'toc' && html`<div class="toc">${toc.length ? toc.map(t => html`<button class=${'item' + (t === cur ? ' cur' : '')} style=${{ paddingLeft: 10 + t.depth * 16 }} onClick=${() => onJump(t.href)}>${t.label}</button>`) : html`<div class="muted">This book has no table of contents.</div>`}</div>`}
    ${tab === 'bm' && (bms.length ? bms.map(a => html`<div class="ann" onClick=${() => onJump(a.locator)}><div style="font-weight:600">${a.text}</div><div class="meta"><span>${new Date(a.created_at).toLocaleDateString()}</span><button onClick=${e => { e.stopPropagation(); onRemove(a); }}>Remove</button></div></div>`) : html`<div class="muted">Tap the bookmark icon to save your place.</div>`)}
    ${tab === 'hl' && html`${hls.length > 0 && html`<a class="btn sm" style="margin-bottom:10px" href=${`/api/books/${bookId}/annotations/export`} download>${Icon.download({ size: 16 })} Export as Markdown</a>`}
      ${hls.length ? hls.map(a => html`<div class="ann" style=${{ '--hl': HL_COLORS[a.color] }} onClick=${() => onJump(a.locator)}><q>${a.text}</q>${a.note && html`<div class="note">${a.note}</div>`}<div class="meta"><span>${a.chapter_title}</span><button onClick=${e => { e.stopPropagation(); onRemove(a); }}>Remove</button></div></div>`) : html`<div class="muted">Select text while reading to highlight it.</div>`}`}
  <//>`;
}

function CharactersPanel({ book, pos, onClose }) {
  const [job, setJob] = useState(null); const [err, setErr] = useState('');
  useEffect(() => {
    let dead = false, t;
    (async () => {
      try {
        const { jobId } = await post(`/api/books/${book.id}/characters`, pos || {});
        const poll = async () => { if (dead) return; const j = await get(`/api/recap/${jobId}`); setJob(j); if (j.status === 'running') t = setTimeout(poll, 1500); else if (j.status === 'error') setErr(j.error); };
        poll();
      } catch (e) { setErr(e.message); }
    })();
    return () => { dead = true; clearTimeout(t); };
  }, []);
  let list = []; try { if (job?.status === 'done') list = JSON.parse(job.result); } catch {}
  return html`<${Panel} title="Characters" side="right" onClose=${onClose}>
    <div class="faint" style="font-size:12.5px;margin-bottom:12px">Everyone you've met so far${book.series ? `, including earlier books in ${book.series}` : ''}. No spoilers past your page.</div>
    ${err ? html`<div class="error">${err}</div>` : job?.status !== 'done' ? html`<div style="display:grid;justify-items:center;gap:10px;padding:30px 0" class="muted"><div class="spin"></div>${job?.stage || 'Reading…'}</div>`
      : list.map(c => html`<div class="char"><div><b>${c.name}</b>${c.role && html`<span class="role">${c.role}</span>`}${c.fromEarlierBook && html` <span class="chip" style="height:20px;font-size:11px;padding:0 8px">Earlier book</span>`}</div>
        ${c.aka && html`<div class="aka">Also: ${c.aka}</div>`}<p>${c.description}</p></div>`)}
  <//>`;
}
