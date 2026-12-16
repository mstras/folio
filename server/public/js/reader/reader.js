import { html, useState, useEffect } from '/vendor/preact-htm.mjs';
import { get } from '../api.js';
import { EpubReader } from './epub.js';
import { PdfReader } from './pdf.js';
import { AudioPlayer } from './audio.js';
import { ComicReader } from './comic.js';
import { Loading } from './common.js';

export function Reader({ bookId }) {
  const [book, setBook] = useState(null); const [err, setErr] = useState('');
  useEffect(() => { get(`/api/books/${bookId}`).then(setBook).catch(e => setErr(e.message)); }, [bookId]);
  useEffect(() => { document.body.style.overflow = 'hidden'; return () => { document.body.style.overflow = ''; }; }, []);
  if (err || !book) return html`<div class="reader" data-rt="night"><${Loading} error=${err} /></div>`;
  if (book.format === 'pdf') return html`<${PdfReader} book=${book} />`;
  if (book.format === 'audio') return html`<${AudioPlayer} book=${book} />`;
  if (book.format === 'epub') return html`<${EpubReader} book=${book} />`;
  if (book.format === 'cbz' || book.format === 'cbr') return html`<${ComicReader} book=${book} />`;
  return html`<div class="reader" data-rt="night"><${Loading} book=${book} error=${`Folio can't open ${book.format || 'this'} files yet.`} /></div>`;
}
