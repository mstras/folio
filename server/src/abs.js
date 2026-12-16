// Audiobookshelf adapter: exposes ABS libraries as Folio feeds (same shape as parsed OPDS) and syncs progress.
import { sourceFetch } from './opds.js';

const base = (s) => s.url.replace(/\/+$/, '');
const json = async (s, p, opts = {}) => (await sourceFetch(s, base(s) + p, opts)).json();

function itemEntry(s, it) {
  const m = it.media || {}; const md = m.metadata || {};
  const acqs = [];
  const hasAudio = (m.numTracks || m.tracks?.length || m.numAudioFiles || m.audioFiles?.length || m.duration) > 0;
  if (m.ebookFormat || m.ebookFile) acqs.push({ href: `${base(s)}/api/items/${it.id}/ebook`, type: m.ebookFormat === 'pdf' ? 'application/pdf' : 'application/epub+zip', format: m.ebookFormat === 'pdf' ? 'pdf' : 'epub' });
  if (hasAudio) acqs.push({ href: `${base(s)}/api/items/${it.id}?expanded=1`, type: 'application/x-abs-audio', format: 'audio' });
  const authors = md.authorName ? [md.authorName] : (md.authors || []).map(a => a.name);
  const series = md.seriesName || md.series?.[0]?.name || '';
  return {
    id: it.id, kind: 'book', title: md.title || it.id, authors, summary: (md.description || '').replace(/<[^>]+>/g, ''),
    categories: md.genres || [], series: series.replace(/\s*#[\d.]+$/, ''), seriesIndex: series.match(/#([\d.]+)$/)?.[1] || String(md.series?.[0]?.sequence || ''),
    updated: it.addedAt ? new Date(it.addedAt).toISOString() : '', cover: `${base(s)}/api/items/${it.id}/cover?width=480`, thumb: `${base(s)}/api/items/${it.id}/cover?width=240`,
    href: '', acquisitions: acqs, format: acqs[0]?.format || '', absId: it.id,
  };
}

/** Feed for an ABS "URL": the server root lists libraries; library URLs list items newest first, paginated. */
export async function absFeed(s, url) {
  const u = new URL(url);
  const m = u.pathname.match(/\/api\/libraries\/([^/]+)\/items$/);
  if (!m) {
    const { libraries } = await json(s, '/api/libraries');
    const entries = (libraries || []).map(l => ({ id: l.id, kind: 'nav', title: l.name, summary: l.mediaType === 'podcast' ? 'Podcasts' : 'Library', href: `${base(s)}/api/libraries/${l.id}/items?sort=addedAt&desc=1&limit=50&page=0&minified=1`, cover: '', thumb: '', acquisitions: [] }));
    const recent = entries[0]?.href || '';
    return { title: 'Audiobookshelf', entries, groups: [], links: { newest: recent, search: '' }, libraries: libraries || [] };
  }
  const page = Number(u.searchParams.get('page') || 0); const limit = Number(u.searchParams.get('limit') || 50);
  const data = await json(s, u.pathname + u.search);
  const entries = (data.results || []).filter(it => it.mediaType !== 'podcast').map(it => itemEntry(s, it));
  const next = (page + 1) * limit < (data.total || 0) ? (u.searchParams.set('page', page + 1), u.href) : '';
  return { title: '', entries, groups: [], links: { next } };
}

export async function absSearch(s, q) {
  const { libraries } = await json(s, '/api/libraries');
  const out = [];
  for (const l of libraries || []) {
    const r = await json(s, `/api/libraries/${l.id}/search?q=${encodeURIComponent(q)}&limit=25`);
    for (const b of r.book || []) out.push(itemEntry(s, b.libraryItem));
  }
  return out;
}

/** Audio tracks of an item: [{ index, duration, startOffset, contentUrl, mimeType }] */
export async function absTracks(s, itemId) {
  const it = await json(s, `/api/items/${itemId}?expanded=1`);
  const tracks = it.media?.tracks?.length ? it.media.tracks : (it.media?.audioFiles || []).map((f, i, all) => ({ index: i, duration: f.duration, startOffset: all.slice(0, i).reduce((n, x) => n + (x.duration || 0), 0), contentUrl: `/api/items/${itemId}/file/${f.ino}`, mimeType: f.mimeType }));
  return tracks.map((t, i) => ({ index: i, duration: t.duration || 0, startOffset: t.startOffset || 0, contentUrl: t.contentUrl, mimeType: t.mimeType || 'audio/mpeg' }));
}

export async function absGetProgress(s, itemId) {
  try { return await json(s, `/api/me/progress/${itemId}`); } catch { return null; }
}
export async function absSetProgress(s, itemId, { currentTime, duration, progress, isFinished }) {
  await sourceFetch(s, `${base(s)}/api/me/progress/${itemId}`, { method: 'PATCH', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ currentTime, duration, progress, isFinished }) });
}
export const absStreamUrl = (s, contentUrl) => base(s) + contentUrl;
