# Vellum

A local-first, warm dark minimalist audiobook player for **Android** and **Windows** (with **iOS** compatibility preserved and **Synology NAS** / multi-user support on the roadmap).

> **Note for New AI Agents / Contributors:** Read this file and [ROADMAP.md](ROADMAP.md) first—they capture the current architecture, design decisions, user preferences, Android/R8/background rules, Listening Party relay setup, and verified toolchain details.

---

## Product Vision & User Preferences

- **Why Vellum exists:** General music players lack reliable audiobook spot-saving, chapter-level progress across differing editions, and quick ±15s skip controls, while existing audiobook apps often lack visual craft and personal customizability.
- **Target platforms:**
  - **Primary:** Android + Windows.
  - **Future:** iOS validation (keep codebase compatible; no Mac desktop build needed).
- **Aesthetic:** An old private library, kept quiet: warm flat browns, with wood, leather, brass and thin gilt rules used sparingly, and all-serif typography:
  - Colors live in `VellumPalette`: background `#1A130E`, cards `#241B15` / `#2D221A`, text `#EDE3D0` / `#B3A28C`, and six aged accents (`amber` `#C8994F` by default).
  - No background textures, button gradients, or bright boxes that pull the eye from the covers. Wood grain appears only on shelves and the mini player ledge.
  - Typography: `ZillaSlab` globally + `vellumTabularStyle` for timestamps/durations/numeric fields, `JosefinSlab` for display headers (`vellumDisplayStyle` / `vellumDisplayTabularStyle`).
- **Scope & UX rules established with the user:**
  - **Non-destructive local-first library:** Vellum **never** edits audio files on disk. `books.raw_album` stores the original tag verbatim while `parseBookTitle()` in `lib/core/utils/title_cleaner.dart` derives `displayTitle`, `seriesName`, and `seriesIndex`, editable in-app without modifying files.
  - **Scoped Play-safe Android permissions:** Uses `READ_MEDIA_AUDIO`, `READ_MEDIA_IMAGES`, `POST_NOTIFICATIONS` (requested during folder scan), `FOREGROUND_SERVICE_MEDIA_PLAYBACK` — never `MANAGE_EXTERNAL_STORAGE` or `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`.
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
- `lib/core/utils/` — `debug_log.dart` (in-memory ring buffer behind Settings → App Data → Copy debug log; use `vlog(tag, message, [error])` instead of silently swallowing errors), `library_grouping.dart` (Series/Author/Narrator grouping + `Group Singles`), `time_format.dart`, `title_cleaner.dart`.
- `lib/features/library/` — `metadata_parser.dart`, `library_scanner.dart`, and pure-Dart binary parsers under `parsers/`.
- `lib/features/backup/` — `backup_file.dart` (versioned `.vellum` zip: `backup.json` + `covers/`) and `backup_service.dart` (export, book matching, restore plan). `lib/state/backup_controller.dart` adds file dialogs and the player hand-off; `lib/ui/widgets/backup_settings_card.dart` is the Settings UI.
- `lib/features/player/`:
  - `book_timeline.dart` — Continuous multi-file & single-file chapter timeline math + chapter-boundary skip math.
  - `vellum_audio_handler.dart` — `just_audio` + `audio_service` + `audio_session` (`just_audio_media_kit` on Windows), dynamic `androidStopForegroundOnPause` switching during Listening Parties, Android Auto `MediaBrowserService` queue/browse handlers, notification ducking during Listening Parties, smart rewind, and sleep timer orchestration.
  - `android_auto_library.dart`, `sleep_timer.dart`, `smart_rewind.dart`.
- `lib/features/group_listen/`:
  - `sync_protocol.dart` — Room models (`RoomMember`, `RoomPlaybackState`), invite URI parser/builder, edition matcher (`matchLocalBooks`), chapter-relative sync (`matchChapterIndex`, `resolveRemoteLocalGlobalMs`), and audio interruption duck/hold policy.
  - `group_listen_controller.dart` — WebSocket client (`pingInterval: 10s`), app-level ping every 10s carrying `lastSeq` (relay resends missed state), `18s` pong/ack watchdog, 10s welcome timeout, serialized message handling, verify-before-reconnect on network change/resume, `seq` rebasing on room reset, interruption hold catch-up, leave-on-swipe-away, and 2-hour paused idle wake-lock sleep cap. The room is the source of truth: offline local changes are not sent and reconnecting syncs the listener to the party.
  - `party_keepalive_bridge.dart` — Platform-channel bridge (`dev.vellum.vellum/party_keepalive`) with no-op test implementation.
- `lib/state/vellum_providers.dart` — Riverpod 3.x providers + `LibraryController` (SAF URI mapping, permissions, scan, metadata/bookmark CRUD).
- `lib/ui/` — `theme/vellum_theme.dart`, `theme/rustic.dart` (shared frames, headings, wood, leather and brass; `tool/make_textures.py` draws the leather), screens (`library_screen.dart`, `book_detail_screen.dart`, `now_playing_screen.dart`, `settings_screen.dart`), and sheets/widgets (`mini_player_bar.dart`, `playback_speed_sheet.dart`, `sleep_timer_sheet.dart`, `bookmark_sheet.dart`, `group_listen_sheet.dart`, `collection_folders.dart`, `folder_flight_overlay.dart`, `batch_edit_books_dialog.dart`, etc.).
- `android/app/src/main/`:
  - `AndroidManifest.xml`, `res/raw/keep.xml` (critical R8 keep rules for `ic_notification`, `ic_media_replay`, `ic_media_forward_arrow`, `audio_service_*`), `res/xml/automotive_app_desc.xml`.
  - `kotlin/dev/vellum/vellum/` — `MainActivity.kt`, `CoverArtProvider.kt`, `PartyKeepaliveController.kt` (partial `WakeLock` + `WifiLock` + debounced `ConnectivityManager.NetworkCallback` held for the whole party; no separate foreground service).
- `relay/` — Cloudflare Worker + Hibernating WebSocket Durable Object (`src/index.ts`, `wrangler.toml`, `package.json`) serving `/ws?room=...`, `/r/:code`, `/health`. Liveness: every message stamps the socket; an alarm sweeps every 10s and drops sockets silent for 30s. Abrupt closes get a 20s reconnect grace (shown as "reconnecting"); explicit `leave` is immediate. Rejoining evicts older sockets for the same `clientId`, joins to unstarted rooms get `room_not_found`, pings with a stale `lastSeq` get the current `room_state` (`catchUp: true`), and heartbeats can't un-pause a paused room.
- `tool/relay.dart` — Pure-Dart `LocalGroupListenRelay` used by tests and optional local LAN sync.
- `test/` — `android_auto_test.dart`, `backup_test.dart`, `batch_book_metadata_test.dart`, `book_timeline_test.dart`, `group_listen_test.dart`, `library_grouping_test.dart`, `metadata_and_scanner_test.dart`, `resilience_and_parsers_test.dart`, `sleep_timer_test.dart`, `smart_rewind_test.dart`, `title_cleaner_test.dart`, `widget_test.dart`.

---

## Critical Gotchas & Architecture Notes

1. **R8 Release Resource Shrinking (`res/raw/keep.xml`):**
   - `audio_service` resolves `'drawable/ic_notification'`, `'drawable/ic_media_replay'`, `'drawable/ic_media_forward_arrow'`, and `'drawable/audio_service_*'` dynamically by string name (`getIdentifier`). Without `android/app/src/main/res/raw/keep.xml`, release builds strip these icons, causing `AudioService.setState` to fail before `enterPlayingState()` runs (`startForegroundCount=0`) and triggering Android 17 `AudioHardening` / process freezes ~71s after leaving focus.
2. **Listening Party Background Continuity:**
   - Android blocks starting a `mediaPlayback` foreground service from the background if playback stops foreground on every pause. While `GroupListenController.state.isInRoom` is true, `VellumAudioHandler.setListeningPartyActive(true)` keeps `androidStopForegroundOnPause: false` (one media notification stays active cleanly across pauses) while `PartyKeepaliveController` holds a partial `WakeLock`, a `WifiLock` and a `ConnectivityManager.NetworkCallback`. There is deliberately no second (`remoteMessaging`) foreground service: it was a Play policy risk and proved unnecessary on-device. Swiping Vellum away sends `leave` via `VellumAudioHandler.onTaskRemoved` before stopping. The notification config lives in one place (`VellumAudioHandler._serviceConfig`) and is re-applied through `AudioServicePlatform.instance.configure`. Leaving the party restores `androidStopForegroundOnPause: true` and releases all locks immediately.
3. **Cover art provider is signature-gated:**
   - `CoverArtProvider` must stay exported (Android Auto / System UI read artwork cross-process), so it only serves paths carrying `sig` = hex HMAC-SHA256(per-install key, exact path). Dart (`lib/features/player/cover_uri_signer.dart`, initialised in `main()` before any `MediaItem` is published) creates the 32-byte key at `<app support dir>/cover_uri_key` (= `Context.filesDir`), which the provider reads. Any new code that builds cover `content://` URIs must go through `resolveCoverArtUri`.
4. **Library scans never delete on doubt:** deleting a book cascades to its progress and bookmarks, so a scan that finds zero books in a root that has books throws instead, and books under folders that failed to list (or multi-disc books with an unreadable disc folder) are kept untouched. The same goes for unreadable files: `AudioMetadataParser.parseFile` throws `UnreadableAudioFileException` when a file can't be read (as opposed to having bad tags, which yields empty metadata), and the scanner must then leave that book alone rather than save blank titles and chapters over it.
5. **Backups match books by content, not ID:** book and chapter IDs hash absolute paths, so they differ between devices. Import matches on identical ID + files, then file names + length, then title + length, and reports anything ambiguous instead of guessing. The most recently played side wins, bookmarks merge by ID, edits only fill books not edited locally, and nothing is deleted. `VellumAudioHandler.runLibraryRestore` must wrap any restore so the open book can't save its old position over the imported one. Bump `BackupCodec.version` only for changes older versions can't read.
6. **Cloudflare Relay (`relay/`):**
   - The relay URL is built in (`defaultRelayUrl` in `sync_protocol.dart`), with no user setting. To test against `tool/relay.dart`, build with `--dart-define=VELLUM_RELAY_URL=ws://<ip>:<port>`. Invite links carry their own relay address.
   - Abuse limits (constants in `src/index.ts`, connection limit in `wrangler.toml`) are set far above real use: 120 connection attempts/min per address (fails open), a 300-message burst refilling at 2/s per socket, 16 KB messages, 100 sockets per room. Exceeding one closes that socket only; the app reconnects and resyncs. Test with `cd relay; npm test` (runs a local relay). `tool/relay.dart` does not model them.
   - Whenever `relay/src/index.ts` changes, redeploy via `cd relay; npx wrangler deploy`. Note `relay/node_modules/` and `.wrangler/` are gitignored.
7. **SDK & Flutter / Test Notes:**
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
