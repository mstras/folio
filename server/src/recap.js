import crypto from 'node:crypto';
import { db, getSettings } from './db.js';
import { complete } from './llm.js';
import { bookUnits } from './booktext.js';

const CHUNK = 14000;        // chars per summarised chunk
const DIRECT_LIMIT = 40000; // below this much read text, recap in a single call
const RECENT = 15000;       // most recent text passed verbatim
const jobs = new Map();

const hash = (s) => crypto.createHash('sha1').update(s).digest('hex');
const getCache = db.prepare('SELECT summary FROM recap_cache WHERE key = ?');
const putCache = db.prepare('INSERT OR REPLACE INTO recap_cache(key, summary, created_at) VALUES (?,?,?)');

const SYSTEM = `You help a reader who is returning to a book they are partway through.
Rules:
- Use ONLY the text you are given. Never use outside knowledge of this book, its sequels, adaptations or reviews.
- Never reveal or hint at anything that happens after the point where the provided text ends. No foreshadowing, no speculation.
- Write warmly and clearly, in present tense, like a friend catching someone up.`;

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

export function startRecap(book, pos) {
  const idx = Math.max(0, Number(pos.chapterIndex) || 0);
  const frac = Math.min(1, Math.max(0, Number(pos.chapterFraction ?? 1)));
  const finalKey = `r:${book.id}:${idx}:${Math.floor(frac * 20)}`;
  const hit = getCache.get(finalKey);
  const id = crypto.randomUUID();
  if (hit) { jobs.set(id, { status: 'done', done: 1, total: 1, result: hit.summary, cached: true }); return id; }
  const job = { status: 'running', done: 0, total: 1, stage: 'Reading the book…' };
  jobs.set(id, job);
  setTimeout(() => jobs.delete(id), 30 * 60 * 1000);
  (async () => {
    const units = await bookUnits(book.file_path, book.format);
    const before = units.slice(0, idx);
    const current = units[idx] ? { ...units[idx], text: cutAtFraction(units[idx].text, frac) } : null;
    const all = [...before, ...(current ? [current] : [])];
    const totalChars = all.reduce((n, u) => n + u.text.length, 0);
    if (totalChars < 200) throw Object.assign(new Error("You haven't read enough yet for a recap."), { status: 422 });
    const where = current?.title ? `The reader stopped in "${current.title}".` : '';
    const FORMAT = `Respond in Markdown with exactly these sections:
## The story so far
(2–4 short paragraphs, most detail on recent events)
## Where you left off
(2–4 sentences describing the exact scene the text ends on)
## Who's who
(bullet list of up to 8 important characters: **Name** — who they are and their situation right now)`;

    let prompt;
    if (totalChars <= DIRECT_LIMIT) {
      job.total = 1; job.stage = 'Writing your recap…';
      prompt = `Book: "${book.title}"${book.authors ? ' by ' + book.authors : ''}. ${where}\nHere is everything the reader has read so far:\n\n${all.map(u => (u.title ? `[${u.title}]\n` : '') + u.text).join('\n\n')}\n\n${FORMAT}`;
    } else {
      // Keep the most recent text verbatim; summarise everything earlier in cacheable chunks.
      let recent = current?.text || '';
      let earlierUnits = before;
      if (recent.length > RECENT) { earlierUnits = [...before, { title: current.title, text: recent.slice(0, recent.length - RECENT) }]; recent = recent.slice(-RECENT); }
      if (recent.length < 4000 && before.length) { const prev = before.at(-1); recent = prev.text.slice(-(6000 - recent.length)) + '\n\n' + recent; }
      const chunks = chunkUnits(earlierUnits);
      job.total = chunks.length + 1;
      job.stage = 'Summarising what you have read…';
      const concurrency = getSettings().ai.provider === 'ollama' ? 1 : 4;
      let summaries = await pool(chunks, concurrency, async (c, k) => { const s = await summarizeChunk(book, c, k + 1, chunks.length); job.done++; return s; });
      while (summaries.join('').length > 24000) {
        job.stage = 'Condensing…';
        const groups = []; for (let i = 0; i < summaries.length; i += 8) groups.push(summaries.slice(i, i + 8));
        summaries = await pool(groups, concurrency, g => condense(book, g));
      }
      job.stage = 'Writing your recap…';
      prompt = `Book: "${book.title}"${book.authors ? ' by ' + book.authors : ''}. ${where}
Summaries of everything the reader read earlier, in order:
${summaries.map((s, i) => `(${i + 1}) ${s}`).join('\n\n')}

The most recent passage they read, verbatim (the text ends exactly where they stopped):
${recent}

${FORMAT}`;
    }
    const result = await complete(SYSTEM, prompt, { maxTokens: 1200 });
    putCache.run(finalKey, result, Date.now());
    Object.assign(job, { status: 'done', done: job.total, result });
  })().catch(e => Object.assign(job, { status: 'error', error: e.message }));
  return id;
}

export const getRecapJob = (id) => jobs.get(id);
