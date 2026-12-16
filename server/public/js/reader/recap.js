import { html, useState, useEffect } from '/vendor/preact-htm.mjs';
import { get, post } from '../api.js';
import { Icon } from '../icons.js';
import { Sheet, mdToHtml } from '../ui.js';

export function RecapPrompt({ book, onYes, onNo }) {
  useEffect(() => { const t = setTimeout(onNo, 20000); return () => clearTimeout(t); }, []);
  const pct = Math.round(book.progress.percent * 100);
  return html`<div class="recap-prompt" role="dialog">
    <div class="row" style="align-items:flex-start;gap:14px">
      <div class="ic">${Icon.sparkle()}</div>
      <div class="grow">
        <div style="font:600 18px var(--display)">Welcome back</div>
        <div class="muted" style="font-size:14px;margin-top:2px">You're ${pct}% into <i>${book.title}</i>. Want a quick recap of the story so far? It only covers what you've already read.</div>
      </div>
    </div>
    <div class="row" style="justify-content:flex-end;margin-top:14px">
      <button class="btn ghost sm" onClick=${onNo}>Just keep reading</button>
      <button class="btn primary sm" onClick=${onYes}>${Icon.sparkle({ size: 16 })} Catch me up</button>
    </div>
  </div>`;
}

export function RecapSheet({ book, position, onClose }) {
  const [job, setJob] = useState(null); const [err, setErr] = useState('');
  useEffect(() => {
    let dead = false, timer;
    (async () => {
      try {
        const { jobId } = await post(`/api/books/${book.id}/recap`, position || {});
        const poll = async () => {
          if (dead) return;
          const j = await get(`/api/recap/${jobId}`); setJob(j);
          if (j.status === 'running') timer = setTimeout(poll, 1500);
          else if (j.status === 'error') setErr(j.error);
        };
        poll();
      } catch (e) { setErr(e.message); }
    })();
    return () => { dead = true; clearTimeout(timer); };
  }, []);
  return html`<${Sheet} onClose=${onClose} width=${680}>
    <div class="recap-body">
      <div class="eyebrow row" style="gap:6px;color:var(--accent)">${Icon.sparkle({ size: 15 })} Story so far</div>
      <div class="lead">${book.title}</div>
      ${err ? html`<div class="error">${err}</div>`
        : job?.status === 'done' ? html`<div class="md fade-in" dangerouslySetInnerHTML=${{ __html: mdToHtml(job.result) }}></div>`
        : html`<div class="recap-progress"><div class="spin"></div><div>${job?.stage || 'Getting ready…'}</div>
            ${job?.total > 1 && html`<div class="bar" style="width:220px"><i style=${{ width: `${Math.round((job.done / job.total) * 100)}%` }}></i></div><div class="faint" style="font-size:12.5px">Long books take a minute the first time. Summaries are saved for next time.</div>`}</div>`}
      <div class="row" style="justify-content:space-between;margin-top:24px">
        <span class="faint" style="font-size:12.5px">Based only on pages you've read. No spoilers.</span>
        <button class="btn primary" onClick=${onClose}>Continue reading</button>
      </div>
    </div>
  <//>`;
}
