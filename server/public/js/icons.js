import { html } from '/vendor/preact-htm.mjs';
const I = (d, s = 20) => ({ size = s, ...p } = {}) => html`<svg width=${size} height=${size} viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" ...${p}>${d}</svg>`;
export const Icon = {
  logo: ({ size = 24 } = {}) => html`<svg class="brand-mark" width=${size} height=${size} viewBox="60.6 37.9 470 470" aria-hidden="true">
    <rect x="96" y="150" width="70" height="262" rx="14" fill="var(--brand-deep)"/><rect x="186" y="110" width="70" height="302" rx="14" fill="var(--brand-mid)"/>
    <rect x="276" y="176" width="70" height="236" rx="14" fill="var(--brand-main)"/><rect x="366" y="118" width="70" height="300" rx="14" fill="var(--brand-main)" transform="rotate(14 436 412)"/>
    <rect x="84" y="424" width="360" height="12" rx="6" fill="var(--brand-deep)"/></svg>`,
  home: I(html`<path d="M3 10.5 12 3l9 7.5V20a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"/>`),
  library: I(html`<rect x="3" y="4" width="4" height="16" rx="1"/><rect x="9" y="4" width="4" height="16" rx="1"/><path d="m15.5 5.2 3.8-1 3.2 15.5-3.8.9z"/>`),
  stats: I(html`<path d="M4 20V10M10 20V4M16 20v-7M22 20H2"/>`),
  settings: I(html`<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 0 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 0 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 0 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 0 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>`),
  search: I(html`<circle cx="11" cy="11" r="7"/><path d="m20 20-3.5-3.5"/>`, 18),
  flame: I(html`<path d="M12 22c4 0 7-2.7 7-6.8 0-3.2-2-5.6-3.6-7.3.1 2-1 3.4-2.4 3.4C11 11.3 12.5 6 9.5 2 9.6 6.5 5 8.8 5 15.2 5 19.3 8 22 12 22z"/>`, 16),
  close: I(html`<path d="M18 6 6 18M6 6l12 12"/>`),
  back: I(html`<path d="M15 18l-6-6 6-6"/>`),
  left: I(html`<path d="M15 18l-6-6 6-6"/>`), right: I(html`<path d="m9 18 6-6-6-6"/>`),
  play: I(html`<path d="M7 4.5v15l12.5-7.5z" fill="currentColor"/>`), pause: I(html`<rect x="6" y="4.5" width="4" height="15" rx="1" fill="currentColor"/><rect x="14" y="4.5" width="4" height="15" rx="1" fill="currentColor"/>`),
  toc: I(html`<path d="M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01"/>`),
  type: I(html`<path d="M4 7V5h16v2M9 19h6M12 5v14"/>`),
  speaker: I(html`<path d="M11 5 6 9H2v6h4l5 4zM15.5 8.5a5 5 0 0 1 0 7M19 5a10 10 0 0 1 0 14"/>`),
  bookmark: I(html`<path d="M19 21l-7-5-7 5V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2z"/>`),
  sparkle: I(html`<path d="M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9zM19 16l.8 2.2L22 19l-2.2.8L19 22l-.8-2.2L16 19l2.2-.8z"/>`),
  check: I(html`<path d="M20 6 9 17l-5-5"/>`, 14),
  refresh: I(html`<path d="M21 12a9 9 0 1 1-2.6-6.4M21 4v5h-5"/>`, 18),
  folder: I(html`<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>`),
  user: I(html`<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0 1 16 0"/>`),
  tag: I(html`<path d="M20.6 13.4 13.4 20.6a2 2 0 0 1-2.8 0L3 13V3h10l7.6 7.6a2 2 0 0 1 0 2.8z"/><circle cx="8" cy="8" r="1.5"/>`),
  layers: I(html`<path d="m12 2 10 5-10 5L2 7zM2 17l10 5 10-5M2 12l10 5 10-5"/>`),
  clock: I(html`<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>`),
  star: I(html`<path d="m12 2 3.1 6.3 6.9 1-5 4.9 1.2 6.8L12 17.8 5.8 21l1.2-6.8-5-4.9 6.9-1z"/>`),
  download: I(html`<path d="M12 3v12m0 0-5-5m5 5 5-5M4 21h16"/>`, 18),
  trash: I(html`<path d="M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13"/>`, 18),
  rewind: I(html`<path d="M11 19 2 12l9-7zM22 19l-9-7 9-7z"/>`), forward: I(html`<path d="m13 19 9-7-9-7zM2 19l9-7-9-7z"/>`),
  moon: I(html`<path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"/>`, 18),
  sun: I(html`<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>`, 18),
  highlight: I(html`<path d="m9 11-6 6v3h9l3-3M22 12l-4.6 4.6a2 2 0 0 1-2.8 0l-5.2-5.2a2 2 0 0 1 0-2.8L14 4"/>`),
  plus: I(html`<path d="M12 5v14M5 12h14"/>`, 18),
  headphones: I(html`<path d="M3 18v-6a9 9 0 0 1 18 0v6"/><path d="M21 19a2 2 0 0 1-2 2h-1v-6h3zM3 19a2 2 0 0 0 2 2h1v-6H3z"/>`),
};
