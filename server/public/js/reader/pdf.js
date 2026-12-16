import { html, useState, useEffect, useRef } from '/vendor/preact-htm.mjs';
import { put, prefs as getPrefs, setPrefs } from '../api.js';
import { Icon } from '../icons.js';
import { useSession, useWakeLock } from './session.js';
import { Panel, TypePanel, TtsBar, resolveTheme } from './chrome.js';
import { Speaker, splitSentences } from './tts.js';
import { exitReader, useRecapFlow, fetchBookFile, Loading } from './common.js';

let pdfjsP = null;
const loadPdfjs = () => (pdfjsP ||= import('/vendor/pdf.min.mjs').then(m => { m.GlobalWorkerOptions.workerSrc = '/vendor/pdf.worker.min.mjs'; return m; }));

export function PdfReader({ book }) {
  const stageRef = useRef(); const R = useRef({});
  const [p, setP] = useState(getPrefs()); const pRef = useRef(p); pRef.current = p;
  const set = (patch) => setP(setPrefs(patch));
  const [status, setStatus] = useState({ text: 'Downloading from your library…' });
  const [num, setNum] = useState(0);
  const [page, setPage] = useState(Math.max(1, parseInt(book.progress.locator, 10) || 1));
  const [chrome, setChrome] = useState(false);
  const [fit, setFit] = useState('page');
  const [outline, setOutline] = useState([]);
  const [panel, setPanel] = useState(null);
  const [tts, setTts] = useState({ on: false, playing: false });
  const [size, setSize] = useState({ w: 0, h: 0 });
  const session = useSession(book.id);
  useWakeLock(p.keepAwake);
  const recap = useRecapFlow(book, num > 0, () => ({ chapterIndex: R.current.page - 1, chapterFraction: 1 }));
  const theme = resolveTheme(p.theme);
  const spread = fit === 'page' && size.w > size.h * 1.25 && p.spread !== 'none';
  R.current.page = page;

  useEffect(() => {
    let dead = false;
    (async () => {
      try {
        const [buf, pdfjs] = await Promise.all([fetchBookFile(book, f => setStatus({ text: `Downloading… ${Math.round(f * 100)}%` })), loadPdfjs()]);
        const doc = await pdfjs.getDocument({ data: new Uint8Array(buf), isEvalSupported: false }).promise;
        if (dead) return doc.destroy();
        R.current.doc = doc; setNum(doc.numPages); setStatus(null);
        setPage(pg => Math.min(pg, doc.numPages));
        try {
          const out = await doc.getOutline(); const flat = [];
          const walk = async (items, depth) => { for (const it of items || []) { let index = null; try { const dest = typeof it.dest === 'string' ? await doc.getDestination(it.dest) : it.dest; if (dest) index = await doc.getPageIndex(dest[0]); } catch {} flat.push({ label: it.title, depth, page: index != null ? index + 1 : null }); await walk(it.items, depth + 1); } };
          await walk(out, 0); if (!dead) setOutline(flat);
        } catch {}
      } catch (e) { if (!dead) setStatus({ error: e.message }); }
    })();
    const ro = new ResizeObserver(([e]) => setSize({ w: e.contentRect.width, h: e.contentRect.height }));
    ro.observe(stageRef.current);
    return () => { dead = true; ro.disconnect(); R.current.speaker?.stop(); R.current.doc?.destroy(); };
  }, []);

  // Render visible page(s)
  useEffect(() => {
    const doc = R.current.doc; if (!doc || !size.w) return;
    let dead = false; R.current.tasks?.forEach(t => t.cancel()); R.current.tasks = [];
    const pages = spread && page < num ? [page, page + 1] : [page];
    (async () => {
      const stage = stageRef.current; const canvases = [];
      for (const n of pages) {
        const pg = await doc.getPage(n); if (dead) return;
        const vp1 = pg.getViewport({ scale: 1 });
        const pad = 24; const availW = (size.w - pad * 2) / pages.length; const availH = size.h - pad * 2;
        const scale = fit === 'width' ? (size.w - pad * 2) / vp1.width : Math.min(availW / vp1.width, availH / vp1.height);
        const dpr = Math.min(window.devicePixelRatio || 1, 3);
        const vp = pg.getViewport({ scale: scale * dpr });
        const c = document.createElement('canvas'); c.width = vp.width; c.height = vp.height; c.style.width = `${vp.width / dpr}px`; c.style.height = `${vp.height / dpr}px`;
        if (pRef.current.pdfInvert !== false) c.className = 'inv';
        const task = pg.render({ canvasContext: c.getContext('2d'), viewport: vp }); R.current.tasks.push(task);
        try { await task.promise; } catch { return; }
        canvases.push(c);
      }
      if (dead) return;
      stage.querySelectorAll('canvas').forEach(c => c.remove()); canvases.forEach(c => stage.appendChild(c));
      if (fit === 'width') stage.scrollTop = 0;
    })();
    const percent = num > 1 ? (pages.at(-1) - 1) / (num - 1) : 1;
    session.progress(percent);
    const t = setTimeout(() => put(`/api/books/${book.id}/progress`, { locator: String(page), percent, chapterIndex: pages.at(-1) - 1, chapterFraction: 1, chapterTitle: chapterFor(page)?.label || `Page ${page}` }).catch(() => {}), 800);
    return () => { dead = true; clearTimeout(t); };
  }, [page, num, size.w, size.h, fit, spread, p.pdfInvert]);

  const chapterFor = (pg) => [...outline].reverse().find(o => o.page && o.page <= pg);
  const step = spread ? 2 : 1;
  const go = (d) => setPage(pg => { const n = Math.min(Math.max(1, pg + d * step), num || 1); if (n !== pg) session.page(); return n; });
  useEffect(() => {
    const k = (e) => { if (e.target.tagName === 'INPUT' || e.target.tagName === 'SELECT') return; if (['ArrowRight', 'PageDown', ' '].includes(e.key)) go(1); else if (['ArrowLeft', 'PageUp'].includes(e.key)) go(-1); };
    addEventListener('keyup', k); return () => removeEventListener('keyup', k);
  }, [num, spread]);
  const tap = (e) => { if (fit === 'width') return setChrome(c => !c); const r = e.currentTarget.getBoundingClientRect(); const x = (e.clientX - r.left) / r.width; if (x < 0.28) go(-1); else if (x > 0.72) go(1); else setChrome(c => !c); };

  // Read aloud: page text, then next page
  async function speakPage(n) {
    const pg = await R.current.doc.getPage(n); const tc = await pg.getTextContent();
    const text = tc.items.map(t => t.str + (t.hasEOL ? ' ' : '')).join('').replace(/\s+/g, ' ');
    if (!R.current.speaker) R.current.speaker = new Speaker({
      onEnd: () => { if (R.current.page < R.current.doc.numPages) { setPage(R.current.page + 1); setTimeout(() => speakPage(R.current.page), 400); } else closeTts(); },
      onState: (playing) => { session.playing(playing); setTts(t => ({ ...t, playing })); },
    });
    R.current.speaker.load(splitSentences(text)); R.current.speaker.play({ voice: pRef.current.voice, rate: pRef.current.rate });
  }
  const toggleSpeak = () => (tts.playing ? R.current.speaker.pause() : speakPage(page));
  const closeTts = () => { R.current.speaker?.stop(); setTts({ on: false, playing: false }); session.playing(false); };

  const pct = num ? Math.round(((page - 1) / Math.max(1, num - 1)) * 100) : 0;
  return html`<div class=${'reader' + (chrome ? ' chrome' : '') + (p.texture ? ' textured' : '')} data-rt=${theme}>
    <div class=${'pdf-stage' + (fit === 'width' ? ' fitw' : '')} ref=${stageRef} onClick=${tap}></div>
    ${!chrome && num > 0 && html`<div class="r-run bottom"><span>${page}${spread && page < num ? `–${page + 1}` : ''} of ${num}</span></div>`}
    ${status && html`<${Loading} book=${book} text=${status.text} error=${status.error} />`}
    <div class="r-bar top">
      <button class="icon-btn" onClick=${exitReader} aria-label="Back">${Icon.back()}</button>
      <button class="icon-btn" onClick=${() => setPanel('toc')} aria-label="Contents">${Icon.toc()}</button>
      <button class="icon-btn" onClick=${() => setPanel('grid')} aria-label="All pages" title="All pages">${Icon.layers()}</button>
      <div class="r-title"><b>${book.title}</b><small>${chapterFor(page)?.label || book.authors}</small></div>
      <button class="icon-btn" onClick=${recap.open} title="Story so far">${Icon.sparkle()}</button>
      <button class=${'icon-btn' + (tts.on ? ' on' : '')} onClick=${() => { if (tts.on) closeTts(); else { setTts({ on: true, playing: false }); speakPage(page); } }} title="Read aloud">${Icon.speaker()}</button>
      <button class=${'icon-btn' + (fit === 'width' ? ' on' : '')} onClick=${() => setFit(f => (f === 'page' ? 'width' : 'page'))} title="Fit width">⇔</button>
      <button class="icon-btn" onClick=${() => setPanel('type')} aria-label="Appearance">${Icon.type()}</button>
    </div>
    <div class="r-bar bottom"><div class="r-slider"><span>Page ${page}</span>
      <input type="range" min="1" max=${num || 1} value=${page} style=${{ '--fill': `${num > 1 ? ((page - 1) / (num - 1)) * 100 : 100}%` }} onChange=${e => setPage(Number(e.target.value))} /><span>${pct}%</span></div></div>
    ${tts.on && html`<${TtsBar} playing=${tts.playing} onToggle=${toggleSpeak} onClose=${closeTts} p=${p} set=${set} />`}
    ${panel === 'type' && html`<${TypePanel} kind="pdf" p=${p} set=${set} onClose=${() => setPanel(null)} />`}
    ${panel === 'toc' && html`<${Panel} title="Contents" onClose=${() => setPanel(null)}><div class="toc">
      ${outline.length ? outline.map(o => html`<button class=${'item' + (o === chapterFor(page) ? ' cur' : '')} style=${{ paddingLeft: 10 + o.depth * 16 }} disabled=${!o.page} onClick=${() => { setPage(o.page); setPanel(null); }}>${o.label}${o.page ? html` <span class="faint">· ${o.page}</span>` : ''}</button>`)
        : html`<div class="muted">No outline in this PDF.</div>`}</div><//>`}
    ${panel === 'grid' && html`<${Panel} title="All pages" onClose=${() => setPanel(null)}><div class="page-grid">${Array.from({ length: num }, (_, i) => html`<${PdfThumb} doc=${R.current.doc} n=${i + 1} cur=${i + 1 === page} onPick=${() => { setPage(i + 1); setPanel(null); }} />`)}</div><//>`}
    ${recap.ui}
  </div>`;
}

/** Lazily rendered page thumbnail for the PDF page grid. */
function PdfThumb({ doc, n, cur, onPick }) {
  const ref = useRef();
  useEffect(() => {
    let task, dead = false;
    const io = new IntersectionObserver(async ([e]) => {
      if (!e.isIntersecting) return; io.disconnect();
      const pg = await doc.getPage(n); if (dead) return;
      const vp = pg.getViewport({ scale: 1 }); const scale = (140 * (window.devicePixelRatio || 1)) / vp.width;
      const v = pg.getViewport({ scale }); const c = ref.current; c.width = v.width; c.height = v.height;
      task = pg.render({ canvasContext: c.getContext('2d'), viewport: v }); task.promise.catch(() => {});
    }, { rootMargin: '200px' });
    io.observe(ref.current);
    return () => { dead = true; io.disconnect(); task?.cancel(); };
  }, []);
  return html`<button class=${cur ? 'cur' : ''} onClick=${onPick}><canvas ref=${ref}></canvas>${n}</button>`;
}
