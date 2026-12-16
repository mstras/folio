/** Sentence-by-sentence speech with callbacks. Works with any list of { text, range? } items. */
export const speechSupported = () => 'speechSynthesis' in window;
export function voices() { return speechSupported() ? speechSynthesis.getVoices() : []; }

export function splitSentences(text) {
  const out = []; const re = /[^.!?…]+(?:[.!?…]+["'”’)\]]*|$)\s*/g; let m;
  while ((m = re.exec(text))) { if (!m[0]) { re.lastIndex++; continue; } if (m[0].trim()) out.push({ start: m.index, end: m.index + m[0].length, text: m[0] }); }
  return out;
}

/** Map character offsets within an element to a DOM Range. */
export function rangeForOffsets(el, start, end) {
  const doc = el.ownerDocument; const walker = doc.createTreeWalker(el, NodeFilter.SHOW_TEXT);
  const r = doc.createRange(); let pos = 0, n, setStart = false;
  while ((n = walker.nextNode())) {
    const len = n.textContent.length;
    if (!setStart && start <= pos + len) { r.setStart(n, Math.max(0, start - pos)); setStart = true; }
    if (setStart && end <= pos + len) { r.setEnd(n, Math.max(0, end - pos)); return r; }
    pos += len;
  }
  if (setStart && n) r.setEndAfter(el.lastChild || el);
  return setStart ? r : null;
}

const BLOCKS = 'p,h1,h2,h3,h4,h5,h6,li,blockquote,dd,dt,figcaption,td,th,pre,div';
/** Leaf-level text blocks of a document body, in order, starting at a DOM Range (optional). */
export function textBlocks(doc, fromRange) {
  const all = [...doc.body.querySelectorAll(BLOCKS)].filter(el => !el.querySelector(BLOCKS) && el.textContent.trim());
  if (!fromRange) return all;
  const anchor = fromRange.startContainer;
  return all.filter(el => el.contains(anchor) || (el.compareDocumentPosition(anchor) & Node.DOCUMENT_POSITION_PRECEDING));
}

export class Speaker {
  constructor({ onSentence, onEnd, onState }) { this.onSentence = onSentence; this.onEnd = onEnd; this.onState = onState; this.queue = []; this.i = 0; this.playing = false; this.gen = 0; }
  load(items) { this.queue = items; this.i = 0; }
  play(opts = {}) {
    if (!speechSupported()) return;
    this.opts = { ...this.opts, ...opts }; this.playing = true; this.onState?.(true);
    const gen = ++this.gen; speechSynthesis.cancel();
    const next = () => {
      if (gen !== this.gen || !this.playing) return;
      if (this.i >= this.queue.length) { this.onEnd?.(); return; }
      const item = this.queue[this.i];
      const u = new SpeechSynthesisUtterance(item.text);
      const v = voices().find(v => v.voiceURI === this.opts.voice); if (v) u.voice = v;
      u.rate = this.opts.rate || 1;
      u.onstart = () => gen === this.gen && this.onSentence?.(item, this.i);
      u.onend = () => { if (gen !== this.gen) return; this.i++; next(); };
      u.onerror = (e) => { if (gen !== this.gen || e.error === 'interrupted' || e.error === 'canceled') return; this.i++; next(); };
      speechSynthesis.speak(u);
    };
    setTimeout(next, 60);
  }
  pause() { this.playing = false; this.gen++; speechSynthesis.cancel(); this.onState?.(false); }
  stop() { this.pause(); this.queue = []; this.i = 0; }
}
