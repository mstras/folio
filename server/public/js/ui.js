import { html, useState, useEffect, useRef } from '/vendor/preact-htm.mjs';
import { Icon } from './icons.js';
import { openEntry } from './api.js';

// ---------- Router ----------
const listeners = new Set();
export function navigate(to, { replace = false } = {}) {
  if (to === location.pathname + location.search) return;
  history[replace ? 'replaceState' : 'pushState']({}, '', to);
  listeners.forEach(l => l());
  window.scrollTo({ top: 0 });
}
window.addEventListener('popstate', () => listeners.forEach(l => l()));
export function useRoute() {
  const [, force] = useState(0);
  useEffect(() => { const l = () => force(n => n + 1); listeners.add(l); return () => listeners.delete(l); }, []);
  return { path: location.pathname, query: new URLSearchParams(location.search) };
}
export const Link = ({ to, children, ...p }) => html`<a href=${to} onClick=${e => { if (e.metaKey || e.ctrlKey) return; e.preventDefault(); navigate(to); }} ...${p}>${children}</a>`;

// ---------- Toast ----------
let toastSet = null;
export const toast = (msg) => toastSet?.(msg);
export function Toaster() {
  const [msg, setMsg] = useState(null);
  useEffect(() => { toastSet = (m) => { setMsg(m); clearTimeout(toastSet.t); toastSet.t = setTimeout(() => setMsg(null), 3200); }; }, []);
  return msg ? html`<div class="toast" role="status">${msg}</div>` : null;
}

// ---------- Covers ----------
const PALETTES = [['#2b4c5e', '#16262f'], ['#6b2d2d', '#2b1313'], ['#3d5a3c', '#18251a'], ['#5a4a2b', '#2a2111'], ['#40345e', '#1a1527'], ['#6a4a2e', '#2c1d10'], ['#2e5a57', '#112624'], ['#5b2f4d', '#24121f']];
const hashStr = (s) => { let h = 0; for (const c of s || '') h = (h * 31 + c.charCodeAt(0)) | 0; return Math.abs(h); };
export function Cover({ src, title = '', author = '', badge, format, percent, finished, onColor, style }) {
  const [state, setState] = useState(src ? 'loading' : 'none');
  const imgRef = useRef();
  // A cached image can finish loading before this effect runs; check for that instead of resetting to "loading".
  useEffect(() => { const im = imgRef.current; setState(!src ? 'none' : im?.complete && im.naturalWidth ? 'ok' : 'loading'); }, [src]);
  const [a, b] = PALETTES[hashStr(title) % PALETTES.length];
  const onLoad = (e) => {
    setState('ok');
    if (onColor) try {
      const c = document.createElement('canvas'); c.width = c.height = 8; const x = c.getContext('2d');
      x.drawImage(e.target, 0, 0, 8, 8); const d = x.getImageData(0, 0, 8, 8).data; let r = 0, g = 0, bl = 0;
      for (let i = 0; i < d.length; i += 4) { r += d[i]; g += d[i + 1]; bl += d[i + 2]; }
      const n = d.length / 4; onColor(`rgb(${r / n | 0}, ${g / n | 0}, ${bl / n | 0})`);
    } catch {}
  };
  return html`<div class="cover" style=${{ ...(state !== 'ok' ? { background: `linear-gradient(160deg, ${a}, ${b})` } : {}), ...style }}>
    ${state !== 'ok' && html`<div class="gen-cover"><div><b>${title}</b><div class="rule"></div></div><small>${author}</small></div>`}
    ${src && state !== 'error' && html`<img ref=${imgRef} src=${src} alt="" loading="lazy" decoding="async" class=${state === 'ok' ? 'ok' : ''} onLoad=${onLoad} onError=${() => setState('error')} />`}
    ${badge && html`<span class="ribbon">${badge}</span>`}
    ${finished && html`<span class="check">${Icon.check()}</span>`}
    ${format && format !== 'epub' && html`<span class="fmt">${format === 'audio' ? 'Audio' : format}</span>`}
    ${percent > 0 && !finished && html`<div class="cover-prog"><i style=${{ width: `${Math.round(percent * 100)}%` }}></i></div>`}
  </div>`;
}

const isNew = (e) => !e.opened && e.updated && Date.now() - Date.parse(e.updated) < 14 * 864e5;
export function BookTile({ entry, onOpen, showNew }) {
  return html`<button class="book-tile fade-in" onClick=${() => onOpen(entry)} title=${entry.title}>
    <${Cover} src=${entry.thumbUrl || entry.coverUrl} title=${entry.title} author=${(entry.authors || []).join(', ')} format=${entry.format}
      badge=${showNew && isNew(entry) ? 'NEW' : null} percent=${entry.percent} finished=${entry.finished} />
    <div><div class="t">${entry.title}</div><div class="a">${(entry.authors || []).join(', ') || entry.sourceName || ''}</div></div>
  </button>`;
}

export function Shelf({ children }) {
  const ref = useRef();
  const go = (dir) => ref.current.scrollBy({ left: dir * ref.current.clientWidth * 0.8, behavior: 'smooth' });
  return html`<div class="shelf-wrap">
    <button class="shelf-nav l" onClick=${() => go(-1)} aria-label="Scroll left">${Icon.left()}</button>
    <div class="shelf" ref=${ref}>${children}</div>
    <button class="shelf-nav r" onClick=${() => go(1)} aria-label="Scroll right">${Icon.right()}</button>
  </div>`;
}
export const ShelfSkeleton = ({ n = 7 }) => html`<div class="shelf">${Array.from({ length: n }, () => html`<div><div class="cover skeleton"></div><div class="skeleton" style="height:12px;border-radius:6px;margin-top:12px;width:80%"></div></div>`)}</div>`;

// ---------- Sheet ----------
export function Sheet({ onClose, children, width }) {
  useEffect(() => { const k = (e) => e.key === 'Escape' && onClose(); addEventListener('keydown', k); document.body.style.overflow = 'hidden'; return () => { removeEventListener('keydown', k); document.body.style.overflow = ''; }; }, []);
  return html`<div class="scrim" onClick=${e => e.target === e.currentTarget && onClose()}>
    <div class="sheet" style=${width ? { width: `min(${width}px, 100%)` } : null} role="dialog" aria-modal="true">
      <button class="icon-btn sheet-close" onClick=${onClose} aria-label="Close">${Icon.close()}</button>
      ${children}
    </div></div>`;
}

// ---------- Book detail (from an OPDS entry) ----------
export function BookDetail({ entry, onClose }) {
  const [busy, setBusy] = useState(false); const [err, setErr] = useState('');
  const readable = ['epub', 'pdf', 'audio', 'cbz', 'cbr'].includes(entry.format);
  const start = async () => {
    setBusy(true); setErr('');
    try { const book = await openEntry(entry); onClose(); navigate(`/read/${book.id}`); }
    catch (e) { setErr(e.message); setBusy(false); }
  };
  const formats = [...new Set((entry.acquisitions || []).map(a => a.format).filter(Boolean))];
  return html`<${Sheet} onClose=${onClose}>
    <div class="detail">
      <${Cover} src=${entry.coverUrl || entry.thumbUrl} title=${entry.title} author=${(entry.authors || []).join(', ')} percent=${entry.percent} finished=${entry.finished} />
      <div>
        ${entry.sourceName && html`<div class="eyebrow">${entry.sourceName}</div>`}
        <h2 style="margin-top:6px">${entry.title}</h2>
        <div class="by">${(entry.authors || []).join(', ')}</div>
        ${entry.series && html`<div class="series">${entry.series}${entry.seriesIndex ? ` · Book ${entry.seriesIndex}` : ''}</div>`}
        <div class="tags">${formats.map(f => html`<span class="chip">${f.toUpperCase()}</span>`)}${(entry.categories || []).slice(0, 5).map(c => html`<span class="chip">${c}</span>`)}</div>
        ${entry.summary && html`<div class="summary">${entry.summary}</div>`}
        ${err && html`<div class="error" style="margin-top:18px">${err}</div>`}
        <div class="actions">
          ${readable ? html`<button class="btn primary" onClick=${start} disabled=${busy}>${busy ? html`<span class="spin" style="width:16px;height:16px"></span> Opening…` : entry.format === 'audio' ? html`${Icon.headphones({ size: 18 })} Listen` : entry.percent > 0 ? 'Continue reading' : 'Read now'}</button>`
            : html`<span class="muted">This format isn't supported yet${formats.length ? ` (${formats.join(', ')})` : ''}.</span>`}
        </div>
      </div>
    </div>
  <//>`;
}

// ---------- Minimal markdown (recaps) ----------
const esc = (s) => s.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
export function mdToHtml(md = '') {
  const inline = (s) => esc(s).replace(/\*\*(.+?)\*\*/g, '<strong>$1</strong>').replace(/(^|[^*])\*(?!\s)(.+?)\*/g, '$1<em>$2</em>');
  let out = '', list = false;
  for (const raw of md.split('\n')) {
    const l = raw.trimEnd();
    if (/^\s*[-*]\s+/.test(l)) { if (!list) { out += '<ul>'; list = true; } out += `<li>${inline(l.replace(/^\s*[-*]\s+/, ''))}</li>`; continue; }
    if (list) { out += '</ul>'; list = false; }
    if (/^#{1,6}\s/.test(l)) out += `<h2>${inline(l.replace(/^#+\s*/, ''))}</h2>`;
    else if (l.trim()) out += `<p>${inline(l)}</p>`;
  }
  return out + (list ? '</ul>' : '');
}

export const fmtMinutes = (m) => (m >= 60 ? `${Math.floor(m / 60)}h ${m % 60 ? `${m % 60}m` : ''}`.trim() : `${m}m`);
export function timeAgo(t) {
  const s = (Date.now() - t) / 1000;
  if (s < 90) return 'just now'; if (s < 3600) return `${Math.round(s / 60)} min ago`; if (s < 86400) return `${Math.round(s / 3600)} h ago`;
  if (s < 86400 * 7) return `${Math.round(s / 86400)} d ago`; return new Date(t).toLocaleDateString();
}

// ---------- Bookshelf view ----------
const spineColorCache = new Map();
function useCoverColor(src) {
  const [c, setC] = useState(spineColorCache.get(src) || null);
  useEffect(() => {
    if (!src || spineColorCache.has(src)) return;
    const im = new Image(); im.decoding = 'async';
    im.onload = () => { try { const cv = document.createElement('canvas'); cv.width = cv.height = 6; const x = cv.getContext('2d'); x.drawImage(im, 0, 0, 6, 6);
      const d = x.getImageData(0, 0, 6, 6).data; let r = 0, g = 0, b = 0; for (let i = 0; i < d.length; i += 4) { r += d[i]; g += d[i + 1]; b += d[i + 2]; }
      const n = d.length / 4, k = 0.82; const col = `rgb(${r / n * k | 0}, ${g / n * k | 0}, ${b / n * k | 0})`; spineColorCache.set(src, col); setC(col); } catch {} };
    im.src = src;
  }, [src]);
  return c;
}
function Spine({ entry, onOpen, leaning }) {
  const h = hashStr(entry.title || '');
  const [pa, pb] = PALETTES[h % PALETTES.length];
  const color = useCoverColor(entry.thumbUrl || entry.coverUrl) || pa;
  const height = 196 + (h % 5) * 11; const width = Math.max(34, Math.min(60, 26 + (entry.title || '').length * 1.1));
  return html`<div class="spine-slot"><button class=${'spine' + (leaning ? ' leaning' : '')} style=${{ height, width, backgroundColor: color }} onClick=${() => onOpen(entry)} title=${`${entry.title}${entry.authors?.length ? ' — ' + entry.authors.join(', ') : ''}`}>
    <span class="band"></span><span class="st">${entry.title}</span><span class="sa">${(entry.authors || [])[0] || ''}</span>
    ${entry.percent > 0 && !entry.finished && html`<span class="prog" style=${{ width: `${Math.round(entry.percent * 100)}%` }}></span>`}
  </button></div>`;
}
/** Books as spines on shelves. The newest arrivals lean in, like the Folio mark. */
export function ShelfView({ entries, onOpen, leanNew = true }) {
  return html`<div class="bookshelf">${entries.filter(e => e.kind === 'book').map(e => html`<${Spine} key=${(e.sourceId || '') + e.id} entry=${e} onOpen=${onOpen} leaning=${leanNew && isNew(e)} />`)}</div>`;
}
export function ViewToggle({ value, onChange }) {
  return html`<div class="seg view-toggle" role="group" aria-label="Library view">${[['grid', 'Covers'], ['shelf', 'Shelf']].map(([v, l]) => html`<button class=${value === v ? 'on' : ''} aria-pressed=${value === v} onClick=${() => onChange(v)}>${l}</button>`)}</div>`;
}
