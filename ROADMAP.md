# Vellum Roadmap

This file tracks completed milestones and remaining work across Vellum's development phases.

## V1 — Local-First Core
- [x] Warm dark minimalist ("Vellum") design system & all-serif typography (`ZillaSlab` + `JosefinSlab`)
- [x] Local folder library scanning on Windows & Android (non-destructive; never edits files)
- [x] Multi-file chaptered books + single-file chapter formats (`.m4b`/`.mp4`, ID3 `CHAP`, Vorbis `CHAPTERxxx`, `.cue`)
- [x] Non-destructive title & series parsing (`raw_album` + `display_title` / `series_name` / `series_index`)
- [x] Sidecar (`<BookName>.jpg`, `cover.jpg`, etc.) + embedded cover resolution (`CoverArtProvider`)
- [x] Unified book timeline with customizable ±skip durations (default 15s)
- [x] Atomic SQLite spot-saving (`_schemaVersion = 8`, `WAL` mode)
- [x] Timestamped bookmarks with descriptions
- [x] Android lock-screen / notification ±skip controls & R8 `res/raw/keep.xml` release stability
- [ ] Windows Desktop verification (pending Windows Developer Mode)

---

## Phase 2A — Listening Polish & Library Craft
- [x] **Playback speed controls** (`0.5x`–`3.0x` with pitch preservation) + **per-book speed memory**
- [x] **Smart rewind** (automatic rewind after pauses)
- [x] **Sleep timer** (timed countdown + `+5m` + "Chapter" end-of-chapter mode)
- [x] **Collection views** (`Inline`, `Shelf` wood plank with gilt bookend `+N`, `Stack` card piles, animated expand/collapse, `Group Singles`)
- [x] **Manual book & batch metadata editing UI** (`BookDetailScreen` metadata overrides + multi-select `BatchEditBooksDialog` with auto-numbering)
- [x] **Library backup** (export/import progress, bookmarks, book edits, covers and settings as one `.vellum` file, matched across devices)
- [ ] **Title cleaning rule editor** (customizable prefix/regex rules beyond built-in defaults)
- ~~**Audio enhancements**~~ *(skipped by user preference)*
- ~~**Listening history & stats**~~ *(skipped by user preference)*

---

## Phase 2B — In-Car, Hardware, Listening Party & Release Readiness
- [x] **Android Auto** integration (`AudioService` `MediaBrowserService` library tree, search, chapter queue, `|<` / `>|` chapter controls alongside curved ±skip icons)
- [x] **Bluetooth / steering-wheel button remapping** (`skipToPrevious` / `skipToNext` mapped cleanly to configurable ±seconds skip)
- [x] **Listening Party (Group Sync)**:
  - Cloudflare Worker + Durable Object WebSocket relay (`relay/src/index.ts`), `vellum://listen` invite deep links, and local LAN relay (`tool/relay.dart`)
  - Chapter-relative position sync across differing editions (e.g., `.m4b` vs multi-file `.mp3`), inline remote activity popups (`NowPlayingScreen`), and notification ducking (`0.25` volume + interruption hold)
  - Background connection continuity (`AudioService` pause continuity during active rooms, party-long `WakeLock`, `WifiLock`, debounced `ConnectivityManager.NetworkCallback`, 10s/18s pong watchdog, relay liveness sweep (30s silence) + 20s reconnect grace, `lastSeq` catch-up, ghost-socket eviction, leave on swipe-away)
- [x] **Play Store code compliance prep** (scoped storage permissions, `res/raw/keep.xml`, release signing Gradle scaffold — actual Play Console account, keystore generation in `android/key.properties`, and store listing/privacy policy remain for launch)
- [ ] **iOS build & TestFlight/device validation**
- [ ] **Windows System Media Transport Controls (SMTC)** deep integration for media-overlay ±skip buttons

---

## Phase 3 — Synology NAS, Online Metadata & Multi-User
- [ ] **Synology NAS integration**:
  - Direct **SMB / WebDAV** library browsing, streaming, and offline download caching
  - Optional lightweight **Vellum Companion Server** (Docker container for Synology Container Manager) for fast indexing, optional transcoding, and real-time cross-device position sync
- [ ] **Opt-in online metadata & cover lookup** (single reliable source layered cleanly over local metadata)
- [ ] **Multi-user profiles** (separate playback progress, bookmarks, and settings per family member)
- [ ] *(Optional)* Audible `.aax` / `.aaxc` support via user-supplied activation bytes or documented local conversion workflow
