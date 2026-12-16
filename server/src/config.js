import path from 'node:path';
import fs from 'node:fs';
import crypto from 'node:crypto';

const DATA_DIR = path.resolve(process.env.DATA_DIR || './data');
for (const d of ['', 'books', 'cache/img']) fs.mkdirSync(path.join(DATA_DIR, d), { recursive: true });

// Persist a random secret so login tokens survive restarts.
const secretFile = path.join(DATA_DIR, '.secret');
if (!fs.existsSync(secretFile)) fs.writeFileSync(secretFile, crypto.randomBytes(32).toString('hex'));

export const config = {
  port: Number(process.env.PORT || 8080),
  dataDir: DATA_DIR,
  password: process.env.APP_PASSWORD || '',
  secret: process.env.APP_SECRET || fs.readFileSync(secretFile, 'utf8').trim(),
  recentCacheSeconds: Number(process.env.RECENT_CACHE_SECONDS || 600),
  // AI defaults (can be overridden in Settings → Story so far)
  ai: {
    provider: process.env.AI_PROVIDER || (process.env.GEMINI_API_KEY ? 'gemini' : process.env.OLLAMA_URL ? 'ollama' : process.env.OPENAI_API_KEY ? 'openai' : ''),
    geminiKey: process.env.GEMINI_API_KEY || '',
    geminiModel: process.env.GEMINI_MODEL || 'gemini-3.5-flash-lite',
    ollamaUrl: process.env.OLLAMA_URL || '',
    ollamaModel: process.env.OLLAMA_MODEL || 'llama3.1:8b',
    openaiBase: process.env.OPENAI_BASE_URL || 'https://api.openai.com/v1',
    openaiKey: process.env.OPENAI_API_KEY || '',
    openaiModel: process.env.OPENAI_MODEL || 'gpt-4o-mini',
  },
  // Sources can be preconfigured from env: SOURCE_1_NAME, SOURCE_1_TYPE, SOURCE_1_URL, SOURCE_1_USERNAME, SOURCE_1_PASSWORD ...
  envSources: (() => {
    const out = [];
    for (let i = 1; i <= 10; i++) {
      const url = process.env[`SOURCE_${i}_URL`];
      if (!url) continue;
      out.push({
        name: process.env[`SOURCE_${i}_NAME`] || `Library ${i}`,
        type: process.env[`SOURCE_${i}_TYPE`] || 'generic',
        url,
        username: process.env[`SOURCE_${i}_USERNAME`] || '',
        password: process.env[`SOURCE_${i}_PASSWORD`] || '',
      });
    }
    return out;
  })(),
};
