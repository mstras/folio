import { html, useState, useEffect } from '/vendor/preact-htm.mjs';
import { Icon } from '../icons.js';
import { voices, speechSupported } from './tts.js';

export const READER_THEMES = {
  paper: { label: 'Paper', bg: '#fbf8f1', fg: '#24211c', link: '#a5641a' },
  sepia: { label: 'Sepia', bg: '#f2e7d0', fg: '#3f3121', link: '#9a5a12' },
  dusk: { label: 'Dusk', bg: '#2a2a2f', fg: '#dcd6cb', link: '#eaa53c' },
  night: { label: 'Night', bg: '#131313', fg: '#cdc6b8', link: '#eaa53c' },
  oled: { label: 'Black', bg: '#000000', fg: '#b4ad9f', link: '#eaa53c' },
};
export const FONTS = {
  publisher: { label: 'Original', family: '', note: "Book's own" },
  literata: { label: 'Literata', family: "'Literata', Georgia, serif", css: 'literata', note: 'Serif' },
  georgia: { label: 'Georgia', family: "Georgia, 'Times New Roman', serif", note: 'System serif' },
  fraunces: { label: 'Fraunces', family: "'Fraunces', Georgia, serif", css: 'fraunces', note: 'Display serif' },
  inter: { label: 'Inter', family: "'Inter', system-ui, sans-serif", css: 'inter', note: 'Sans' },
  atkinson: { label: 'Atkinson', family: "'Atkinson Hyperlegible', sans-serif", css: 'atkinson-hyperlegible', note: 'Legibility' },
  opendyslexic: { label: 'OpenDyslexic', family: "'OpenDyslexic', sans-serif", css: 'opendyslexic', note: 'Dyslexia-friendly' },
};
export const HL_COLORS = { yellow: '#f2c94c', green: '#6fcf97', blue: '#56ccf2', pink: '#f78fb3' };

export function resolveTheme(t) {
  if (t !== 'auto') return t;
  const h = new Date().getHours();
  const dark = matchMedia('(prefers-color-scheme: dark)').matches || h >= 20 || h < 7;
  return dark ? 'night' : 'paper';
}

export function Panel({ title, side = 'left', onClose, children }) {
  useEffect(() => { const k = (e) => e.key === 'Escape' && onClose(); addEventListener('keydown', k); return () => removeEventListener('keydown', k); }, []);
  return html`<div style="position:absolute;inset:0;z-index:7" onClick=${onClose}></div>
    <aside class=${'r-panel' + (side === 'right' ? ' right' : '')}>
      <header><h3>${title}</h3><button class="icon-btn" onClick=${onClose} aria-label="Close">${Icon.close()}</button></header>
      <div class="body">${children}</div>
    </aside>`;
}

const PRESET_KEYS = ['theme', 'font', 'size', 'sizeLandscape', 'lineHeight', 'margin', 'justify', 'texture', 'publisherStyles'];
export function TypePanel({ p, set, onClose, kind = 'epub' }) {
  const step = (k, d, min, max, dec = 0) => set({ [k]: Math.min(max, Math.max(min, +((p[k] ?? p.size) + d).toFixed(dec))) });
  const savePreset = () => {
    const name = prompt('Name this preset', `Preset ${(p.presets || []).length + 1}`); if (!name) return;
    const vals = Object.fromEntries(PRESET_KEYS.map(k => [k, p[k]]));
    set({ presets: [...(p.presets || []).filter(x => x.name !== name), { name, ...vals }] });
  };
  const canLock = !!(screen.orientation && screen.orientation.lock) && matchMedia('(display-mode: standalone), (display-mode: fullscreen)').matches;
  return html`<${Panel} title="Appearance" side="right" onClose=${onClose}>
    ${kind === 'epub' && html`<div class="opt"><label>Presets</label>
      <div class="row wrap" style="gap:8px">
        ${(p.presets || []).map(pr => html`<span class="chip" style="padding-right:4px"><button onClick=${() => { const { name, ...vals } = pr; set(vals); }}>${pr.name}</button>
          <button class="icon-btn" style="width:22px;height:22px" aria-label=${`Delete preset ${pr.name}`} onClick=${() => set({ presets: p.presets.filter(x => x !== pr) })}>${Icon.close({ size: 13 })}</button></span>`)}
        <button class="chip" onClick=${savePreset}>${Icon.plus({ size: 14 })} Save current</button>
      </div>
      <div class="faint" style="font-size:12px;margin-top:8px">A preset saves theme, font, size, spacing and texture together.</div></div>`}
    <div class="opt"><label>Theme</label>
      <div class="swatches">
        <button class=${'swatch' + (p.theme === 'auto' ? ' on' : '')} title="Automatic" style="background:linear-gradient(135deg,#fbf8f1 50%,#131313 50%);color:#888" onClick=${() => set({ theme: 'auto' })}>A</button>
        ${Object.entries(READER_THEMES).map(([k, t]) => html`<button class=${'swatch' + (p.theme === k ? ' on' : '')} title=${t.label} style=${{ background: t.bg, color: t.fg }} onClick=${() => set({ theme: k })}>Aa</button>`)}
      </div>
      <div class="faint" style="font-size:12px;margin-top:8px">Automatic follows your system, and switches to Night after 8pm.</div>
      <label class="row" style="margin-top:12px;font-size:14px"><input type="checkbox" checked=${p.texture} onChange=${e => set({ texture: e.target.checked })} /> Paper texture</label>
    </div>
    ${kind === 'epub' && html`
      <div class="opt"><label>Font</label><div class="fonts">${Object.entries(FONTS).map(([k, f]) => html`<button class=${p.font === k ? 'on' : ''} style=${{ fontFamily: f.family || 'inherit' }} onClick=${() => set({ font: k })}>${f.label}<small>${f.note}</small></button>`)}</div></div>
      <div class="opt"><label>Text size</label><div class="stepper"><button onClick=${() => step('size', -6, 60, 220)}>A−</button><span>${p.size}%</span><button onClick=${() => step('size', 6, 60, 220)}>A+</button></div>
        <label class="row" style="margin-top:12px;font-size:14px"><input type="checkbox" checked=${p.sizeLandscape != null} onChange=${e => set({ sizeLandscape: e.target.checked ? p.size : null })} /> Different size in landscape</label>
        ${p.sizeLandscape != null && html`<div class="stepper" style="margin-top:10px"><button onClick=${() => step('sizeLandscape', -6, 60, 220)}>A−</button><span>${p.sizeLandscape}% landscape</span><button onClick=${() => step('sizeLandscape', 6, 60, 220)}>A+</button></div>`}
      </div>
      <div class="opt"><label>Line spacing</label><div class="stepper"><button onClick=${() => step('lineHeight', -0.1, 1.1, 2.4, 1)}>−</button><span>${p.lineHeight.toFixed(1)}</span><button onClick=${() => step('lineHeight', 0.1, 1.1, 2.4, 1)}>+</button></div></div>
      <div class="opt"><label>Margins</label><div class="stepper"><button onClick=${() => step('margin', -1, 1, 16)}>−</button><span>${p.margin}</span><button onClick=${() => step('margin', 1, 1, 16)}>+</button></div></div>
      <div class="opt"><label>Layout</label>
        <div class="seg" style="margin-bottom:10px">${[['paginated', 'Pages'], ['scrolled', 'Scroll']].map(([v, l]) => html`<button class=${p.flow === v ? 'on' : ''} onClick=${() => set({ flow: v })}>${l}</button>`)}</div>
        <div class="seg">${[['auto', 'Two pages when wide'], ['none', 'Single page']].map(([v, l]) => html`<button class=${p.spread === v ? 'on' : ''} onClick=${() => set({ spread: v })}>${l}</button>`)}</div>
        <label class="row" style="margin-top:14px;font-size:14px;text-transform:none;letter-spacing:0;color:var(--text);font-weight:500"><input type="checkbox" checked=${p.justify} onChange=${e => set({ justify: e.target.checked })} /> Justify text</label>
        <label class="row" style="margin-top:10px;font-size:14px;text-transform:none;letter-spacing:0;color:var(--text);font-weight:500"><input type="checkbox" checked=${p.publisherStyles} onChange=${e => set({ publisherStyles: e.target.checked })} /> Keep the book's own layout</label>
        <div class="faint" style="font-size:12px;margin:4px 0 0 24px">Keeps headings, indents and drop caps; your spacing still applies.</div>
        <label class="row" style="margin-top:10px;font-size:14px;text-transform:none;letter-spacing:0;color:var(--text);font-weight:500"><input type="checkbox" checked=${p.lineGuide} onChange=${e => set({ lineGuide: e.target.checked })} /> Line guide</label>
      </div>
      <div class="opt"><label>Page turn</label><div class="seg">${[['slide', 'Slide'], ['none', 'None']].map(([v, l]) => html`<button class=${p.pageAnim === v ? 'on' : ''} onClick=${() => set({ pageAnim: v })}>${l}</button>`)}</div></div>`}
    ${canLock && html`<div class="opt"><label>Orientation</label><div class="seg">${[['auto', 'Rotate'], ['portrait', 'Portrait'], ['landscape', 'Landscape']].map(([v, l]) => html`<button class=${p.orientationLock === v ? 'on' : ''} onClick=${() => set({ orientationLock: v })}>${l}</button>`)}</div></div>`}
    ${kind === 'pdf' && html`<div class="opt"><label>Pages</label>
      <label class="row" style="font-size:14px"><input type="checkbox" checked=${p.pdfInvert !== false} onChange=${e => set({ pdfInvert: e.target.checked })} /> Darken pages in dark themes</label>
      <label class="row" style="font-size:14px;margin-top:10px"><input type="checkbox" checked=${p.spread !== 'none'} onChange=${e => set({ spread: e.target.checked ? 'auto' : 'none' })} /> Two pages side by side when wide</label></div>`}
    <div class="opt"><label>Screen</label><label class="row" style="font-size:14px"><input type="checkbox" checked=${p.keepAwake} onChange=${e => set({ keepAwake: e.target.checked })} /> Keep screen awake while reading</label></div>
  <//>`;
}

export function TtsBar({ playing, onToggle, onClose, p, set }) {
  const [vs, setVs] = useState(voices());
  useEffect(() => { if (!speechSupported()) return; const f = () => setVs(voices()); speechSynthesis.addEventListener('voiceschanged', f); return () => speechSynthesis.removeEventListener('voiceschanged', f); }, []);
  const lang = (document.documentElement.lang || navigator.language || 'en').slice(0, 2);
  const list = vs.filter(v => v.lang.startsWith(lang)).sort((a, b) => (b.localService - a.localService) || a.name.localeCompare(b.name));
  if (!speechSupported()) return html`<div class="tts-bar"><span style="padding:0 10px">Read-aloud isn't supported in this browser</span><button class="icon-btn" onClick=${onClose}>${Icon.close()}</button></div>`;
  return html`<div class="tts-bar">
    <button class="play" onClick=${onToggle} aria-label=${playing ? 'Pause' : 'Play'}>${playing ? Icon.pause({ size: 18 }) : Icon.play({ size: 18 })}</button>
    <select value=${p.voice} onChange=${e => set({ voice: e.target.value })} title="Voice"><option value="">Default voice</option>${list.map(v => html`<option value=${v.voiceURI}>${v.name.replace(/^(Microsoft|Google)\s/, '')}</option>`)}</select>
    <select value=${p.rate} onChange=${e => set({ rate: Number(e.target.value) })} title="Speed">${[0.75, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2].map(r => html`<option value=${r}>${r}×</option>`)}</select>
    <button class="icon-btn" onClick=${onClose} aria-label="Stop read-aloud">${Icon.close({ size: 18 })}</button>
  </div>`;
}
