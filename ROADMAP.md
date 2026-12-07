# Vellum Roadmap

This file tracks all planned features deferred beyond V1 so nothing gets lost between milestones.

## V1 — Local-First Core (Current)
- [x] Warm dark minimalist ("Vellum") design system
- [x] Local folder library scanning on Windows & Android (non-destructive; never edits files)
- [x] Multi-file chaptered books + single-file chapter formats (`.m4b`/`.mp4`, ID3 `CHAP`, Vorbis `CHAPTERxxx`, `.cue`)
- [x] Non-destructive title & series parsing (`raw_album` + `display_title` / `series_name` / `series_index`)
- [x] Sidecar (`<BookName>.jpg`, `cover.jpg`, etc.) + embedded cover resolution
- [x] Unified book timeline with customizable ±skip durations (default 15s)
- [x] Atomic SQLite spot-saving
- [x] Timestamped bookmarks with descriptions
- [x] Android lock-screen / notification ±skip controls
- [ ] On-device UI/UX polish & Windows Desktop verification (pending Windows Developer Mode)

---

## Phase 2A — Listening Polish
- [ ] **Playback speed controls** (0.5x–3.0x with pitch preservation) + **per-book speed memory**
- [x] **Smart rewind** (automatic 2–5s rewind after pauses)
- [x] **Sleep timer** (timed countdown + "end of current chapter")
- [ ] **Audio enhancements**: volume boost / loudness normalization & silence trimming
- [ ] **Title cleaning rule editor & manual book metadata override UI** (e.g., customizing how prefixes like `HP01:` are parsed into series + clean title)
- [ ] **Listening history & stats** (recent positions log in case you fall asleep, hours listened)

---

## Phase 2B — In-Car, Hardware & Apple Ecosystem
- [ ] **Android Auto** integration (`AudioService` `MediaBrowserService` library tree, voice/car controls)
- [ ] **Bluetooth headphone button remapping** (intercept Next/Prev track media buttons to trigger configurable ±skip seconds instead of jumping chapters)
- [ ] **iOS build & TestFlight/device validation** (no Mac desktop build required, though macOS remains compatible)
- [ ] **Windows System Media Transport Controls (SMTC)** deep integration for lock-screen/media overlay ±skip buttons

---

## Phase 3 — Synology NAS, Online Metadata & Multi-User
- [ ] **Synology NAS integration**:
  - Direct **SMB / WebDAV** library browsing, streaming, and offline download caching
  - Optional lightweight **Vellum Companion Server** (Docker container for Synology Container Manager) for fast indexing, optional transcoding, and real-time cross-device position sync
- [ ] **Opt-in online metadata & cover lookup** (single reliable source such as Audnexus or OpenLibrary, layered cleanly over local metadata)
- [ ] **Multi-user profiles** (separate playback progress, bookmarks, and settings per family member)
- [ ] *(Optional)* Audible `.aax` / `.aaxc` support via user-supplied activation bytes or documented local conversion workflow
