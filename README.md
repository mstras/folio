<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/brand/lockup.svg">
    <img src="docs/brand/lockup-light.svg" alt="Folio" width="300">
  </picture>
</p>

A self-hosted reading app for your OPDS libraries (Calibre-Web, Calibre, Komga, Kavita) and Audiobookshelf, with a web/PWA reader and a native iPhone & iPad app. Its home screen puts **what's new in your library** first.

![Folio home screen](docs/screenshots/home.png)

- **Library-first home.** Continue-reading hero, a **Recently added** shelf merged from every library, and library cards with one-tap shortcuts (Authors, Series, Categories…).
- **Readers.** EPUB (epub.js) with themes, fonts (including OpenDyslexic and Atkinson Hyperlegible), size, spacing, margins, pages or scroll, and two-page spreads. Also a PDF reader, a **comics and manga reader** (CBZ/CBR, fit page, width or height, right-to-left, spreads) and an audiobook player.
- **Reading comfort.** Saved reading presets, a separate landscape text size, paper texture, a line guide, "keep the book's own layout", orientation lock, page-curl (iOS) or slide turns, and your exact place kept when you rotate.
- **Bookshelf view.** Browse any library as spines on shelves, with new arrivals leaning in.
- **Characters and word lookup.** A spoiler-free character list that carries across a series, and a dictionary on any word (Apple's dictionary on iOS).
- **My books.** Reading, finished and archived lists. Archive hides a book without losing its highlights or stats.
- **Story so far.** When you open a book you're partway through, Folio offers an AI recap of everything up to your page, and never past it. It works with Gemini, Ollama or any OpenAI-compatible API, and chapter summaries are cached so later recaps are quick.
- **Read aloud** with sentence highlighting and automatic page turns.
- **Highlights, notes and bookmarks**, with Markdown export.
- **Stats.** Automatic time tracking, a daily goal, streaks, a reading calendar, a monthly wrap, a yearly goal and achievements.
- **Widgets (iOS).** *Now reading* and *Reading streak*, including Lock Screen versions, and a **Live Activity** on the Lock Screen and Dynamic Island while you read or listen.
- **Audiobookshelf.** Browse your Audiobookshelf libraries, stream multi-part audiobooks, read its ebooks, and sync progress both ways. Audiobooks also play in **CarPlay**.
- **Server optional on iPhone and iPad.** Use the iOS app on its own: it talks to your libraries directly and syncs through iCloud. Or connect it to a Folio server to share progress with the web app. You can move from one to the other later.
- **Sync.** With a server, progress, highlights and stats live on it, so web and iOS stay in step. Without one, iCloud keeps your Apple devices in step.

## Screenshots

| Reader | Story so far |
|---|---|
| ![EPUB reader, paper theme](docs/screenshots/reader.png) | ![Spoiler-free recap of the story so far](docs/screenshots/story-so-far.png) |
| **Characters in this series** | **Dictionary lookup** |
| ![Characters met so far across the series](docs/screenshots/characters.png) | ![Tap-to-define popup](docs/screenshots/define.png) |
| **Appearance and presets** | **Paper texture and line guide** |
| ![Night theme with presets in the appearance panel](docs/screenshots/reader-night-appearance.png) | ![Sepia paper texture with the reading line guide](docs/screenshots/reader-texture-guide.png) |
| **Comics and manga** | **Bookshelf view** |
| ![Comic reader with two-page spreads](docs/screenshots/comic.png) | ![Library as a bookshelf of spines](docs/screenshots/bookshelf.png) |
| **My books** | **Stats** |
| ![Reading, finished and archived books](docs/screenshots/my-books.png) | ![Daily goal, streak, yearly goal, week and calendar](docs/screenshots/stats.png) |

On a phone (installable as a PWA):

<p>
  <img src="docs/screenshots/mobile-home.png" width="200" alt="Home on mobile" />
  <img src="docs/screenshots/mobile-shelf.png" width="200" alt="Bookshelf on mobile" />
  <img src="docs/screenshots/mobile-comic.png" width="200" alt="Comic reader on mobile" />
  <img src="docs/screenshots/mobile-audiobook.png" width="200" alt="Audiobookshelf audiobook player on mobile" />
</p>

<sub>Screenshots use a demo library with placeholder books.</sub>

## Server (Docker)

```yaml
services:
  folio:
    image: ghcr.io/mstras/folio:latest
    restart: unless-stopped
    ports: ["8085:8080"]
    volumes: ["./data:/data"]
    environment:
      - APP_PASSWORD=change-me
      - GEMINI_API_KEY=...            # or OLLAMA_URL / OPENAI_API_KEY (see below)
```

Open the web app, go to **Settings → Add library**, and paste your OPDS URL:

| Server | OPDS URL | Auth |
|---|---|---|
| Calibre-Web | `https://books.example.com/opds` | Calibre-Web username + password |
| Calibre content server | `http://host:8080/opds` | Calibre user (if enabled) |
| Komga | `https://komga.example.com/opds/v1.2/catalog` | username + password, or API key as password |
| Kavita | copy from *Settings → Account → OPDS URL* | none (the API key is in the URL) |
| Audiobookshelf | your server address, e.g. `https://abs.example.com` | an API token from *Settings → Users → your user* |

Folio finds each library's "recently added" feed automatically. You can override it under *Advanced*.

### Environment

| Variable | Purpose |
|---|---|
| `APP_PASSWORD` | Sign-in password for the web and iOS apps. Leave empty to disable sign-in (LAN only). |
| `DATA_DIR` | Database, downloaded books and cover cache (default `/data`) |
| `AI_PROVIDER` | `gemini`, `ollama` or `openai`. Inferred from the keys below if not set. |
| `GEMINI_API_KEY`, `GEMINI_MODEL` | Default model `gemini-3.5-flash-lite`; use `gemini-3.8-flash` for richer recaps |
| `OLLAMA_URL`, `OLLAMA_MODEL` | e.g. `http://ollama:11434`, `llama3.1:8b` |
| `OPENAI_BASE_URL`, `OPENAI_API_KEY`, `OPENAI_MODEL` | Any OpenAI-compatible endpoint |
| `SOURCE_n_NAME/TYPE/URL/USERNAME/PASSWORD` | Optionally pre-configure libraries (n = 1…10) |

The AI settings can also be changed in the web app under **Settings → Story so far**.

### How "Story so far" avoids spoilers
The server extracts the book's own text up to your exact position (chapter plus how far into it you are) and sends only that, with instructions not to use outside knowledge of the book. Short reads go in a single request. For long books, earlier sections are summarised in chunks, which are cached by content, and the most recent passage is sent word for word.

## iOS app

`ios/` contains a SwiftUI app plus a widget extension, generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
brew install xcodegen
cd ios && xcodegen generate && open Folio.xcodeproj
```

Set your team in **Signing & Capabilities** for both targets. Bundle IDs default to `com.strasserco.folio` / `com.strasserco.folio.widgets` with App Group `group.com.strasserco.folio` and iCloud container `iCloud.com.strasserco.folio`. Change them in `project.yml` if needed.

### On this device, or with a server

On first launch you choose how to run the app:

| | **Use on this device** | **Connect to a Folio server** |
|---|---|---|
| Libraries | Added in the app; the phone talks to Calibre-Web, Komga, Kavita, Audiobookshelf or any OPDS catalog directly | Managed on the server |
| Progress, highlights, stats | On the device, optionally synced with **iCloud** | On the server, shared with the web app |
| Library passwords, AI keys | Keychain (synced with iCloud Keychain when it's on) | On the server |
| Story so far, characters | The phone calls your AI provider (Gemini, Ollama, OpenAI-compatible) | The server does |
| Web reader | Not available | Available |

The on-device mode is a Swift port of the server (`ios/Folio/Local/`): the app's screens make the same `/api/...` requests in both modes, and in on-device mode they are answered inside the app. Things that still need a server: the web reader, and CBR comics (CBZ works on the device).

iCloud sync stores one file per device in the app's iCloud container and merges them record by record (newest change wins, deletions included), so two devices can't overwrite each other. In **Settings → Folio server → Move to a Folio server…** you can copy everything (libraries with their passwords, books, progress, finished dates, highlights, reading history and goals) to a server and switch to it. Nothing is deleted from the device.

The iOS EPUB reader runs the same epub.js engine inside WKWebView (bundled, works offline), so pagination and highlights match the web reader. PDFs use PDFKit and read-aloud uses on-device voices. You can download Enhanced or Premium voices in *Settings → Accessibility → Spoken Content*.

## Brand
The mark is a row of book spines on a shelf, with the newest one leaning in, a nod to "recently added". It's drawn in three solid amber shades, which are deeper in light mode so they hold up on cream. Logos, app icons (light, dark and tinted) and the favicon are in [`docs/brand`](docs/brand).

| | Main | Mid | Deep |
|---|---|---|---|
| Dark mode | `#EAA53C` | `#C38830` | `#A06E25` |
| Light mode | `#D59536` | `#B27B2B` | `#8E6120` |

### CarPlay
CarPlay audio apps need an entitlement that Apple grants on request. Request **CarPlay Audio** at [developer.apple.com/contact/carplay](https://developer.apple.com/contact/carplay/). Once it's approved:
1. Add `com.apple.developer.carplay-audio: true` to `entitlements.properties` for the Folio target in `ios/project.yml`.
2. Regenerate the project with `xcodegen`.

Until then, CarPlay stays hidden and everything else works normally.

## Development

```sh
cd server && npm install && npm run dev   # http://localhost:8080
```

## API (used by both clients)
`GET /api/recent`, `GET /api/sources`, `GET /api/sources/:id/feed?url=`, `GET /api/search?q=`, `POST /api/books`, `GET /api/books/:id/file`, `PUT /api/books/:id/progress`, `POST /api/sessions`, `GET /api/stats`, `POST /api/books/:id/recap` → `GET /api/recap/:job`, annotations under `/api/books/:id/annotations`.

## License

Copyright © 2026 Michael Strasser. All rights reserved. The source code is published for viewing only: it may not be used, copied, modified, hosted or redistributed without written permission. See [LICENSE](LICENSE). Versions released before December 23, 2026 were published under the MIT license. Folio bundles epub.js, JSZip and the Atkinson Hyperlegible, Literata and OpenDyslexic fonts under their own licenses; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
