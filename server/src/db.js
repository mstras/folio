import Database from 'better-sqlite3';
import path from 'node:path';
import { config } from './config.js';

export const db = new Database(path.join(config.dataDir, 'folio.db'));
db.pragma('journal_mode = WAL');
db.pragma('foreign_keys = ON');

db.exec(`
CREATE TABLE IF NOT EXISTS sources (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL,
  type TEXT NOT NULL DEFAULT 'generic',
  url TEXT NOT NULL,
  username TEXT DEFAULT '',
  password TEXT DEFAULT '',
  recent_url TEXT DEFAULT '',
  color TEXT DEFAULT '',
  sort INTEGER DEFAULT 0,
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS books (
  id TEXT PRIMARY KEY,
  source_id INTEGER REFERENCES sources(id) ON DELETE SET NULL,
  title TEXT NOT NULL,
  authors TEXT DEFAULT '',
  series TEXT DEFAULT '',
  series_index TEXT DEFAULT '',
  summary TEXT DEFAULT '',
  cover TEXT DEFAULT '',
  acq_href TEXT NOT NULL,
  acq_type TEXT DEFAULT '',
  format TEXT DEFAULT '',
  file_path TEXT DEFAULT '',
  file_size INTEGER DEFAULT 0,
  meta TEXT DEFAULT '{}',
  added_at INTEGER NOT NULL,
  last_opened INTEGER DEFAULT 0,
  finished_at INTEGER DEFAULT 0
);
CREATE TABLE IF NOT EXISTS progress (
  book_id TEXT PRIMARY KEY REFERENCES books(id) ON DELETE CASCADE,
  locator TEXT DEFAULT '',
  percent REAL DEFAULT 0,
  chapter_index INTEGER DEFAULT 0,
  chapter_title TEXT DEFAULT '',
  chapter_fraction REAL DEFAULT 0,
  updated_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS sessions (
  id TEXT PRIMARY KEY,
  book_id TEXT REFERENCES books(id) ON DELETE CASCADE,
  day TEXT NOT NULL,
  started_at INTEGER NOT NULL,
  seconds INTEGER DEFAULT 0,
  pages INTEGER DEFAULT 0,
  percent_start REAL DEFAULT 0,
  percent_end REAL DEFAULT 0,
  mode TEXT DEFAULT 'read'
);
CREATE INDEX IF NOT EXISTS sessions_day ON sessions(day);
CREATE TABLE IF NOT EXISTS annotations (
  id TEXT PRIMARY KEY,
  book_id TEXT REFERENCES books(id) ON DELETE CASCADE,
  kind TEXT NOT NULL,
  locator TEXT NOT NULL,
  text TEXT DEFAULT '',
  note TEXT DEFAULT '',
  color TEXT DEFAULT 'yellow',
  chapter_title TEXT DEFAULT '',
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS recap_cache (
  key TEXT PRIMARY KEY,
  summary TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS settings (
  key TEXT PRIMARY KEY,
  value TEXT
);
`);

// Migrations for columns added after 0.1.0
const cols = db.prepare('PRAGMA table_info(books)').all().map(c => c.name);
if (!cols.includes('archived_at')) db.exec('ALTER TABLE books ADD COLUMN archived_at INTEGER DEFAULT 0');
if (!cols.includes('abs_id')) db.exec("ALTER TABLE books ADD COLUMN abs_id TEXT DEFAULT ''");

const DEFAULT_SETTINGS = {
  dailyGoalMinutes: 20,
  yearlyGoalBooks: 24,
  recapMode: 'ask',          // ask | auto | off
  recapMinBreakHours: 0,     // only offer recap after this many hours away
  recapMinPercent: 2,        // don't offer before this percentage
};

export function getSettings() {
  const rows = db.prepare('SELECT key, value FROM settings').all();
  const s = { ...DEFAULT_SETTINGS, ai: { ...config.ai } };
  for (const r of rows) {
    try { s[r.key] = JSON.parse(r.value); } catch { s[r.key] = r.value; }
  }
  if (rows.find(r => r.key === 'ai')) s.ai = { ...config.ai, ...s.ai };
  return s;
}

export function setSettings(patch) {
  const stmt = db.prepare('INSERT INTO settings(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value');
  const tx = db.transaction(p => { for (const [k, v] of Object.entries(p)) stmt.run(k, JSON.stringify(v)); });
  tx(patch);
  return getSettings();
}

// Seed sources from env once (matched by URL).
for (const s of config.envSources) {
  const exists = db.prepare('SELECT id FROM sources WHERE url = ?').get(s.url);
  if (exists) db.prepare('UPDATE sources SET name=?, type=?, username=?, password=? WHERE id=?').run(s.name, s.type, s.username, s.password, exists.id);
  else db.prepare('INSERT INTO sources(name, type, url, username, password, created_at) VALUES (?,?,?,?,?,?)').run(s.name, s.type, s.url, s.username, s.password, Date.now());
}
