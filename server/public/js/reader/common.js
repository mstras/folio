import { html, useState, useEffect } from '/vendor/preact-htm.mjs';
import { navigate, Cover } from '../ui.js';
import { RecapPrompt, RecapSheet } from './recap.js';

export const exitReader = () => (history.length > 1 && document.referrer.startsWith(location.origin) ? history.back() : navigate('/'));

/** Decides whether to offer the story-so-far when a book opens. */
export function useRecapFlow(book, ready, getPosition) {
  const [mode, setMode] = useState(null); // 'prompt' | 'sheet' | null
  useEffect(() => {
    if (!ready || !book) return;
    const forced = new URLSearchParams(location.search).get('recap') === '1';
    if (forced) { history.replaceState({}, '', location.pathname); setMode('sheet'); return; }
    if (!book.recapOffer) return;
    setMode(book.recapMode === 'auto' ? 'sheet' : 'prompt');
  }, [ready]);
  const ui = mode === 'prompt' ? html`<${RecapPrompt} book=${book} onYes=${() => setMode('sheet')} onNo=${() => setMode(null)} />`
    : mode === 'sheet' ? html`<${RecapSheet} book=${book} position=${getPosition()} onClose=${() => setMode(null)} />` : null;
  return { ui, open: () => setMode('sheet') };
}

export async function fetchBookFile(book, onProgress) {
  const res = await fetch(`/api/books/${book.id}/file`, { credentials: 'same-origin' });
  if (!res.ok) { let m = `Couldn't download the book (${res.status})`; try { m = (await res.json()).error || m; } catch {} throw new Error(m); }
  const total = Number(res.headers.get('content-length')) || 0;
  if (!res.body || !total || !onProgress) return res.arrayBuffer();
  const reader = res.body.getReader(); const chunks = []; let got = 0;
  for (;;) { const { done, value } = await reader.read(); if (done) break; chunks.push(value); got += value.length; onProgress(got / total); }
  const out = new Uint8Array(got); let o = 0; for (const c of chunks) { out.set(c, o); o += c.length; }
  return out.buffer;
}

export function Loading({ book, text, error }) {
  return html`<div class="r-loading"><div class="inner">
    ${book && html`<${Cover} src=${book.coverUrl} title=${book.title} author=${book.authors} />`}
    ${error ? html`<div class="error" style="max-width:420px">${error}</div><button class="btn" onClick=${exitReader}>Back</button>` : html`<div class="spin"></div><div>${text || 'Opening…'}</div>`}
  </div></div>`;
}

