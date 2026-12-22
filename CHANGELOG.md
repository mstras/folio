# Changelog

All notable changes to Folio are documented here. Versions follow [Semantic Versioning](https://semver.org/); while Folio is pre-1.0, minor versions may include breaking changes.

## [0.5.0] - 2026-12-22

### Added
- **Native Android app (`com.strasserco.folio`).** Built with Kotlin and Jetpack Compose (`minSdk 26`, `targetSdk 35`) with both standalone on-device mode (OPDS 1.2/2.0 & Audiobookshelf directly on your phone) and self-hosted Folio server mode, plus two-way handoff (*Move to a Folio server* & *Move to this device*).
- **Android readers:** bundled `epub.js` EPUB reader (with Literata, Atkinson Hyperlegible, and OpenDyslexic fonts, 5 themes, TOC, highlights & notes, dictionary lookup, Story so far, Characters, and Android TTS read-aloud), native `PdfRenderer` PDF reader with pinch-to-zoom and dark invert, CBZ/CBR comic reader with manga RTL mode, and Media3 ExoPlayer audiobook player with background playback, persistent mini-player, speed control, and sleep timer.
- **Android CI & Play Store packaging:** adaptive launcher icons (including Android 13 monochrome icon), `EncryptedSharedPreferences`, R8 minification, unit tests, and GitHub Actions workflow producing debug/release `.apk` and Play Store `.aab` bundles.

## [0.4.0] - 2026-12-21

### Added
- **iOS: use Folio without a server.** First launch now offers *Use on this device* or *Connect to a Folio server*. On the device, the app reaches Calibre-Web, Komga, Kavita, Audiobookshelf and OPDS catalogs directly, and does everything the server does (recently added, search, downloads, comics, Audiobookshelf streaming and progress sync, stats, highlights, Story so far, characters, dictionary), except CBR comics and the web reader.
- **iOS: iCloud sync** for on-device mode. Progress, highlights, reading history, goals and the library list sync between your devices; library passwords and AI keys sync through iCloud Keychain.
- **iOS: two-way handoff between server and on-device mode.** *Move to a Folio server* copies libraries, books, progress, finished and archived dates, highlights, reading sessions and goals to a server (preserving newer timestamps, hard-linking cached files, and syncing iCloud first). *Move to this device* exports the same data back from your Folio server via `GET /api/export`.
- **iOS: persistent mini audio player & background playback.** Audiobooks keep playing when you navigate away or lock the screen, with a persistent mini-player bar and sleep timer.
- **iOS: storage management & offline badges.** Downloaded books show an offline badge and a *Remove download* action; Settings now displays downloaded storage usage with options to remove downloads or clear the cover cache.
- **iOS: test connection** button when adding or editing a library, plus an early warning when opening CBR comics in on-device mode.
- **iOS: AI provider settings** in the app (Gemini, Ollama or OpenAI-compatible), for both modes.
- **iOS: Privacy Manifest** (`PrivacyInfo.xcprivacy`) and local-network usage prompt for physical devices and TestFlight.
- Server: `GET /api/export` for full library/reading-data export, and progress, finished, archive and annotation requests accept original timestamps so moved data keeps its dates.
- iOS unit tests (zip and EPUB reading, OPDS 1 and 2 parsing, sync merging, server/device handoff, the on-device API, stats) run in CI.

### Changed
- **iOS: EPUB reader polish.** Compact overflow menu on iPhone (full bar on iPad), 740 pt single-column reading width on iPad, highlight note creation and editing, subtle haptic feedback, and dark-theme highlight blend modes.
- **iOS: Home & Settings UX.** Top error banner with Retry/Dismiss and empty-state *Add library* CTA on Home; confirmation dialogs before signing out or switching modes; existing on-device library summary in Connect; `host:port` shown in Settings.
- **iOS: mode switch & sign-out cleanup.** Switching modes or signing out cleanly clears cover caches, resets audio playback, reloads Settings, and clears widget state.

### Fixed
- **iOS & server: Audiobookshelf.** Fixed reverse-proxy subpath doubling in Audiobookshelf feeds, preserved ebook location/progress fields in `absSetProgress`, decoded HTML entities in descriptions, and preserved the Audiobookshelf link on iPhone so progress syncs back.
- **iOS: audio & readers.** Handled audio interruptions and headphone disconnects, observed player item failures, flushed reading progress on dismiss across EPUB/PDF/Comic, fixed `TOCSheet` highlight fallback crash, added orientation lock and invalid-PDF error UI to PDFs, fixed comic page jump on rotation, and added Cancel/Retry to download gates.
- **iOS: storage, memory & stability.** Excluded downloaded books from iCloud device backup, bounded the cover `ImageCache`, hardened `ZipReader` bounds/overflow checks and `http`/`https` URL validation, offloaded CBZ extraction and EPUB indexing off the actor, fixed the "This week" chart collapsing weekdays with matching initials, and eliminated redundant Settings writes on load.

## [0.3.1] - 2026-12-16

### Fixed
- Audiobookshelf libraries are labelled "Audiobookshelf" on the home screen instead of "OPDS catalog".
- Comic reader: the reading-direction and fit controls now follow the reader theme, so they stay visible on Paper and Sepia.
- Appearance panel: checkbox options such as "Paper texture" no longer render as uppercase section labels.
- Covers that were already cached sometimes showed the placeholder instead of the cover (most noticeable in the audiobook player).

### Docs
- README screenshots refreshed for 0.3.0: characters, dictionary, presets, paper texture and line guide, comics, bookshelf, My books and the audiobook player.

## [0.3.0] — 2026-12-16

### Added
- **Comics and manga:** CBZ/CBR reader on web and iOS, with fit page, width or height, right-to-left reading, two-page spreads in landscape, a page grid and page preloading.
- **Audiobookshelf** as a library type: browse libraries, recently added and search; stream multi-part audiobooks as one timeline; read Audiobookshelf ebooks; two-way progress sync.
- **Bookshelf view** for libraries, Recently added and My books, with new arrivals leaning in.
- **My books:** Reading, Finished and Archived lists. Archive hides a book from Home and Keep reading but keeps its highlights, notes and stats.
- **Characters:** a spoiler-free who's who up to your page, carried across earlier books in a series.
- **Word lookup:** dictionary definitions on any selected word, with an AI explanation from the surrounding sentence as a fallback. iOS uses Apple's built-in dictionary first.
- **Reading presets** (theme, font, size, spacing and texture together) and an optional separate text size for landscape.
- **Paper texture**, **line guide**, and **"Keep the book's own layout"** (keeps headings, indents and drop caps while your spacing still applies).
- **Page turns:** page curl (iOS) and slide animations, respecting Reduce Motion.
- **Orientation lock** in the reader (iOS, and installed web apps where the browser allows it).
- **Scrub preview:** the progress slider shows the chapter you'd land in while dragging.
- **PDF page grid** for jumping around.
- **iOS Live Activity** on the Lock Screen and Dynamic Island while reading or listening.
- **CarPlay** for audiobooks: continue listening and recently added, with the system Now Playing screen. Requires Apple's CarPlay Audio entitlement.

### Changed
- Your place is re-anchored after rotating or resizing, so the page no longer drifts.
- iOS audiobooks use a shared player, so playback keeps going from CarPlay and the Lock Screen.
- Errors from a library server no longer sign you out of Folio.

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
