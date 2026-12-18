# Vellum

A local-first, warm dark minimalist audiobook player for **Android** and **Windows** (with **iOS** compatibility preserved and **Synology NAS** / multi-user support on the roadmap).

> **Note for New AI Agents / Contributors:** Read this file and [ROADMAP.md](ROADMAP.md) first—they capture the current architecture, design decisions, user preferences, Android/R8/background rules, Listening Party relay setup, and verified toolchain details.

---

## Product Vision & User Preferences

- **Why Vellum exists:** General music players lack reliable audiobook spot-saving, chapter-level progress across differing editions, and quick ±15s skip controls, while existing audiobook apps often lack visual craft and personal customizability.
- **Target platforms:**
  - **Primary:** Android + Windows.
  - **Future:** iOS validation (keep codebase compatible; no Mac desktop build needed).
- **Aesthetic:** Minimalist warm dark palette ("Vellum") with all-serif typography:
  - Backgrounds `#14110F`, `#1E1916`, `#28211C`; primary text `#EFE8DC`; secondary text `#A89C8E`; selectable warm accents (`amber` `#D49B54`, `terracotta` `#C97355`, `sage` `#8EA887`).
  - Typography: `ZillaSlab` globally + `vellumTabularStyle` for timestamps/durations/numeric fields, `JosefinSlab` for display headers (`vellumDisplayStyle` / `vellumDisplayTabularStyle`).
- **Scope & UX rules established with the user:**
  - **Non-destructive local-first library:** Vellum **never** edits audio files on disk. `books.raw_album` stores the original tag verbatim while `parseBookTitle()` in `lib/core/utils/title_cleaner.dart` derives `displayTitle`, `seriesName`, and `seriesIndex`, editable in-app without modifying files.
  - **Scoped Play-safe Android permissions:** Uses `READ_MEDIA_AUDIO`, `READ_MEDIA_IMAGES`, `POST_NOTIFICATIONS` (requested during folder scan), `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `FOREGROUND_SERVICE_REMOTE_MESSAGING` — never `MANAGE_EXTERNAL_STORAGE` or `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`.
  - **Battery behavior:** Keep Vellum on Android's default **Optimized** battery setting with no battery permission prompts or settings toggles.
  - **Hardware / Android Auto controls:** Bluetooth/steering-wheel Next & Prev (`skipToNext` / `skipToPrevious`) always route to configurable **±seconds skip**, while Android Auto's car screen preserves a browsable library tree + chapter queue buttons (`|<` / `>|`) alongside curved ±seconds skip icons.
  - **Skipped by user preference:** Audio enhancements (volume boost / silence trimming / EQ) and listening history/stats.

---

## Supported Formats & Cover Art

- **Multi-file folders:** `.mp3`, `.m4a`, `.m4b`, `.flac`, `.ogg`, `.opus`, `.aac`, `.wav`, `.wma` (including `CD1`/`CD2` subfolders).
- **Single-file embedded chapters:** `.m4b`/`.m4a`/`.mp4` (Nero `chpl` + QuickTime `tref -> chap`), `.mp3` (ID3v2 `CHAP`, plus `TXXX:SERIES`/`SERIES_PART` and `NARRATOR`), `.flac`/`.ogg`/`.opus` (Vorbis `CHAPTERxxx`).
- **CUE sheets:** `.cue` paired with single `.mp3`/`.flac`/`.wav`.
- **Cover art priority:** `<BookName>.jpg/.png/.webp` (or album/folder/stem match) → `cover.*`/`folder.*`/`front.*` → embedded artwork (cached in app support `covers/`) → first image in folder → typographic Vellum fallback cover.

---

## Codebase Map

- `lib/main.dart` — App bootstrap (`VellumDatabase.open()`, `VellumAudioHandler.create()`, `AppLifecycleListener` spot-saving + Listening Party resume check, `app_links` `vellum://listen` deep links).
- `lib/core/models/audiobook.dart` — Domain models (`LibraryRoot`, `Book`, `Chapter`, `PlaybackStateRecord`, `Bookmark`, `AppSettings`, `BookWithDetails`, `LibraryGroupBy`, `LibraryGroupStyle`).
- `lib/core/db/vellum_database.dart` — SQLite persistence (`_schemaVersion = 8`, `WAL` mode, `sqflite` on mobile, `sqflite_common_ffi` on desktop).
- `lib/core/utils/` — `library_grouping.dart` (Series/Author/Narrator grouping + `Group Singles`), `time_format.dart`, `title_cleaner.dart`.
- `lib/features/library/` — `metadata_parser.dart`, `library_scanner.dart`, and pure-Dart binary parsers under `parsers/`.
- `lib/features/player/`:
  - `book_timeline.dart` — Continuous multi-file & single-file chapter timeline math + chapter-boundary skip math.
  - `vellum_audio_handler.dart` — `just_audio` + `audio_service` + `audio_session` (`just_audio_media_kit` on Windows), dynamic `androidStopForegroundOnPause` switching during Listening Parties, Android Auto `MediaBrowserService` queue/browse handlers, notification ducking during Listening Parties, smart rewind, and sleep timer orchestration.
  - `android_auto_library.dart`, `sleep_timer.dart`, `smart_rewind.dart`.
- `lib/features/group_listen/`:
  - `sync_protocol.dart` — Room models (`RoomMember`, `RoomPlaybackState`), invite URI parser/builder, edition matcher (`matchLocalBooks`), chapter-relative sync (`matchChapterIndex`, `resolveRemoteLocalGlobalMs`), and audio interruption duck/hold policy.
  - `group_listen_controller.dart` — WebSocket client (`pingInterval: 10s`), `18s` pong/ack watchdog, serialized reconnects, `seq` rebasing on room reset, interruption hold catch-up, and 2-hour paused idle wake-lock sleep cap.
  - `party_keepalive_bridge.dart` — Platform-channel bridge (`dev.vellum.vellum/party_keepalive`) with no-op test implementation.
- `lib/state/vellum_providers.dart` — Riverpod 3.x providers + `LibraryController` (SAF URI mapping, permissions, scan, metadata/bookmark CRUD).
- `lib/ui/` — `theme/vellum_theme.dart`, screens (`library_screen.dart`, `book_detail_screen.dart`, `now_playing_screen.dart`, `settings_screen.dart`), and sheets/widgets (`mini_player_bar.dart`, `playback_speed_sheet.dart`, `sleep_timer_sheet.dart`, `bookmark_sheet.dart`, `group_listen_sheet.dart`, `collection_folders.dart`, `folder_flight_overlay.dart`, `batch_edit_books_dialog.dart`, etc.).
- `android/app/src/main/`:
  - `AndroidManifest.xml`, `res/raw/keep.xml` (critical R8 keep rules for `ic_notification`, `ic_media_replay`, `ic_media_forward_arrow`, `audio_service_*`), `res/xml/automotive_app_desc.xml`.
  - `kotlin/dev/vellum/vellum/` — `MainActivity.kt`, `CoverArtProvider.kt`, `PartyKeepaliveService.kt` (`remoteMessaging` fallback foreground service + `WifiLock` + `ConnectivityManager.NetworkCallback`).
- `relay/` — Cloudflare Worker + Hibernating WebSocket Durable Object (`src/index.ts`, `wrangler.toml`, `package.json`) serving `/ws?room=...`, `/r/:code`, `/health` with `120_000` ms grace & steady roster presence.
- `tool/relay.dart` — Pure-Dart `LocalGroupListenRelay` used by tests and optional local LAN sync.
- `test/` — `android_auto_test.dart`, `batch_book_metadata_test.dart`, `book_timeline_test.dart`, `group_listen_test.dart`, `library_grouping_test.dart`, `metadata_and_scanner_test.dart`, `resilience_and_parsers_test.dart`, `sleep_timer_test.dart`, `smart_rewind_test.dart`, `title_cleaner_test.dart`, `widget_test.dart`.

---

## Critical Gotchas & Architecture Notes

1. **R8 Release Resource Shrinking (`res/raw/keep.xml`):**
   - `audio_service` resolves `'drawable/ic_notification'`, `'drawable/ic_media_replay'`, `'drawable/ic_media_forward_arrow'`, and `'drawable/audio_service_*'` dynamically by string name (`getIdentifier`). Without `android/app/src/main/res/raw/keep.xml`, release builds strip these icons, causing `AudioService.setState` to fail before `enterPlayingState()` runs (`startForegroundCount=0`) and triggering Android 17 `AudioHardening` / process freezes ~71s after leaving focus.
2. **Listening Party Background Continuity:**
   - Android blocks starting a `mediaPlayback` foreground service from the background if playback stops foreground on every pause. While `GroupListenController.state.isInRoom` is true, `VellumAudioHandler.setListeningPartyActive(true)` keeps `androidStopForegroundOnPause: false` (one media notification stays active cleanly across pauses) while `PartyKeepaliveController` holds a `WifiLock` and `ConnectivityManager.NetworkCallback`, plus `PartyKeepaliveService` (`remoteMessaging`) only before audio enters foreground. Leaving the party restores `androidStopForegroundOnPause: true` and releases all locks immediately.
3. **Cloudflare Relay (`relay/`):**
   - Whenever `relay/src/index.ts` changes, redeploy via `cd relay; npx wrangler deploy`. Note `relay/node_modules/` and `.wrangler/` are gitignored.
4. **SDK & Flutter / Test Notes:**
   - Flutter `3.50.1` / Dart `3.14.0` (Scoop at `C:\Users\cjsta\scoop\apps\flutter\current\bin`), Android SDK API `36`/`37` (`compileSdk = 37`).
   - Uses `package:material_ui/material_ui.dart` and `flutter_riverpod` `3.5.0`.
   - `VellumAudioHandler.create()` skips `AudioService.init` on Windows and uses `just_audio_media_kit`.
   - `flutter` / `dart` CLI commands require write access to `%APPDATA%\.dart-tool` outside restricted sandboxes (`BypassSandbox: true`).

---

## Commands

```powershell
# Static analysis & automated tests (all 11 test files)
flutter analyze --no-pub
flutter test --no-pub

# Connected device / release APK build
flutter devices
flutter run -d 'Pixel 9a'
flutter build apk --release --no-pub

# Windows desktop (requires Windows Developer Mode)
flutter run -d windows

# Cloudflare Sync Relay (Listening Party)
cd relay
npm install
npx wrangler deploy
```
