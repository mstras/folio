import { useState, useEffect } from '/vendor/preact-htm.mjs';
import { get } from './api.js';

let sources = null, sourcesP = null; const subs = new Set();
export function loadSources(force) {
  if (!sourcesP || force) sourcesP = get('/api/sources').then(s => { sources = s; subs.forEach(f => f(s)); return s; }).catch(e => { sourcesP = null; throw e; });
  return sourcesP;
}
export function useSources() {
  const [s, set] = useState(sources);
  useEffect(() => { subs.add(set); loadSources().catch(() => set([])); return () => subs.delete(set); }, []);
  return s;
}
