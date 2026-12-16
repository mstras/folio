# Changelog

All notable changes to Folio are documented here. Versions follow [Semantic Versioning](https://semver.org/); while Folio is pre-1.0, minor versions may include breaking changes.

## [0.2.0] — 2026-12-16

### Changed
- New Folio logo and design language: book spines on a shelf, with the newest one leaning in, in solid amber shades tuned for dark and light mode.
- New app icons: web/PWA (including maskable), iOS light, dark and tinted, and a favicon that follows the browser's theme.
- Loading indicators use the shelf motif in place of a spinner (static when reduced motion is on).

## [0.1.0] — 2026-12-16

First public preview.

### Server & web app
- OPDS 1.2 (Atom) and OPDS 2.0 (JSON) catalogs, with presets for Calibre-Web, Calibre, Komga and Kavita; libraries can be added in Settings or pre-configured with `SOURCE_n_*` environment variables.
- Library-first home: continue-reading hero, **Recently added** merged across all libraries (feed auto-discovered per library), and library cards with one-tap shortcuts.
- Library browser with breadcrumbs, infinite scroll and cross-library search (OpenSearch).
- EPUB reader (epub.js): Paper, Sepia, Dusk, Night and Black themes plus automatic switching; Literata, Fraunces, Inter, Atkinson Hyperlegible and OpenDyslexic fonts; size, line spacing, margins, justification, pages or scroll, two-page spreads; table of contents, progress slider with "back to where you were".
- PDF reader (pdf.js) with outline, spreads and page darkening for dark themes; audiobook player with speed, ±30 s skip and sleep timer.
- Highlights (four colours) with notes, bookmarks and Markdown export.
- Read-aloud using the device's voices, with sentence highlighting and automatic page turns.
- **Story so far**: an optional AI recap when you reopen a book, built only from text up to your exact position. Supports Gemini (default `gemini-3.5-flash-lite`), Ollama and OpenAI-compatible APIs; summaries are cached.
- Reading stats: automatic time tracking, daily goal, streaks, a 365-day calendar, weekly chart, monthly wrap, yearly goal and achievements.
- Optional password sign-in, installable PWA with offline caching of opened books and covers.
- Docker image `ghcr.io/mstras/folio` for linux/amd64 and linux/arm64.

### iOS & iPadOS app
- Native SwiftUI app (iOS 17+) that connects to your Folio server: home, library, search, stats and settings.
- EPUB reader using the same epub.js engine (bundled for offline use), PDFKit PDF reader and AVPlayer audiobook player with lock-screen controls.
- Read-aloud with on-device voices (including Enhanced and Premium), story-so-far recaps, highlights and bookmarks.
- Widgets: *Now reading* (small, medium) and *Reading streak* (small and Lock Screen).

### Known limitations
- The iOS app compiles in CI but hasn't been tested on a device yet.
- CBZ/CBR comics and MOBI/AZW3 aren't supported; convert to EPUB in Calibre.
- Single-user: one set of progress and stats per server.
