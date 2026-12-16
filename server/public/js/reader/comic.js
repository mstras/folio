import { html, useState, useEffect, useRef } from '/vendor/preact-htm.mjs';
import { get, put, prefs as getPrefs, setPrefs, isLandscape } from '../api.js';
import { Icon } from '../icons.js';
import { useSession, useWakeLock } from './session.js';
import { Panel, resolveTheme } from './chrome.js';
import { exitReader, Loading } from './common.js';

/** CBZ/CBR reader: fit page/width/height, left-to-right or right-to-left (manga), two-page spreads and a page grid. */
export function ComicReader({ book }) {
  const [p, setP] = useState(getPrefs()); const set = (patch) => setP(setPrefs(patch));
  const [pages, setPages] = useState(null); const [err, setErr] = useState('');
  const [page, setPage] = useState(Math.max(0, parseInt(book.progress.locator, 10) || 0));
  const [chrome, setChrome] = useState(false); const [panel, setPanel] = useState(null);
  const [wide, setWide] = useState(isLandscape());
  const session = useSession(book.id);
  useWakeLock(p.keepAwake);
  const rtl = p.comicDir === 'rtl';
  const spread = wide && p.comicFit === 'page' && p.spread !== 'none';
  const stageRef = useRef();

  useEffect(() => { get(`/api/books/${book.id}/pages`).then(d => { setPages(d.pages); setPage(pg => Math.min(pg, d.count - 1)); }).catch(e => setErr(e.message)); }, []);
  useEffect(() => { const r = () => setWide(isLandscape()); addEventListener('resize', r); return () => removeEventListener('resize', r); }, []);
  // In a spread the cover stands alone, then pages pair up: [0], [1,2], [3,4]…
  const shown = !pages ? [] : !spread ? [page] : page === 0 ? [0] : [page % 2 ? page : page - 1, (page % 2 ? page : page - 1) + 1].filter(i => i < pages.length);
  useEffect(() => {
    if (!pages) return;
    const last = shown.at(-1); const percent = pages.length > 1 ? last / (pages.length - 1) : 1;
    session.progress(percent);
    const t = setTimeout(() => put(`/api/books/${book.id}/progress`, { locator: String(shown[0]), percent, chapterIndex: last, chapterFraction: 1, chapterTitle: `Page ${last + 1}` }).catch(() => {}), 700);
    // Preload the next pages
    for (let i = 1; i <= 3; i++) { const n = pages[last + i]; if (n) { const im = new Image(); im.src = n.url; } }
    if (stageRef.current) stageRef.current.scrollTop = 0;
    return () => clearTimeout(t);
  }, [page, pages, spread]);

  const go = (d) => {
    if (!pages) return;
    setPage(cur => {
      let n;
      if (!spread) n = cur + d;
      else { const start = cur === 0 ? 0 : (cur % 2 ? cur : cur - 1); n = d > 0 ? (start === 0 ? 1 : start + 2) : (start <= 1 ? 0 : start - 2); }
      n = Math.max(0, Math.min(pages.length - 1, n)); if (n !== cur) session.page(); return n;
    });
  };
  const fwd = (side) => go((side === 'right') !== rtl ? 1 : -1); // tapping the right side goes forward in LTR, back in RTL
  useEffect(() => {
    const k = (e) => { if (e.key === 'ArrowRight') fwd('right'); else if (e.key === 'ArrowLeft') fwd('left'); else if (e.key === ' ' || e.key === 'PageDown') go(1); else if (e.key === 'PageUp') go(-1); };
    addEventListener('keyup', k); return () => removeEventListener('keyup', k);
  }, [pages, spread, rtl]);
  const tap = (e) => { if (p.comicFit === 'width') return setChrome(c => !c); const r = e.currentTarget.getBoundingClientRect(); const x = (e.clientX - r.left) / r.width; if (x < 0.3) fwd('left'); else if (x > 0.7) fwd('right'); else setChrome(c => !c); };
  let touch = null;
  const ts = (e) => { const t = e.changedTouches[0]; touch = { x: t.clientX, y: t.clientY }; };
  const te = (e) => { if (!touch || p.comicFit === 'width') return; const t = e.changedTouches[0]; const dx = t.clientX - touch.x; if (Math.abs(dx) > 50 && Math.abs(dx) > Math.abs(t.clientY - touch.y) * 1.4) fwd(dx < 0 ? 'right' : 'left'); touch = null; };

  const theme = resolveTheme(p.theme);
  if (err || !pages) return html`<div class="reader" data-rt=${theme}><${Loading} book=${book} text="Opening comic…" error=${err} /></div>`;
  const imgs = (rtl ? [...shown].reverse() : shown).map(i => html`<img src=${pages[i].url} alt=${`Page ${i + 1}`} draggable="false" />`);
  const last = shown.at(-1);
  return html`<div class=${'reader' + (chrome ? ' chrome' : '')} data-rt=${theme === 'paper' || theme === 'sepia' ? theme : 'oled'}>
    <div ref=${stageRef} class=${`comic-stage fit-${p.comicFit}`} onClick=${tap} onTouchStart=${ts} onTouchEnd=${te}>
      ${shown.length > 1 ? html`<div class="spread">${imgs}</div>` : imgs}
    </div>
    ${!chrome && html`<div class="r-run bottom"><span>${shown.map(i => i + 1).join('–')} of ${pages.length}</span></div>`}
    <div class="r-bar top">
      <button class="icon-btn" onClick=${exitReader} aria-label="Back">${Icon.back()}</button>
      <button class="icon-btn" onClick=${() => setPanel('grid')} aria-label="All pages" title="All pages">${Icon.layers()}</button>
      <div class="r-title"><b>${book.title}</b><small>${book.authors}</small></div>
      <div class="seg" style="background:transparent">${[['page', 'Page'], ['width', 'Width'], ['height', 'Height']].map(([v, l]) => html`<button class=${p.comicFit === v ? 'on' : ''} onClick=${() => set({ comicFit: v })}>${l}</button>`)}</div>
      <button class=${'btn sm' + (rtl ? ' primary' : '')} style="margin-left:6px" onClick=${() => set({ comicDir: rtl ? 'ltr' : 'rtl' })} title="Reading direction">${rtl ? 'Right → left' : 'Left → right'}</button>
    </div>
    <div class="r-bar bottom"><div class="r-slider"><span>Page ${last + 1}</span>
      <input type="range" min="0" max=${pages.length - 1} value=${page} dir=${rtl ? 'rtl' : 'ltr'} style=${{ '--fill': `${(page / Math.max(1, pages.length - 1)) * 100}%` }} onChange=${e => setPage(Number(e.target.value))} />
      <span>${Math.round((last / Math.max(1, pages.length - 1)) * 100)}%</span></div></div>
    ${panel === 'grid' && html`<${Panel} title="All pages" onClose=${() => setPanel(null)}>
      <div class="page-grid">${pages.map((pg, i) => html`<button class=${shown.includes(i) ? 'cur' : ''} onClick=${() => { setPage(i); setPanel(null); }}><img src=${pg.url} loading="lazy" alt="" />${i + 1}</button>`)}</div>
    <//>`}
  </div>`;
}
