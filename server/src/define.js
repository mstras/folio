import { complete, aiConfigured } from './llm.js';

const cache = new Map();
/** Dictionary lookup: Free Dictionary API first; falls back to the AI (with the sentence for context) when configured. */
export async function define(word, { lang = 'en', context = '' } = {}) {
  const w = String(word || '').trim().replace(/^[^\p{L}]+|[^\p{L}'-]+$/gu, '').toLowerCase();
  if (!w || w.length > 60) throw Object.assign(new Error('Select a single word or short phrase'), { status: 400 });
  const key = `${lang}:${w}`;
  if (cache.has(key)) return cache.get(key);
  let result = null;
  try {
    const r = await fetch(`https://api.dictionaryapi.dev/api/v2/entries/${encodeURIComponent(lang)}/${encodeURIComponent(w)}`, { signal: AbortSignal.timeout(8000) });
    if (r.ok) {
      const data = await r.json();
      result = {
        word: data[0]?.word || w, source: 'dictionary',
        phonetic: data.find(d => d.phonetic)?.phonetic || data[0]?.phonetics?.find(p => p.text)?.text || '',
        meanings: data.flatMap(d => d.meanings || []).slice(0, 4).map(m => ({ partOfSpeech: m.partOfSpeech, definitions: m.definitions.slice(0, 3).map(d => d.definition) })),
      };
    }
  } catch { /* offline or blocked: try AI */ }
  if (!result && aiConfigured()) {
    const text = await complete('You are a concise dictionary. Answer in plain text, no preamble.',
      `Define "${w}" in at most two short sentences${context ? `, as it is used in this sentence: "${context.slice(0, 400)}"` : ''}. If it is a name of a person or place in fiction, say so briefly.`, { maxTokens: 120 });
    result = { word: w, source: 'ai', phonetic: '', meanings: [{ partOfSpeech: '', definitions: [text] }] };
  }
  if (!result) throw Object.assign(new Error(`No definition found for “${w}”`), { status: 404 });
  cache.set(key, result); if (cache.size > 500) cache.delete(cache.keys().next().value);
  return result;
}
