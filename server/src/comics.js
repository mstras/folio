import fs from 'node:fs';
import path from 'node:path';
import AdmZip from 'adm-zip';
import { config } from './config.js';

const IMG = /\.(jpe?g|png|webp|gif|avif|bmp)$/i;
const natural = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' });
const extracting = new Map();

/** Extracts a CBZ/CBR's images once into data/pages/<bookId>/ and returns the ordered file list. */
export async function comicPages(book) {
  const dir = path.join(config.dataDir, 'pages', book.id);
  const index = path.join(dir, 'index.json');
  if (fs.existsSync(index)) return JSON.parse(fs.readFileSync(index, 'utf8'));
  if (extracting.has(book.id)) return extracting.get(book.id);
  const p = (async () => {
    fs.mkdirSync(dir, { recursive: true });
    const buf = fs.readFileSync(book.file_path);
    let entries = [];
    const isRar = buf.subarray(0, 4).toString('latin1') === 'Rar!';
    if (isRar) {
      const { createExtractorFromData } = await import('node-unrar-js');
      const wasmBinary = fs.readFileSync(path.join(path.dirname(new URL(import.meta.resolve('node-unrar-js')).pathname), 'js', 'unrar.wasm'));
      const ex = await createExtractorFromData({ data: buf.buffer.slice(buf.byteOffset, buf.byteOffset + buf.byteLength), wasmBinary });
      const { files } = ex.extract();
      for (const f of files) if (!f.fileHeader.flags.directory && IMG.test(f.fileHeader.name) && f.extraction) entries.push({ name: f.fileHeader.name, data: Buffer.from(f.extraction) });
    } else {
      const zip = new AdmZip(buf);
      for (const e of zip.getEntries()) if (!e.isDirectory && IMG.test(e.entryName) && !e.entryName.startsWith('__MACOSX')) entries.push({ name: e.entryName, data: e.getData() });
    }
    entries.sort((a, b) => natural.compare(a.name, b.name));
    if (!entries.length) throw Object.assign(new Error('No pages found in this comic archive'), { status: 422 });
    const pages = entries.map((e, i) => {
      const file = `${String(i).padStart(4, '0')}${path.extname(e.name).toLowerCase()}`;
      fs.writeFileSync(path.join(dir, file), e.data);
      return { index: i, file, name: path.basename(e.name) };
    });
    fs.writeFileSync(index, JSON.stringify(pages));
    return pages;
  })().finally(() => extracting.delete(book.id));
  extracting.set(book.id, p);
  return p;
}

export function comicPagePath(bookId, file) {
  if (!/^\d{4}\.[a-z]+$/.test(file)) throw Object.assign(new Error('Bad page'), { status: 400 });
  return path.join(config.dataDir, 'pages', bookId, file);
}

export function removeComicCache(bookId) { fs.rmSync(path.join(config.dataDir, 'pages', bookId), { recursive: true, force: true }); }
