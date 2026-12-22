import express from 'express';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { config } from './config.js';
import { db, getSettings, setSettings } from './db.js';
import { fetchFeed, sourceFetch, bookId, bestAcquisition, discoverRecentUrl, resolveSearchTemplate, formatOf } from './opds.js';
import { computeStats } from './stats.js';
import { startRecap, startCharacters, getRecapJob } from './recap.js';
import { comicPages, comicPagePath, removeComicCache } from './comics.js';
import { absSearch, absTracks, absGetProgress, absSetProgress, absStreamUrl } from './abs.js';
import { define } from './define.js';
import { aiConfigured } from './llm.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..');
const VERSION = JSON.parse(fs.readFileSync(path.join(ROOT, 'package.json'), 'utf8')).version;
const app = express();
app.disable('x-powered-by');
app.use(express.json({ limit: '2mb' }));

const wrap = (fn) => (req, res) => Promise.resolve(fn(req, res)).catch(e => {
  if (!e.status || e.status >= 500) console.error(req.method, req.path, e.message);
  res.status(e.status || 500).json({ error: e.message });
});
const fail = (status, message) => Object.assign(new Error(message), { status });
const pastTime = (v) => (Number(v) > 0 && Number(v) <= Date.now() ? Number(v) : Date.now());

// ---------- Auth ----------
const TOKEN = crypto.createHmac('sha256', config.secret).update('folio:' + config.password).digest('hex');
const tokenOf = (req) => (req.headers.authorization || '').replace(/^Bearer\s+/i, '') || (req.headers.cookie || '').match(/folio_token=([a-f0-9]+)/)?.[1] || req.query.token || '';
const authed = (req) => !config.password || crypto.timingSafeEqual(Buffer.from(tokenOf(req).padEnd(64, '0').slice(0, 64)), Buffer.from(TOKEN));

app.get('/api/auth', (req, res) => res.json({ required: !!config.password, ok: authed(req), version: VERSION }));
app.post('/api/login', (req, res) => {
  if (!config.password) return res.json({ token: '' });
  const ok = typeof req.body?.password === 'string' && crypto.timingSafeEqual(crypto.createHash('sha256').update(req.body.password).digest(), crypto.createHash('sha256').update(config.password).digest());
  if (!ok) return res.status(401).json({ error: 'Wrong password' });
  res.setHeader('Set-Cookie', `folio_token=${TOKEN}; Path=/; HttpOnly; SameSite=Lax; Max-Age=31536000`);
  res.json({ token: TOKEN });
});
app.post('/api/logout', (req, res) => { res.setHeader('Set-Cookie', 'folio_token=; Path=/; Max-Age=0'); res.json({ ok: true }); });
app.use('/api', (req, res, next) => (authed(req) ? next() : res.status(401).json({ error: 'Sign in required' })));

// ---------- Sources ----------
const publicSource = (s) => ({ id: s.id, name: s.name, type: s.type, url: s.url, username: s.username, hasPassword: !!s.password, recentUrl: s.recent_url, color: s.color, sort: s.sort });
const getSource = (id) => { const s = db.prepare('SELECT * FROM sources WHERE id = ?').get(Number(id)); if (!s) throw fail(404, 'Library not found'); return s; };
const sourceInfo = new Map(); // id -> { root, recentUrl, searchTemplate, at }

async function infoFor(source, force = false) {
  const c = sourceInfo.get(source.id);
  if (c && !force && Date.now() - c.at < 30 * 60 * 1000) return c;
  const root = await fetchFeed(source, source.url);
  const info = { root, recentUrl: await discoverRecentUrl(source, root), searchTemplate: await resolveSearchTemplate(source, root), at: Date.now() };
  sourceInfo.set(source.id, info);
  return info;
}

const imgUrl = (sid, u) => (u ? `/api/img?s=${sid}&u=${encodeURIComponent(u)}` : '');
const knownBooks = () => new Map(db.prepare('SELECT b.id, b.finished_at, b.last_opened, p.percent FROM books b LEFT JOIN progress p ON p.book_id = b.id').all().map(r => [r.id, r]));
function decorate(sid, entries, known = knownBooks()) {
  return entries.map(e => {
    const best = bestAcquisition(e.acquisitions || []);
    const id = best ? bookId(sid, best.href) : undefined;
    const k = id && known.get(id);
    return { ...e, sourceId: sid, bookId: id, coverUrl: imgUrl(sid, e.cover), thumbUrl: imgUrl(sid, e.thumb), percent: k?.percent ?? null, finished: !!k?.finished_at, opened: !!k?.last_opened };
  });
}

app.get('/api/sources', wrap(async (req, res) => {
  const rows = db.prepare('SELECT * FROM sources ORDER BY sort, id').all();
  res.json(await Promise.all(rows.map(async s => {
    let shortcuts = [], error = null;
    try { const info = await infoFor(s); shortcuts = info.root.entries.filter(e => e.kind === 'nav').slice(0, 12).map(e => ({ title: e.title, href: e.href })); }
    catch (e) { error = e.message; }
    return { ...publicSource(s), shortcuts, error };
  })));
}));

function sourceFromBody(b, existing = {}) {
  const url = String(b.url || existing.url || '').trim();
  try { new URL(url); } catch { throw fail(400, 'Enter a full OPDS URL, e.g. https://books.example.com/opds'); }
  return { name: String(b.name || existing.name || 'Library').trim(), type: b.type || existing.type || 'generic', url, username: b.username ?? existing.username ?? '',
    password: b.password === undefined || b.password === '••••••' ? (existing.password || '') : b.password, recent_url: b.recentUrl ?? existing.recent_url ?? '', color: b.color ?? existing.color ?? '' };
}
app.post('/api/sources/test', wrap(async (req, res) => {
  const s = { id: 0, ...sourceFromBody(req.body, req.body.id ? getSource(req.body.id) : {}) };
  const root = await fetchFeed(s, s.url);
  res.json({ ok: true, title: root.title, entries: root.entries.length, recentUrl: await discoverRecentUrl(s, root), search: !!(await resolveSearchTemplate(s, root)) });
}));
app.post('/api/sources', wrap(async (req, res) => {
  const s = sourceFromBody(req.body);
  const r = db.prepare('INSERT INTO sources(name, type, url, username, password, recent_url, color, created_at) VALUES (?,?,?,?,?,?,?,?)').run(s.name, s.type, s.url, s.username, s.password, s.recent_url, s.color, Date.now());
  recentCache = null;
  res.json(publicSource(getSource(r.lastInsertRowid)));
}));
app.put('/api/sources/:id', wrap(async (req, res) => {
  const cur = getSource(req.params.id); const s = sourceFromBody(req.body, cur);
  db.prepare('UPDATE sources SET name=?, type=?, url=?, username=?, password=?, recent_url=?, color=? WHERE id=?').run(s.name, s.type, s.url, s.username, s.password, s.recent_url, s.color, cur.id);
  sourceInfo.delete(cur.id); recentCache = null;
  res.json(publicSource(getSource(cur.id)));
}));
app.delete('/api/sources/:id', wrap(async (req, res) => { db.prepare('DELETE FROM sources WHERE id = ?').run(Number(req.params.id)); sourceInfo.delete(Number(req.params.id)); recentCache = null; res.json({ ok: true }); }));

app.get('/api/sources/:id/feed', wrap(async (req, res) => {
  const s = getSource(req.params.id);
  const url = req.query.url || s.url;
  const feed = url === s.url ? (await infoFor(s, req.query.refresh === '1')).root : await fetchFeed(s, url);
  res.json({ ...feed, url, source: publicSource(s), entries: decorate(s.id, feed.entries), groups: feed.groups.map(g => ({ ...g, entries: decorate(s.id, g.entries) })) });
}));

// ---------- Recently added (aggregated) ----------
let recentCache = null;
async function recentFor(s, limit) {
  const info = await infoFor(s);
  if (s.type === 'audiobookshelf') {
    const feeds = await Promise.all(info.root.entries.filter(e => e.kind === 'nav').map(e => fetchFeed(s, e.href).catch(() => ({ entries: [] }))));
    return decorate(s.id, feeds.flatMap(f => f.entries).sort((a, b) => Date.parse(b.updated || 0) - Date.parse(a.updated || 0)).slice(0, limit)).map((e, i) => ({ ...e, sourceName: s.name, rank: i }));
  }
  if (!info.recentUrl) return [];
  let feed = await fetchFeed(s, info.recentUrl); let entries = feed.entries;
  while (entries.length < limit && feed.links.next) { feed = await fetchFeed(s, feed.links.next); entries = entries.concat(feed.entries); }
  return decorate(s.id, entries.slice(0, limit)).map((e, i) => ({ ...e, sourceName: s.name, rank: i }));
}
app.get('/api/recent', wrap(async (req, res) => {
  const limit = Math.min(Number(req.query.limit) || 30, 100);
  if (!recentCache || Date.now() - recentCache.at > config.recentCacheSeconds * 1000 || req.query.refresh === '1') {
    const sources = db.prepare('SELECT * FROM sources ORDER BY sort, id').all();
    const results = await Promise.allSettled(sources.map(s => recentFor(s, limit)));
    const all = results.flatMap(r => (r.status === 'fulfilled' ? r.value : []));
    // Newest first when dates exist; otherwise interleave by each feed's own order.
    all.sort((a, b) => (Date.parse(b.updated) || 0) - (Date.parse(a.updated) || 0) || a.rank - b.rank);
    recentCache = { at: Date.now(), items: all, errors: results.map((r, i) => (r.status === 'rejected' ? { source: sources[i].name, error: r.reason.message } : null)).filter(Boolean) };
  }
  const known = knownBooks();
  const items = recentCache.items.slice(0, limit).map(e => { const k = e.bookId && known.get(e.bookId); return { ...e, percent: k?.percent ?? null, opened: !!k?.last_opened, finished: !!k?.finished_at }; });
  res.json({ items, errors: recentCache.errors, updatedAt: recentCache.at });
}));

// ---------- Search ----------
app.get('/api/search', wrap(async (req, res) => {
  const q = String(req.query.q || '').trim();
  if (!q) return res.json({ results: [] });
  const sources = req.query.source ? [getSource(req.query.source)] : db.prepare('SELECT * FROM sources ORDER BY sort, id').all();
  const results = await Promise.all(sources.map(async s => {
    try {
      if (s.type === 'audiobookshelf') return { source: publicSource(s), entries: decorate(s.id, await absSearch(s, q)) };
      const info = await infoFor(s);
      if (!info.searchTemplate) return { source: publicSource(s), entries: [], error: 'Search not supported by this library' };
      const feed = await fetchFeed(s, info.searchTemplate.replace('{searchTerms}', encodeURIComponent(q)).replace(/\{[^}]+\?\}/g, ''));
      return { source: publicSource(s), entries: decorate(s.id, feed.entries), next: feed.links.next };
    } catch (e) { return { source: publicSource(s), entries: [], error: e.message }; }
  }));
  res.json({ results });
}));

// ---------- Images ----------
app.get('/api/img', wrap(async (req, res) => {
  const s = getSource(req.query.s); const u = String(req.query.u || '');
  const key = crypto.createHash('sha1').update(s.id + '|' + u).digest('hex');
  const file = path.join(config.dataDir, 'cache/img', key);
  res.setHeader('Cache-Control', 'public, max-age=604800, immutable');
  if (fs.existsSync(file) && fs.existsSync(file + '.type')) { res.type(fs.readFileSync(file + '.type', 'utf8')); return fs.createReadStream(file).pipe(res); }
  const r = await sourceFetch(s, u, { headers: { Accept: 'image/*' } });
  const type = r.headers.get('content-type') || 'image/jpeg';
  if (!type.startsWith('image/')) throw fail(415, 'Not an image');
  const buf = Buffer.from(await r.arrayBuffer());
  fs.writeFileSync(file, buf); fs.writeFileSync(file + '.type', type);
  res.type(type).send(buf);
}));

// ---------- Books ----------
const bookRow = (id) => db.prepare('SELECT b.*, p.locator, p.percent, p.chapter_index, p.chapter_title, p.chapter_fraction, p.updated_at AS progress_at FROM books b LEFT JOIN progress p ON p.book_id = b.id WHERE b.id = ?').get(id);
function publicBook(b) {
  if (!b) return null;
  const settings = getSettings();
  const hoursAway = b.progress_at ? (Date.now() - b.progress_at) / 3600000 : 0;
  const recapOffer = settings.recapMode !== 'off' && !!aiConfigured(settings.ai) && ['epub', 'pdf'].includes(b.format)
    && (b.percent || 0) * 100 >= settings.recapMinPercent && hoursAway >= settings.recapMinBreakHours && !b.finished_at;
  return { id: b.id, sourceId: b.source_id, title: b.title, authors: b.authors, series: b.series, seriesIndex: b.series_index, summary: b.summary, format: b.format,
    coverUrl: imgUrl(b.source_id, b.cover), archived: !!b.archived_at, source: b.abs_id ? 'audiobookshelf' : 'opds', downloaded: !!(b.file_path && fs.existsSync(b.file_path)), fileSize: b.file_size, addedAt: b.added_at, lastOpened: b.last_opened, finishedAt: b.finished_at,
    progress: { locator: b.locator || '', percent: b.percent || 0, chapterIndex: b.chapter_index || 0, chapterTitle: b.chapter_title || '', chapterFraction: b.chapter_fraction || 0, updatedAt: b.progress_at || 0 },
    recapOffer, recapMode: settings.recapMode };
}

app.post('/api/books', wrap(async (req, res) => {
  const { sourceId, entry } = req.body || {};
  const s = getSource(sourceId);
  const best = bestAcquisition(entry?.acquisitions || []);
  if (!best) throw fail(422, 'No readable format (EPUB, PDF, comic or audio) is offered for this book. Convert it in Calibre first.');
  const id = bookId(s.id, best.href);
  const authors = (entry.authors || []).join(', ');
  db.prepare(`INSERT INTO books(id, source_id, title, authors, series, series_index, summary, cover, acq_href, acq_type, format, meta, added_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
    ON CONFLICT(id) DO UPDATE SET title=excluded.title, authors=excluded.authors, summary=excluded.summary, cover=excluded.cover, series=excluded.series, series_index=excluded.series_index`)
    .run(id, s.id, entry.title || 'Untitled', authors, entry.series || '', entry.seriesIndex || '', entry.summary || '', entry.cover || entry.thumb || '', best.href, best.type, best.format, JSON.stringify({ categories: entry.categories || [], updated: entry.updated || '' }), Date.now());
  if (entry.absId) db.prepare('UPDATE books SET abs_id=? WHERE id=?').run(String(entry.absId), id);
  res.json(publicBook(bookRow(id)));
}));

app.get('/api/books', wrap(async (req, res) => {
  const status = req.query.status || 'reading';
  const where = status === 'archived' ? 'b.archived_at > 0'
    : status === 'finished' ? 'b.finished_at > 0 AND b.archived_at = 0'
    : status === 'all' ? 'b.last_opened > 0 AND b.archived_at = 0'
    : 'b.last_opened > 0 AND b.finished_at = 0 AND b.archived_at = 0';
  const rows = db.prepare(`SELECT b.*, p.locator, p.percent, p.chapter_index, p.chapter_title, p.chapter_fraction, p.updated_at AS progress_at FROM books b LEFT JOIN progress p ON p.book_id = b.id WHERE ${where} ORDER BY COALESCE(p.updated_at, b.last_opened) DESC LIMIT 100`).all();
  res.json(rows.map(publicBook));
}));
app.get('/api/books/:id', wrap(async (req, res) => {
  let b = bookRow(req.params.id); if (!b) throw fail(404, 'Book not found');
  if (b.abs_id) {
    // Two-way sync: if Audiobookshelf has newer progress (e.g. from its own apps), adopt it.
    const p = await absGetProgress(getSource(b.source_id), b.abs_id).catch(() => null);
    if (p && p.lastUpdate > (b.progress_at || 0)) {
      const audio = b.format === 'audio';
      const locator = audio ? String(p.currentTime || 0) : (p.ebookLocation || b.locator || '');
      const percent = audio ? (p.progress || 0) : (p.ebookProgress ?? b.percent ?? 0);
      db.prepare(`INSERT INTO progress(book_id, locator, percent, updated_at) VALUES (?,?,?,?) ON CONFLICT(book_id) DO UPDATE SET locator=excluded.locator, percent=excluded.percent, updated_at=excluded.updated_at`).run(b.id, locator, percent, p.lastUpdate);
      if (p.isFinished && !b.finished_at) db.prepare('UPDATE books SET finished_at=? WHERE id=?').run(p.finishedAt || Date.now(), b.id);
      b = bookRow(b.id);
    }
  }
  res.json(publicBook(b));
}));

const downloading = new Map();
async function ensureFile(b) {
  if (b.file_path && fs.existsSync(b.file_path)) return b.file_path;
  if (b.abs_id && b.format === 'audio') throw fail(400, 'Audiobookshelf audio is streamed by track, not downloaded');
  if (downloading.has(b.id)) return downloading.get(b.id);
  const p = (async () => {
    const s = getSource(b.source_id);
    const r = await sourceFetch(s, b.acq_href, { timeout: 600000, headers: { Accept: '*/*' } });
    const type = r.headers.get('content-type') || b.acq_type;
    const fmt = formatOf(type, r.url) || b.format;
    const ext = fmt === 'audio' ? (path.extname(new URL(r.url).pathname) || '.m4b') : '.' + fmt;
    const file = path.join(config.dataDir, 'books', b.id + ext);
    const tmp = file + '.part';
    await fs.promises.writeFile(tmp, Buffer.from(await r.arrayBuffer()));
    await fs.promises.rename(tmp, file);
    db.prepare('UPDATE books SET file_path=?, file_size=?, format=? WHERE id=?').run(file, fs.statSync(file).size, fmt, b.id);
    return file;
  })().finally(() => downloading.delete(b.id));
  downloading.set(b.id, p);
  return p;
}
app.get('/api/books/:id/file', wrap(async (req, res) => {
  const b = bookRow(req.params.id); if (!b) throw fail(404, 'Book not found');
  const file = await ensureFile(b);
  db.prepare('UPDATE books SET last_opened=? WHERE id=?').run(Date.now(), b.id);
  res.setHeader('Cache-Control', 'private, max-age=86400');
  res.sendFile(file, { headers: { 'Content-Type': { '.epub': 'application/epub+zip', '.pdf': 'application/pdf', '.mp3': 'audio/mpeg', '.m4b': 'audio/mp4', '.m4a': 'audio/mp4', '.cbz': 'application/vnd.comicbook+zip', '.cbr': 'application/vnd.comicbook-rar' }[path.extname(file)] || 'application/octet-stream' } });
}));
app.delete('/api/books/:id/file', wrap(async (req, res) => {
  const b = bookRow(req.params.id); if (b?.file_path) fs.rmSync(b.file_path, { force: true });
  removeComicCache(req.params.id);
  db.prepare("UPDATE books SET file_path='' WHERE id=?").run(req.params.id); res.json({ ok: true });
}));
app.delete('/api/books/:id', wrap(async (req, res) => {
  const b = bookRow(req.params.id); if (b?.file_path) fs.rmSync(b.file_path, { force: true });
  db.prepare('DELETE FROM books WHERE id=?').run(req.params.id); res.json({ ok: true });
}));

app.put('/api/books/:id/progress', wrap(async (req, res) => {
  const b = bookRow(req.params.id); if (!b) throw fail(404, 'Book not found');
  const p = req.body || {};
  const percent = Math.min(1, Math.max(0, Number(p.percent) || 0));
  // Clients may pass the original time (e.g. when the iOS app moves on-device data to a server).
  const at = Number(p.updatedAt) > 0 && Number(p.updatedAt) <= Date.now() ? Number(p.updatedAt) : Date.now();
  db.prepare(`INSERT INTO progress(book_id, locator, percent, chapter_index, chapter_title, chapter_fraction, updated_at) VALUES (?,?,?,?,?,?,?)
    ON CONFLICT(book_id) DO UPDATE SET locator=excluded.locator, percent=excluded.percent, chapter_index=excluded.chapter_index, chapter_title=excluded.chapter_title, chapter_fraction=excluded.chapter_fraction, updated_at=excluded.updated_at`)
    .run(b.id, String(p.locator || ''), percent, Number(p.chapterIndex) || 0, String(p.chapterTitle || ''), Number(p.chapterFraction) || 0, at);
  db.prepare('UPDATE books SET last_opened=? WHERE id=?').run(at, b.id);
  if (percent >= 0.995 && !b.finished_at) db.prepare('UPDATE books SET finished_at=? WHERE id=?').run(at, b.id);
  if (b.abs_id) {
    const s = getSource(b.source_id);
    const body = b.format === 'audio'
      ? { currentTime: Number(p.locator) || 0, duration: Number(p.duration) || 0, progress: percent, isFinished: percent >= 0.995 }
      : { ebookLocation: String(p.locator || ''), ebookProgress: percent, isFinished: percent >= 0.995 };
    absSetProgress(s, b.abs_id, body).catch(e => console.warn('ABS progress sync failed:', e.message));
  }
  res.json({ ok: true });
}));
app.post('/api/books/:id/finished', wrap(async (req, res) => {
  db.prepare('UPDATE books SET finished_at=? WHERE id=?').run(req.body?.finished === false ? 0 : pastTime(req.body?.at), req.params.id);
  res.json(publicBook(bookRow(req.params.id)));
}));

// ---------- Archive ----------
app.post('/api/books/:id/archive', wrap(async (req, res) => {
  const b = bookRow(req.params.id); if (!b) throw fail(404, 'Book not found');
  db.prepare('UPDATE books SET archived_at=? WHERE id=?').run(req.body?.archived === false ? 0 : pastTime(req.body?.at), b.id);
  res.json(publicBook(bookRow(b.id)));
}));

// ---------- Comics ----------
app.get('/api/books/:id/pages', wrap(async (req, res) => {
  const b = bookRow(req.params.id); if (!b) throw fail(404, 'Book not found');
  if (!['cbz', 'cbr'].includes(b.format)) throw fail(422, 'Not a comic');
  await ensureFile(b);
  const pages = await comicPages(bookRow(b.id));
  db.prepare('UPDATE books SET last_opened=? WHERE id=?').run(Date.now(), b.id);
  res.json({ count: pages.length, pages: pages.map(p => ({ index: p.index, name: p.name, url: `/api/books/${b.id}/pages/${p.file}` })) });
}));
app.get('/api/books/:id/pages/:file', wrap(async (req, res) => {
  const file = comicPagePath(req.params.id, req.params.file);
  if (!fs.existsSync(file)) throw fail(404, 'Page not found');
  res.sendFile(file, { maxAge: '30d', immutable: true });
}));

// ---------- Audio tracks (single file, or Audiobookshelf multi-track) ----------
app.get('/api/books/:id/tracks', wrap(async (req, res) => {
  const b = bookRow(req.params.id); if (!b) throw fail(404, 'Book not found');
  if (b.format !== 'audio') throw fail(422, 'Not an audiobook');
  if (!b.abs_id) return res.json({ tracks: [{ index: 0, duration: 0, startOffset: 0, url: `/api/books/${b.id}/file` }] });
  const tracks = await absTracks(getSource(b.source_id), b.abs_id);
  res.json({ tracks: tracks.map(t => ({ index: t.index, duration: t.duration, startOffset: t.startOffset, mimeType: t.mimeType, url: `/api/books/${b.id}/tracks/${t.index}` })) });
}));
app.get('/api/books/:id/tracks/:n', wrap(async (req, res) => {
  const b = bookRow(req.params.id); if (!b?.abs_id) throw fail(404, 'Track not found');
  const s = getSource(b.source_id);
  const t = (await absTracks(s, b.abs_id))[Number(req.params.n)]; if (!t) throw fail(404, 'Track not found');
  const upstream = await sourceFetch(s, absStreamUrl(s, t.contentUrl), { raw: true, timeout: 3600000, headers: req.headers.range ? { Range: req.headers.range } : {} });
  res.status(upstream.status);
  for (const h of ['content-type', 'content-length', 'content-range', 'accept-ranges']) { const v = upstream.headers.get(h); if (v) res.setHeader(h, v); }
  if (!upstream.body) return res.end();
  const { Readable } = await import('node:stream');
  Readable.fromWeb(upstream.body).on('error', () => res.destroy()).pipe(res);
}));

// ---------- Dictionary ----------
app.get('/api/define', wrap(async (req, res) => res.json(await define(req.query.word, { lang: String(req.query.lang || 'en').slice(0, 5), context: String(req.query.context || '') }))));

// ---------- Annotations ----------
app.get('/api/books/:id/annotations', wrap(async (req, res) => res.json(db.prepare('SELECT * FROM annotations WHERE book_id=? ORDER BY created_at').all(req.params.id))));
app.post('/api/books/:id/annotations', wrap(async (req, res) => {
  const a = req.body || {}; const id = a.id || crypto.randomUUID();
  db.prepare(`INSERT INTO annotations(id, book_id, kind, locator, text, note, color, chapter_title, created_at) VALUES (?,?,?,?,?,?,?,?,?)
    ON CONFLICT(id) DO UPDATE SET note=excluded.note, color=excluded.color`).run(id, req.params.id, a.kind === 'bookmark' ? 'bookmark' : 'highlight', String(a.locator || ''), String(a.text || ''), String(a.note || ''), a.color || 'yellow', String(a.chapterTitle || ''), pastTime(a.createdAt));
  res.json(db.prepare('SELECT * FROM annotations WHERE id=?').get(id));
}));
app.delete('/api/annotations/:id', wrap(async (req, res) => { db.prepare('DELETE FROM annotations WHERE id=?').run(req.params.id); res.json({ ok: true }); }));
app.get('/api/books/:id/annotations/export', wrap(async (req, res) => {
  const b = bookRow(req.params.id); if (!b) throw fail(404, 'Book not found');
  const rows = db.prepare("SELECT * FROM annotations WHERE book_id=? AND kind='highlight' ORDER BY created_at").all(b.id);
  let md = `# ${b.title}\n${b.authors ? `*${b.authors}*\n` : ''}\n`; let ch = null;
  for (const a of rows) { if (a.chapter_title && a.chapter_title !== ch) { ch = a.chapter_title; md += `\n## ${ch}\n\n`; } md += `> ${a.text.replace(/\n/g, '\n> ')}\n\n${a.note ? a.note + '\n\n' : ''}`; }
  res.setHeader('Content-Disposition', `attachment; filename="${b.title.replace(/[^\w .-]/g, '')} highlights.md"`);
  res.type('text/markdown').send(md);
}));

// ---------- Sessions & stats ----------
app.post('/api/sessions', wrap(async (req, res) => {
  const s = req.body || {};
  if (!s.id || !s.bookId || !/^\d{4}-\d{2}-\d{2}$/.test(s.day || '')) throw fail(400, 'id, bookId and day are required');
  const seconds = Math.min(Math.max(0, Math.round(Number(s.seconds) || 0)), 6 * 3600);
  db.prepare(`INSERT INTO sessions(id, book_id, day, started_at, seconds, pages, percent_start, percent_end, mode) VALUES (?,?,?,?,?,?,?,?,?)
    ON CONFLICT(id) DO UPDATE SET seconds=excluded.seconds, pages=excluded.pages, percent_end=excluded.percent_end`)
    .run(s.id, s.bookId, s.day, Number(s.startedAt) || Date.now(), seconds, Number(s.pages) || 0, Number(s.percentStart) || 0, Number(s.percentEnd) || 0, s.mode === 'listen' ? 'listen' : 'read');
  res.json({ ok: true });
}));
app.get('/api/stats', wrap(async (req, res) => res.json(computeStats(req.query.today))));

// ---------- Story so far ----------
app.post('/api/books/:id/recap', wrap(async (req, res) => {
  const b = bookRow(req.params.id); if (!b) throw fail(404, 'Book not found');
  if (!['epub', 'pdf'].includes(b.format)) throw fail(422, 'Recaps are available for EPUB and PDF books');
  await ensureFile(b);
  const fresh = bookRow(b.id);
  const pos = req.body?.chapterIndex != null ? req.body : { chapterIndex: fresh.chapter_index, chapterFraction: fresh.chapter_fraction };
  res.json({ jobId: startRecap(fresh, pos) });
}));
app.post('/api/books/:id/characters', wrap(async (req, res) => {
  const b = bookRow(req.params.id); if (!b) throw fail(404, 'Book not found');
  if (!['epub', 'pdf'].includes(b.format)) throw fail(422, 'Character lists are available for EPUB and PDF books');
  if (!aiConfigured()) throw fail(412, 'No AI provider configured. Add one in Settings → Story so far.');
  await ensureFile(b);
  const fresh = bookRow(b.id);
  const pos = req.body?.chapterIndex != null ? req.body : { chapterIndex: fresh.chapter_index, chapterFraction: fresh.chapter_fraction };
  res.json({ jobId: startCharacters(fresh, pos) });
}));
app.get('/api/recap/:job', wrap(async (req, res) => { const j = getRecapJob(req.params.job); if (!j) throw fail(404, 'Recap job expired'); res.json(j); }));

// ---------- Settings ----------
const MASK = '••••••';
function publicSettings() {
  const s = getSettings();
  return { ...s, ai: { ...s.ai, geminiKey: s.ai.geminiKey ? MASK : '', openaiKey: s.ai.openaiKey ? MASK : '' }, aiReady: !!aiConfigured(s.ai) };
}
app.get('/api/settings', (req, res) => res.json(publicSettings()));
app.put('/api/settings', wrap(async (req, res) => {
  const cur = getSettings(); const b = req.body || {}; const patch = {};
  for (const k of ['dailyGoalMinutes', 'yearlyGoalBooks', 'recapMinBreakHours', 'recapMinPercent']) if (b[k] != null) patch[k] = Number(b[k]);
  if (['ask', 'auto', 'off'].includes(b.recapMode)) patch.recapMode = b.recapMode;
  if (b.ai) {
    const ai = { ...cur.ai };
    for (const k of ['provider', 'geminiModel', 'ollamaUrl', 'ollamaModel', 'openaiBase', 'openaiModel']) if (typeof b.ai[k] === 'string') ai[k] = b.ai[k].trim();
    for (const k of ['geminiKey', 'openaiKey']) if (typeof b.ai[k] === 'string' && b.ai[k] !== MASK) ai[k] = b.ai[k].trim();
    patch.ai = ai;
  }
  setSettings(patch);
  res.json(publicSettings());
}));

// ---------- Full export (for moving from a Folio server to on-device mode) ----------
app.get('/api/export', wrap(async (req, res) => {
  const sources = db.prepare('SELECT id, name, type, url, username, password, recent_url AS recentUrl, color, sort FROM sources ORDER BY sort, id').all();
  const books = db.prepare(`SELECT b.id, b.source_id AS sourceId, b.title, b.authors, b.series, b.series_index AS seriesIndex, b.summary, b.cover,
    b.acq_href AS acqHref, b.acq_type AS acqType, b.format, b.abs_id AS absId, b.added_at AS addedAt, b.last_opened AS lastOpened,
    b.finished_at AS finishedAt, b.archived_at AS archivedAt,
    p.locator, p.percent, p.chapter_index AS chapterIndex, p.chapter_title AS chapterTitle, p.chapter_fraction AS chapterFraction, p.updated_at AS progressAt
    FROM books b LEFT JOIN progress p ON p.book_id = b.id`).all();
  const sessions = db.prepare('SELECT id, book_id AS bookId, day, started_at AS startedAt, seconds, pages, percent_start AS percentStart, percent_end AS percentEnd, mode FROM sessions').all();
  const annotations = db.prepare('SELECT id, book_id AS bookId, kind, locator, text, note, color, chapter_title AS chapterTitle, created_at AS createdAt FROM annotations').all();
  res.json({ version: 1, sources, books, sessions, annotations, settings: getSettings() });
}));

// ---------- Static web app ----------
const nm = (p) => path.join(ROOT, 'node_modules', p);
const vendor = {
  '/vendor/epub.min.js': nm('epubjs/dist/epub.min.js'),
  '/vendor/jszip.min.js': nm('jszip/dist/jszip.min.js'),
  '/vendor/pdf.min.mjs': nm('pdfjs-dist/build/pdf.min.mjs'),
  '/vendor/pdf.worker.min.mjs': nm('pdfjs-dist/build/pdf.worker.min.mjs'),
  '/vendor/preact-htm.mjs': nm('htm/preact/standalone.mjs'),
};
for (const [route, file] of Object.entries(vendor)) app.get(route, (req, res) => res.sendFile(file, { maxAge: '7d', headers: { 'Content-Type': 'text/javascript' } }));
for (const f of ['fraunces', 'inter', 'literata', 'atkinson-hyperlegible', 'opendyslexic']) app.use(`/fonts/${f}`, express.static(nm(`@fontsource/${f}`), { maxAge: '30d' }));
app.use(express.static(path.join(ROOT, 'public'), { maxAge: 0, etag: true }));
app.get(/^\/(?!api\/).*/, (req, res) => res.sendFile(path.join(ROOT, 'public', 'index.html')));

app.listen(config.port, () => console.log(`Folio ${VERSION} listening on :${config.port} (data: ${config.dataDir}, auth: ${config.password ? 'on' : 'off'}, ai: ${getSettings().ai.provider || 'none'})`));
