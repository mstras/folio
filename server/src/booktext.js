import AdmZip from 'adm-zip';
import path from 'node:path';
import { XMLParser } from 'fast-xml-parser';
import { stripHtml, decodeEntities } from './opds.js';

const xml = new XMLParser({ ignoreAttributes: false, attributeNamePrefix: '@', removeNSPrefix: true, textNodeName: '#text',
  isArray: n => ['item', 'itemref', 'navPoint', 'li', 'rootfile'].includes(n) });
const arr = v => (v == null ? [] : Array.isArray(v) ? v : [v]);
const cache = new Map(); // file path -> units

/**
 * Returns the readable units of a book in reading order.
 * EPUB: one unit per spine item ({ title, text }); PDF: one unit per page.
 */
export async function bookUnits(filePath, format) {
  if (cache.has(filePath)) return cache.get(filePath);
  const units = format === 'pdf' ? await pdfUnits(filePath) : epubUnits(filePath);
  cache.set(filePath, units);
  if (cache.size > 20) cache.delete(cache.keys().next().value);
  return units;
}

function epubUnits(filePath) {
  const zip = new AdmZip(filePath);
  const read = (p) => { const e = zip.getEntry(p) || zip.getEntries().find(x => x.entryName.toLowerCase() === p.toLowerCase()); return e ? e.getData().toString('utf8') : ''; };
  const container = xml.parse(read('META-INF/container.xml'));
  const opfPath = arr(container.container?.rootfiles?.rootfile)[0]?.['@full-path'];
  if (!opfPath) throw new Error('Invalid EPUB (no OPF)');
  const opfDir = path.posix.dirname(opfPath);
  const opf = xml.parse(read(opfPath)).package;
  const manifest = new Map(arr(opf.manifest?.item).map(i => [i['@id'], { href: decodeURIComponent(i['@href']), type: i['@media-type'], props: i['@properties'] || '' }]));
  const join = (p) => (opfDir === '.' ? p : path.posix.join(opfDir, p));

  // Titles from nav (EPUB3) or NCX (EPUB2)
  const titles = new Map();
  const navItem = [...manifest.values()].find(i => i.props.includes('nav'));
  if (navItem) {
    const html = read(join(navItem.href));
    const navDir = path.posix.dirname(join(navItem.href));
    for (const m of html.matchAll(/<a[^>]+href="([^"#]+)[^"]*"[^>]*>([\s\S]*?)<\/a>/gi)) {
      const p = path.posix.normalize(path.posix.join(navDir, decodeURIComponent(m[1])));
      if (!titles.has(p)) titles.set(p, stripHtml(m[2]));
    }
  }
  const ncxId = opf.spine?.['@toc'];
  if (!titles.size && ncxId && manifest.get(ncxId)) {
    const ncxPath = join(manifest.get(ncxId).href);
    const ncxDir = path.posix.dirname(ncxPath);
    const walk = (pts) => { for (const p of arr(pts)) { const src = p.content?.['@src']; const label = p.navLabel?.text; if (src) { const k = path.posix.normalize(path.posix.join(ncxDir, decodeURIComponent(src.split('#')[0]))); if (!titles.has(k)) titles.set(k, decodeEntities(String(label?.['#text'] ?? label ?? ''))); } walk(p.navPoint); } };
    walk(xml.parse(read(ncxPath)).ncx?.navMap?.navPoint);
  }

  let lastTitle = '';
  return arr(opf.spine?.itemref).map((ref, index) => {
    const item = manifest.get(ref['@idref']);
    if (!item) return { index, title: lastTitle, text: '' };
    const full = path.posix.normalize(join(item.href));
    const html = read(full);
    const body = (html.match(/<body[^>]*>([\s\S]*)<\/body>/i) || [, html])[1];
    const title = titles.get(full) || (body.match(/<h[1-3][^>]*>([\s\S]*?)<\/h[1-3]>/i)?.[1] ? stripHtml(body.match(/<h[1-3][^>]*>([\s\S]*?)<\/h[1-3]>/i)[1]) : '') || lastTitle;
    lastTitle = title;
    return { index, href: item.href, title, text: stripHtml(body) };
  });
}

async function pdfUnits(filePath) {
  const pdfjs = await import('pdfjs-dist/legacy/build/pdf.mjs');
  const fs = await import('node:fs');
  const { createRequire } = await import('node:module');
  const fontDir = path.join(path.dirname(createRequire(import.meta.url).resolve('pdfjs-dist/package.json')), 'standard_fonts') + '/';
  const doc = await pdfjs.getDocument({ data: new Uint8Array(fs.readFileSync(filePath)), disableFontFace: true, useSystemFonts: false, isEvalSupported: false, standardFontDataUrl: fontDir }).promise;
  const units = [];
  for (let i = 1; i <= doc.numPages; i++) {
    const page = await doc.getPage(i);
    const tc = await page.getTextContent();
    units.push({ index: i - 1, title: `Page ${i}`, text: tc.items.map(t => t.str + (t.hasEOL ? '\n' : ' ')).join('').replace(/[ \t]+/g, ' ').trim() });
  }
  await doc.destroy();
  return units;
}
