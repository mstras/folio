import { getSettings } from './db.js';

export function aiConfigured(ai = getSettings().ai) {
  return (ai.provider === 'gemini' && ai.geminiKey) || (ai.provider === 'ollama' && ai.ollamaUrl) || (ai.provider === 'openai' && ai.openaiKey && ai.openaiBase);
}

export async function complete(system, user, { maxTokens = 1200 } = {}) {
  const ai = getSettings().ai;
  if (!aiConfigured(ai)) throw Object.assign(new Error('No AI provider configured. Add one in Settings → Story so far.'), { status: 412 });
  const ctrl = new AbortController();
  const t = setTimeout(() => ctrl.abort(), 300000);
  try {
    if (ai.provider === 'gemini') {
      // Recaps don't need extended reasoning, and Gemini bills thinking tokens as output.
      // Gemini 3 uses thinkingLevel; older models use thinkingBudget. If a model rejects it, retry without.
      const thinking = /gemini-[3-9]/.test(ai.geminiModel) ? { thinkingLevel: 'low' } : /2\.5-flash/.test(ai.geminiModel) ? { thinkingBudget: 0 } : null;
      const call = async (withThinking) => {
        const url = `https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(ai.geminiModel)}:generateContent`;
        const r = await fetch(url, { method: 'POST', signal: ctrl.signal, headers: { 'Content-Type': 'application/json', 'x-goog-api-key': ai.geminiKey },
          body: JSON.stringify({ systemInstruction: { parts: [{ text: system }] }, contents: [{ role: 'user', parts: [{ text: user }] }],
            generationConfig: { temperature: 0.4, maxOutputTokens: maxTokens * 4, ...(withThinking && thinking ? { thinkingConfig: thinking } : {}) } }) });
        return { r, j: await r.json() };
      };
      let { r, j } = await call(true);
      if (r.status === 400 && thinking && /think/i.test(j.error?.message || '')) ({ r, j } = await call(false));
      if (!r.ok) throw new Error(j.error?.message || `Gemini error ${r.status}`);
      return (j.candidates?.[0]?.content?.parts || []).filter(p => !p.thought).map(p => p.text || '').join('').trim();
    }
    if (ai.provider === 'ollama') {
      const r = await fetch(ai.ollamaUrl.replace(/\/$/, '') + '/api/chat', { method: 'POST', signal: ctrl.signal, headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ model: ai.ollamaModel, stream: false, options: { temperature: 0.4, num_ctx: 16384 }, messages: [{ role: 'system', content: system }, { role: 'user', content: user }] }) });
      const j = await r.json();
      if (!r.ok) throw new Error(j.error || `Ollama error ${r.status}`);
      return (j.message?.content || '').replace(/<think>[\s\S]*?<\/think>/g, '').trim();
    }
    const r = await fetch(ai.openaiBase.replace(/\/$/, '') + '/chat/completions', { method: 'POST', signal: ctrl.signal, headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${ai.openaiKey}` },
      body: JSON.stringify({ model: ai.openaiModel, temperature: 0.4, max_tokens: maxTokens, messages: [{ role: 'system', content: system }, { role: 'user', content: user }] }) });
    const j = await r.json();
    if (!r.ok) throw new Error(j.error?.message || `AI error ${r.status}`);
    return (j.choices?.[0]?.message?.content || '').trim();
  } catch (e) {
    if (e.name === 'AbortError') throw new Error('The AI provider timed out');
    throw e;
  } finally { clearTimeout(t); }
}
