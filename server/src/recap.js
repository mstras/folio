import crypto from 'node:crypto';
import { db, getSettings } from './db.js';
import { complete } from './llm.js';
import { bookUnits } from './booktext.js';

const CHUNK = 14000;        // chars per summarised chunk
const DIRECT_LIMIT = 40000; // below this much read text, send it whole
const RECENT = 15000;       // most recent text passed verbatim
const jobs = new Map();

const hash = (s) => crypto.createHash('sha1').update(s).digest('hex');
const getCache = db.prepare('SELECT summary FROM recap_cache WHERE key = ?');
const putCache = db.prepare('INSERT OR REPLACE INTO recap_cache(key, summary, created_at) VALUES (?,?,?)');

const SYSTEM = `You help a reader who is partway through a book.
Rules:
- Use ONLY the text you are given. Never use outside knowledge of this book, its sequels, adaptations or reviews.
- Never reveal or hint at anything that happens after the point where the provided text ends. No foreshadowing, no speculation.
- Write warmly and clearly, in present tense.`;

async function summarizeChunk(book, text, n, total) {
  const key = 'c:' + hash(text);
  const hit = getCache.get(key); if (hit) return hit.summary;
  const out = await complete(SYSTEM, `Book: "${book.title}"${book.authors ? ' by ' + book.authors : ''}.
This is part ${n} of ${total} of what the reader has read so far. Summarise it in 120-200 words: key events in order, characters introduced (with who they are), relationships, and any important objects, places or mysteries. Plain prose, no headings.

TEXT:
${text}`, { maxTokens: 500 });
  putCache.run(key, out, Date.now());
  return out;
}

async function condense(book, summaries) {
  const text = summaries.join('\n\n');
  const key = 'm:' + hash(text);
  const hit = getCache.get(key); if (hit) return hit.summary;
  const out = await complete(SYSTEM, `Book: "${book.title}". Merge these consecutive section summaries into one summary of 250-400 words, keeping the chronology, main characters and unresolved threads.\n\n${text}`, { maxTokens: 800 });
  putCache.run(key, out, Date.now());
  return out;
}

async function pool(items, limit, fn) {
  const out = new Array(items.length); let i = 0;
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, async () => { while (i < items.length) { const k = i++; out[k] = await fn(items[k], k); } }));
  return out;
}

function cutAtFraction(text, fraction) {
  if (fraction >= 0.999) return text;
  let end = Math.floor(text.length * Math.max(0, fraction));
  const stop = text.slice(end, end + 300).search(/[.!?…”"]\s/);
  if (stop >= 0) end += stop + 1;
  return text.slice(0, end);
}

function chunkUnits(units) {
  const chunks = []; let cur = '';
  for (const u of units) {
    const block = (u.title ? `[${u.title}]\n` : '') + u.text;
    if (!u.text.trim()) continue;
    if (block.length > CHUNK) {
      if (cur) { chunks.push(cur); cur = ''; }
      for (let i = 0; i < block.length; i += CHUNK) chunks.push(block.slice(i, i + CHUNK));
      continue;
    }
    if (cur.length + block.length > CHUNK && cur) { chunks.push(cur); cur = ''; }
    cur += (cur ? '\n\n' : '') + block;
  }
  if (cur) chunks.push(cur);
  return chunks;
}

/**
 * Everything the reader has read, ready for a prompt: either the whole text (short reads)
 * or cached chunk summaries plus the most recent passage verbatim.
 */
async function readContext(book, pos, job) {
  const idx = Math.max(0, Number(pos.chapterIndex) || 0);
  const frac = Math.min(1, Math.max(0, Number(pos.chapterFraction ?? 1)));
  const units = await bookUnits(book.file_path, book.format);
  const before = units.slice(0, idx);
  const current = units[idx] ? { ...units[idx], text: cutAtFraction(units[idx].text, frac) } : null;
  const all = [...before, ...(current ? [current] : [])];
  const totalChars = all.reduce((n, u) => n + u.text.length, 0);
  if (totalChars < 200) throw Object.assign(new Error("You haven't read enough yet."), { status: 422 });
  const where = current?.title ? `The reader stopped in "${current.title}".` : '';
  const head = `Book: "${book.title}"${book.authors ? ' by ' + book.authors : ''}. ${where}`;
  if (totalChars <= DIRECT_LIMIT) {
    job.total = 1;
    return `${head}\nHere is everything the reader has read so far:\n\n${all.map(u => (u.title ? `[${u.title}]\n` : '') + u.text).join('\n\n')}`;
  }
  let recent = current?.text || '';
  let earlier = before;
  if (recent.length > RECENT) { earlier = [...before, { title: current.title, text: recent.slice(0, recent.length - RECENT) }]; recent = recent.slice(-RECENT); }
  if (recent.length < 4000 && before.length) recent = before.at(-1).text.slice(-(6000 - recent.length)) + '\n\n' + recent;
  const chunks = chunkUnits(earlier);
  job.total = chunks.length + 1; job.stage = 'Summarising what you have read…';
  const concurrency = getSettings().ai.provider === 'ollama' ? 1 : 4;
  let summaries = await pool(chunks, concurrency, async (c, k) => { const s = await summarizeChunk(book, c, k + 1, chunks.length); job.done++; return s; });
  while (summaries.join('').length > 24000) {
    job.stage = 'Condensing…';
    const groups = []; for (let i = 0; i < summaries.length; i += 8) groups.push(summaries.slice(i, i + 8));
    summaries = await pool(groups, concurrency, g => condense(book, g));
  }
  return `${head}
Summaries of everything the reader read earlier, in order:
${summaries.map((s, i) => `(${i + 1}) ${s}`).join('\n\n')}

The most recent passage they read, verbatim (the text ends exactly where they stopped):
${recent}`;
}

function runJob(key, work) {
  const id = crypto.randomUUID();
  const hit = getCache.get(key);
  if (hit) { jobs.set(id, { status: 'done', done: 1, total: 1, result: hit.summary, cached: true }); return id; }
  const job = { status: 'running', done: 0, total: 1, stage: 'Reading the book…' };
  jobs.set(id, job);
  setTimeout(() => jobs.delete(id), 30 * 60 * 1000);
  work(job).then(result => { putCache.run(key, result, Date.now()); Object.assign(job, { status: 'done', done: job.total, result }); })
    .catch(e => Object.assign(job, { status: 'error', error: e.message }));
  return id;
}
const posKey = (pos) => `${Math.max(0, Number(pos.chapterIndex) || 0)}:${Math.floor(Math.min(1, Math.max(0, Number(pos.chapterFraction ?? 1))) * 20)}`;

export function startRecap(book, pos) {
  return runJob(`r:${book.id}:${posKey(pos)}`, async (job) => {
    const ctx = await readContext(book, pos, job);
    job.stage = 'Writing your recap…';
    return complete(SYSTEM, `${ctx}

Respond in Markdown with exactly these sections:
## The story so far
(2–4 short paragraphs, most detail on recent events)
## Where you left off
(2–4 sentences describing the exact scene the text ends on)
## Who's who
(bullet list of up to 8 important characters: **Name** — who they are and their situation right now)`, { maxTokens: 1200 });
  });
}

/** Earlier books in the same series that the reader has finished or read past, with their latest character lists. */
function seriesContext(book) {
  if (!book.series) return '';
  const others = db.prepare(`SELECT b.id, b.title, b.series_index FROM books b LEFT JOIN progress p ON p.book_id = b.id
    WHERE b.series = ? AND b.id != ? AND (b.finished_at > 0 OR p.percent >= 0.98)`).all(book.series, book.id);
  const parts = [];
  for (const o of others) {
    const hit = getCache.get(`chlatest:${o.id}`);
    if (hit) parts.push(`From "${o.title}"${o.series_index ? ` (book ${o.series_index})` : ''}:\n${hit.summary}`);
  }
  return parts.length ? `\n\nCharacters the reader already knows from earlier books in the "${book.series}" series (JSON):\n${parts.join('\n\n')}` : '';
}

export function startCharacters(book, pos) {
  return runJob(`ch:${book.id}:${posKey(pos)}`, async (job) => {
    const ctx = await readContext(book, pos, job);
    job.stage = 'Listing the characters…';
    const raw = await complete(SYSTEM, `${ctx}${seriesContext(book)}

List the characters the reader has met so far (up to 25, most important first). Respond with ONLY a JSON array, no Markdown fences:
[{"name": "...", "aka": "other names or titles, or empty", "role": "one short phrase", "description": "1–2 sentences: who they are and where things stand for them now", "fromEarlierBook": true|false}]
Only include what the provided text establishes. Mark fromEarlierBook true for characters known only from earlier books in the series.`, { maxTokens: 1800 });
    const json = (raw.match(/\[[\s\S]*\]/) || [])[0];
    let list; try { list = JSON.parse(json); } catch { throw new Error('The AI returned an unreadable character list. Try again.'); }
    const clean = JSON.stringify(list.filter(c => c && c.name).slice(0, 25).map(c => ({ name: String(c.name), aka: String(c.aka || ''), role: String(c.role || ''), description: String(c.description || ''), fromEarlierBook: !!c.fromEarlierBook })));
    putCache.run(`chlatest:${book.id}`, clean, Date.now());
    return clean;
  });
}

export const getRecapJob = (id) => jobs.get(id);
