export class ApiError extends Error { constructor(msg, status) { super(msg); this.status = status; } }

export async function api(path, opts = {}) {
  const init = { method: opts.method || 'GET', headers: {}, credentials: 'same-origin' };
  if (opts.body !== undefined) { init.headers['Content-Type'] = 'application/json'; init.body = JSON.stringify(opts.body); }
  const res = await fetch(path, init);
  if (res.status === 401 && !path.startsWith('/api/login')) { window.dispatchEvent(new CustomEvent('folio:auth')); }
  const ct = res.headers.get('content-type') || '';
  const data = ct.includes('json') ? await res.json() : await res.text();
  if (!res.ok) throw new ApiError(data?.error || `Request failed (${res.status})`, res.status);
  return data;
}
export const get = (p) => api(p);
export const post = (p, body) => api(p, { method: 'POST', body: body ?? {} });
export const put = (p, body) => api(p, { method: 'PUT', body });
export const del = (p) => api(p, { method: 'DELETE' });

export const localDay = (d = new Date()) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;

/** Open a book from an OPDS entry: registers it with the server and returns the book. */
export const openEntry = (entry) => post('/api/books', { sourceId: entry.sourceId, entry });

/** Small store for reader preferences shared across books. */
const PREF_KEY = 'folio.prefs';
const DEFAULT_PREFS = { theme: 'auto', font: 'literata', size: 108, sizeLandscape: null, lineHeight: 1.6, margin: 6, justify: true, flow: 'paginated', spread: 'auto', voice: '', rate: 1, keepAwake: true, appTheme: 'dark',
  texture: false, lineGuide: false, publisherStyles: false, pageAnim: 'slide', orientationLock: 'auto', presets: [], libraryView: 'grid', comicFit: 'page', comicDir: 'ltr' };
export const isLandscape = () => window.innerWidth > window.innerHeight;
export const sizeFor = (p) => (isLandscape() && p.sizeLandscape ? p.sizeLandscape : p.size);
export function prefs() { try { return { ...DEFAULT_PREFS, ...JSON.parse(localStorage.getItem(PREF_KEY) || '{}') }; } catch { return { ...DEFAULT_PREFS }; } }
export function setPrefs(patch) { const p = { ...prefs(), ...patch }; try { localStorage.setItem(PREF_KEY, JSON.stringify(p)); } catch {} window.dispatchEvent(new CustomEvent('folio:prefs', { detail: p })); return p; }
