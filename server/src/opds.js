import { XMLParser } from 'fast-xml-parser';
import crypto from 'node:crypto';

const parser = new XMLParser({
  ignoreAttributes: false,
  attributeNamePrefix: '@',
  removeNSPrefix: true,
  textNodeName: '#text',
  isArray: (name) => ['entry', 'link', 'author', 'category', 'Url', 'creator'].includes(name),
});

const arr = (v) => (v == null ? [] : Array.isArray(v) ? v : [v]);
const txt = (v) => {
  if (v == null) return '';
  if (typeof v === 'string' || typeof v === 'number') return String(v);
  if (Array.isArray(v)) return txt(v[0]);
  return v['#text'] != null ? String(v['#text']) : '';
};
export const stripHtml = (s) => decodeEntities(String(s || '')
  .replace(/<(script|style)[\s\S]*?<\/\1>/gi, '')
  .replace(/<br\s*\/?>/gi, '\n').replace(/<\/(p|div|li|h\d)>/gi, '\n')
  .replace(/<[^>]+>/g, '')).replace(/[ \t]+/g, ' ').replace(/\n\s*\n\s*/g, '\n\n').trim();
export function decodeEntities(s) {
  return s.replace(/&(#x?[0-9a-f]+|[a-z]+);/gi, (m, e) => {
    if (e[0] === '#') { const n = e[1].toLowerCase() === 'x' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10); return Number.isFinite(n) ? String.fromCodePoint(n) : m; }
    return ({ amp: '&', lt: '<', gt: '>', quot: '"', apos: "'", nbsp: ' ', rsquo: '’', lsquo: '‘', rdquo: '”', ldquo: '“', mdash: '—', ndash: '–', hellip: '…' })[e.toLowerCase()] ?? m;
  });
}

export function authHeaders(source) {
  const h = { 'User-Agent': 'Folio/1.0 (+OPDS reader)', Accept: 'application/atom+xml, application/opds+json, application/xml;q=0.9, */*;q=0.8' };
  if (source.type === 'audiobookshelf') { h.Authorization = `Bearer ${source.password || ''}`; h.Accept = 'application/json, */*'; return h; }
  if (source.username) h.Authorization = 'Basic ' + Buffer.from(`${source.username}:${source.password || ''}`).toString('base64');
  else if (source.password && source.type === 'komga') h['X-API-Key'] = source.password;
  return h;
}

/** Only allow requests to the same host as the configured source URL (prevents using Folio as an open proxy). */
export function assertSameOrigin(source, url) {
  const a = new URL(source.url), b = new URL(url);
  if (a.host !== b.host) throw Object.assign(new Error('URL is outside this library'), { status: 400 });
}

export async function sourceFetch(source, url, opts = {}) {
  assertSameOrigin(source, url);
  const ctrl = new AbortController();
  const t = setTimeout(() => ctrl.abort(), opts.timeout || 20000);
  try {
    const res = await fetch(url, { method: opts.method || 'GET', body: opts.body, headers: { ...authHeaders(source), ...(opts.headers || {}) }, signal: ctrl.signal, redirect: 'follow' });
    if (opts.raw) return res;
    if (!res.ok) throw Object.assign(new Error(res.status === 401 || res.status === 403 ? `${new URL(url).host} rejected the library's username, password or API key` : `${res.status} ${res.statusText} from ${new URL(url).host}`), { status: 502 });
    return res;
  } catch (e) {
    if (e.name === 'AbortError') throw Object.assign(new Error('The library took too long to respond'), { status: 504 });
    throw e;
  } finally { clearTimeout(t); }
}

export const bookId = (sourceId, href) => crypto.createHash('sha1').update(`${sourceId}|${href}`).digest('hex').slice(0, 20);

const FORMAT_PREF = ['epub', 'pdf', 'cbz', 'cbr', 'audio'];
export function formatOf(type = '', href = '') {
  type = type.toLowerCase(); const h = href.toLowerCase().split('?')[0];
  if (type.includes('epub') || h.endsWith('.epub') || h.endsWith('/epub')) return 'epub';
  if (type.includes('pdf') || h.endsWith('.pdf') || h.endsWith('/pdf')) return 'pdf';
  if (type.startsWith('audio/') || /\.(mp3|m4b|m4a|aac|flac|ogg)$/.test(h)) return 'audio';
  if (type.includes('x-abs-audio')) return 'audio';
  if (type.includes('cbr') || type.includes('comicbook-rar') || type.includes('rar') || /\.cbr$/.test(h)) return 'cbr';
  if (type.includes('cbz') || type.includes('comicbook+zip') || type.includes('comic') || type === 'application/zip' || /\.(cbz|zip)$/.test(h)) return 'cbz';
  if (type.includes('mobi') || type.includes('kindle') || /\.(mobi|azw3?)$/.test(h)) return 'mobi';
  return '';
}
export function bestAcquisition(acqs) {
  const scored = acqs.map(a => ({ ...a, format: formatOf(a.type, a.href) }))
    .filter(a => a.format && a.format !== 'mobi')
    .sort((a, b) => FORMAT_PREF.indexOf(a.format) - FORMAT_PREF.indexOf(b.format));
  return scored[0] || null;
}

function normalizeAtomEntry(e, base) {
  const links = arr(e.link).map(l => ({ rel: l['@rel'] || '', href: l['@href'] ? new URL(l['@href'], base).href : '', type: l['@type'] || '', title: l['@title'] || '' }));
  const acquisitions = links.filter(l => l.rel.includes('opds-spec.org/acquisition') && !l.rel.includes('/borrow') && !l.rel.includes('/buy'));
  const image = links.find(l => l.rel === 'http://opds-spec.org/image' || l.rel === 'http://opds-spec.org/cover' || l.rel === 'x-stanza-cover-image');
  const thumb = links.find(l => l.rel.includes('image/thumbnail') || l.rel === 'x-stanza-cover-image-thumbnail');
  const nav = links.find(l => (l.type.includes('atom+xml') || l.type.includes('opds')) && !l.rel.includes('acquisition') && !l.rel.includes('image') && l.rel !== 'alternate' || l.rel === 'subsection');
  const authors = [...arr(e.author).map(a => txt(a.name)), ...arr(e.creator).map(txt)].filter(Boolean);
  const summary = stripHtml(txt(e.summary) || txt(e.content));
  const cats = arr(e.category).map(c => c['@label'] || c['@term']).filter(Boolean);
  // Calibre-style series in summary or schema
  let series = '', seriesIndex = '';
  const sm = summary.match(/SERIES:\s*([^\n]+?)\s*\[(\d+(?:\.\d+)?)\]/i) || summary.match(/Series:\s*([^\n]+?)\s*#\s*(\d+(?:\.\d+)?)/i);
  if (sm) { series = sm[1]; seriesIndex = sm[2]; }
  const best = bestAcquisition(acquisitions);
  return {
    id: txt(e.id) || nav?.href || best?.href || txt(e.title),
    kind: acquisitions.length ? 'book' : 'nav',
    title: decodeEntities(txt(e.title)) || 'Untitled',
    authors, summary, categories: cats, series, seriesIndex,
    updated: txt(e.updated) || txt(e.published) || txt(e.issued) || '',
    cover: image?.href || thumb?.href || '',
    thumb: thumb?.href || image?.href || '',
    href: nav?.href || '',
    acquisitions: acquisitions.map(a => ({ href: a.href, type: a.type, format: formatOf(a.type, a.href) })),
    format: best?.format || '',
  };
}

function normalizeOpds2(json, base) {
  const abs = (h) => (h ? new URL(h, base).href : '');
  const pub = (p) => {
    const m = p.metadata || {};
    const acqs = (p.links || []).filter(l => (l.rel || '').toString().includes('acquisition')).map(l => ({ href: abs(l.href), type: l.type || '', format: formatOf(l.type, l.href) }));
    const img = (p.images || [])[0];
    const auth = arr(m.author).map(a => typeof a === 'string' ? a : a.name).filter(Boolean);
    return { id: m.identifier || acqs[0]?.href || m.title, kind: 'book', title: m.title || 'Untitled', authors: auth, summary: stripHtml(m.description || ''), categories: arr(m.subject).map(s => s.name || s).filter(Boolean),
      series: m.belongsTo?.series?.[0]?.name || m.belongsTo?.series?.name || '', seriesIndex: String(m.belongsTo?.series?.[0]?.position ?? ''),
      updated: m.modified || m.published || '', cover: abs(img?.href), thumb: abs((p.images || []).at(-1)?.href || img?.href), href: '', acquisitions: acqs, format: bestAcquisition(acqs)?.format || '' };
  };
  const navi = (n) => ({ id: abs(n.href), kind: 'nav', title: n.title || 'Untitled', authors: [], summary: '', href: abs(n.href), cover: '', thumb: '', acquisitions: [], updated: '' });
  const entries = [...(json.navigation || []).map(navi), ...(json.publications || []).map(pub)];
  const groups = (json.groups || []).map(g => ({ title: g.metadata?.title || '', href: abs((g.links || []).find(l => l.rel === 'self')?.href), entries: [...(g.navigation || []).map(navi), ...(g.publications || []).map(pub)] }));
  const L = (rel) => abs((json.links || []).find(l => arr(l.rel).includes(rel))?.href);
  return { title: json.metadata?.title || '', entries, groups, links: { next: L('next'), prev: L('previous'), start: L('start'), search: L('search'), searchTemplated: (json.links || []).find(l => arr(l.rel).includes('search'))?.templated || false } };
}

export function parseFeed(body, base, contentType = '') {
  if (contentType.includes('json') || body.trimStart().startsWith('{')) return normalizeOpds2(JSON.parse(body), base);
  const doc = parser.parse(body);
  const feed = doc.feed;
  if (!feed) throw Object.assign(new Error('Not an OPDS feed (no <feed> element). Check the URL.'), { status: 422 });
  const links = arr(feed.link).map(l => ({ rel: l['@rel'] || '', href: l['@href'] ? new URL(l['@href'], base).href : '', type: l['@type'] || '' }));
  const L = (pred) => links.find(pred)?.href || '';
  return {
    title: decodeEntities(txt(feed.title)),
    entries: arr(feed.entry).map(e => normalizeAtomEntry(e, base)),
    groups: [],
    links: {
      next: L(l => l.rel === 'next'), prev: L(l => l.rel === 'previous' || l.rel === 'prev'), start: L(l => l.rel === 'start'),
      search: L(l => l.rel === 'search' && l.type.includes('atom')) || L(l => l.rel === 'search'),
      searchType: links.find(l => l.rel === 'search')?.type || '',
      newest: L(l => l.rel.includes('sort/new')),
    },
  };
}

export async function fetchFeed(source, url) {
  if (source.type === 'audiobookshelf') return (await import('./abs.js')).absFeed(source, url);
  const res = await sourceFetch(source, url);
  const body = await res.text();
  return parseFeed(body, res.url || url, res.headers.get('content-type') || '');
}

/** Resolve a search URL template for the source. */
export async function resolveSearchTemplate(source, rootFeed) {
  const s = rootFeed.links.search;
  if (!s) return '';
  if (s.includes('{searchTerms}') || s.includes('%7BsearchTerms%7D')) return s.replace('%7BsearchTerms%7D', '{searchTerms}');
  if ((rootFeed.links.searchType || '').includes('opensearch') || !s.includes('{')) {
    try {
      const res = await sourceFetch(source, s);
      const doc = parser.parse(await res.text());
      const urls = arr(doc.OpenSearchDescription?.Url);
      const u = urls.find(u => (u['@type'] || '').includes('atom')) || urls[0];
      if (u?.['@template']) return new URL(u['@template'], res.url).href.replace(/%7B/g, '{').replace(/%7D/g, '}');
    } catch { /* fall through */ }
  }
  return '';
}

const RECENT_PATTERNS = [
  /recently added|latest books|newest books|new books|new releases|recent additions/i,
  /\b(new|newest|latest|recent|recently)\b/i,
];

/** Find the "recently added" feed for a source by inspecting its root catalog. */
export async function discoverRecentUrl(source, root) {
  if (source.recent_url) return source.recent_url;
  if (root.links.newest) return root.links.newest;
  const navs = root.entries.filter(e => e.kind === 'nav' && e.href);
  for (const re of RECENT_PATTERNS) {
    const hit = navs.find(e => re.test(e.title) && !/series/i.test(e.title)) || navs.find(e => re.test(e.title));
    if (hit) return hit.href;
  }
  // Known fallbacks
  const base = new URL(source.url);
  if (source.type === 'komga') return new URL('/opds/v1.2/books/latest', base).href;
  if (source.type === 'calibre-web') return new URL('opds/new', source.url.endsWith('/') ? source.url : source.url.replace(/opds\/?$/, '') + '/').href;
  return '';
}
