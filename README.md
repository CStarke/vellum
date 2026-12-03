# Vellum

A local-first, warm dark minimalist audiobook player for **Android** and **Windows** (with **iOS** compatibility built in and **Synology NAS** / multi-user support on the roadmap).

> **Note for New AI Agents / Contributors:** Read this file and [ROADMAP.md](ROADMAP.md) first—they contain the full product decisions, user preferences, environment setup, and codebase architecture from initial buildout.

---

## Product Vision & User Preferences

- **Why Vellum exists:** General music players (e.g. Spotify local files) lack reliable audiobook spot-saving and quick ±15s skip controls. The user also wants strong visual craft and personal customizability compared to Audiobookshelf.
- **Target platforms:**
  - **Primary now:** Android + Windows.
  - **Future:** iOS (keep codebase compatible; no Mac desktop support needed).
- **Aesthetic:** Minimalist, warm dark palette ("Vellum"):
  - Deep espresso backgrounds (`#14110F`, `#1E1916`, `#28211C`), warm parchment text (`#EFE8DC`), warm stone secondary text (`#A89C8E`), serif display titles (`Georgia`), tabular timestamps, and selectable warm accents (`amber` `#D49B54`, `terracotta` `#C97355`, `sage` `#8EA887`).
- **Scope rules (V1 vs. Later):**
  - **V1 (Current):** Single-user, 100% local files, relying **only on local file metadata and local cover images** (no online scraping yet). Core features: customizable ±skip durations (default 15s), atomic spot saving, unified chaptered playback, Android lock-screen controls, and timestamped bookmarks with short notes.
  - **Deferred to Phase 2+ (see [ROADMAP.md](ROADMAP.md)):** Playback speed + per-book speed memory, smart rewind, sleep timer, volume boost, silence trimming, Android Auto, Bluetooth headphone button remapping, Synology NAS (SMB/WebDAV + optional Docker companion server), single opt-in online metadata source, multi-user profiles, and iOS release.

---

## User's Audiobook Library & Metadata Conventions

- Example real-world book structure:
  - Folder of chapter files named e.g. `Chapter 01 - The Boy Who Lived.mp3`, `Chapter 02 - ...`
  - Tags: `Track #1`, `Title: "Chapter 01 - The Boy Who Lived"`, `Contributing artists` (`TPE1`): `"Jim Dale"`, `Album` (`TALB`): `"HP01: Harry Potter And The Philosopher's Stone"`.
  - Sidecar cover art: `.jpg` file titled with the book name (e.g., `HP01 Harry Potter And The Philosopher's Stone.jpg`).
- **Non-destructive title cleaning:** Vellum **never** edits audio files on disk. `books.raw_album` stores the original tag verbatim, while `parseBookTitle()` in `lib/core/utils/title_cleaner.dart` derives `displayTitle`, `seriesName`, and `seriesIndex` (cleaning rules are still open for user refinement).
- **Supported V1 formats:**
  - **Multi-file folders** (`.mp3`, `.m4a`, `.m4b`, `.flac`, `.ogg`, `.opus`, `.aac`, `.wav`, `.wma`), including `CD1`/`CD2` subfolders.
  - **Single-file embedded chapters:** `.m4b`/`.m4a`/`.mp4` (Nero `chpl` + QuickTime `tref -> chap`), `.mp3` (ID3v2 `CHAP`), `.flac`/`.ogg`/`.opus` (Vorbis `CHAPTERxxx`).
  - **CUE sheets:** `.cue` paired with single `.mp3`/`.flac`/`.wav`.
  - **Cover art priority:** `<BookName>.jpg/.png/.webp` (or album/folder/stem match) → `cover.*`/`folder.*`/`front.*` → embedded artwork (cached in app support `covers/`) → first image in folder → typographic Vellum fallback cover.

---

## Codebase Map

- `lib/main.dart` — App bootstrap (`VellumDatabase.open()`, `VellumAudioHandler.create()`, `AppLifecycleListener` for spot-saving on pause/hide/detach).
- `lib/core/models/audiobook.dart` — Domain models (`LibraryRoot`, `Book`, `Chapter`, `PlaybackStateRecord`, `Bookmark`, `AppSettings`, `BookWithDetails`).
- `lib/core/db/vellum_database.dart` — SQLite persistence (`sqflite` on mobile, `sqflite_common_ffi` on desktop).
- `lib/core/utils/time_format.dart` — Duration/date formatting and `naturalCompare`.
- `lib/core/utils/title_cleaner.dart` — `parseBookTitle()` non-destructive series/title cleaner.
- `lib/features/library/` — `metadata_parser.dart`, `library_scanner.dart`, and pure-Dart binary parsers (`parsers/id3_parser.dart`, `mp4_parser.dart`, `vorbis_flac_parser.dart`, `cue_parser.dart`, `parser_utils.dart`).
- `lib/features/player/` — `book_timeline.dart` (continuous multi-file & single-file timeline math + boundary-crossing skips) and `vellum_audio_handler.dart` (`just_audio` + `audio_service` on mobile + `just_audio_media_kit` on Windows).
- `lib/state/vellum_providers.dart` — Riverpod 3.x providers + `LibraryController` (Android permissions, `FilePicker.pickDirectory` + SAF primary URI mapping, scan orchestration, bookmark CRUD).
- `lib/ui/` — Warm dark theme (`theme/vellum_theme.dart`), screens (`library_screen.dart`, `book_detail_screen.dart`, `now_playing_screen.dart`, `settings_screen.dart`), and widgets (`book_cover.dart`, `mini_player_bar.dart`, `bookmark_sheet.dart`).
- `test/` — Automated unit & widget tests (`book_timeline_test.dart`, `title_cleaner_test.dart`, `metadata_and_scanner_test.dart`, `widget_test.dart`).

---

## Environment, Toolchain & Gotchas

- **SDKs on this machine:**
  - Flutter `3.50.1` / Dart `3.14.0` (installed via Scoop at `C:\Users\cjsta\scoop\apps\flutter\current\bin`).
  - Android SDK at `C:\Users\cjsta\AppData\Local\Android\Sdk` (API `36`/`37`, NDK `28.2.13676358`, CMake `3.22.1`, `platform-tools`).
  - Visual Studio Community 2026 (`18.1.0`).
- **Flutter / UI gotchas:**
  - Flutter 3.50 deprecates `package:flutter/material.dart` in favor of `package:material_ui/material_ui.dart` (already migrated across `lib/` and `test/`).
  - Uses `flutter_riverpod` **3.5.0** (`Notifier` / `AsyncNotifier` APIs) and `file_picker` **13.4.1** (`FilePicker.pickDirectory()` returning `Uri?`).
  - `audio_service` only has native implementations for Android/iOS/macOS/Web (not Windows), so `VellumAudioHandler.create()` intentionally skips `AudioService.init` on Windows and uses `just_audio_media_kit` (`libmpv`) instead.
  - `android/app/build.gradle.kts` sets `compileSdk = 37` (required by `permission_handler_android`).
  - `test/widget_test.dart` overrides Riverpod async notifiers to avoid `FakeAsync` deadlocking on `sqflite_common_ffi` background isolates.
- **Device & Windows run notes:**
  - **Android device:** Google **Pixel 9a** (Android 17 / API 37). USB cable didn't enumerate MTP/ADB, so debugging is done over **Wireless Debugging** (note: Android reassigns the Wireless Debugging port on reconnects—run `flutter devices` or `adb connect <IP:PORT>` from *Developer options → Wireless debugging*).
  - **Hot reload:** Keep `flutter run -d Pixel` open and press `r` for ~1s UI/Dart hot reload (no full APK rebuild unless native files or `pubspec.yaml` plugins change).
  - **Windows desktop builds:** Running `flutter run -d windows` / `flutter build windows` requires **Windows Developer Mode** enabled (`start ms-settings:developers`) for Flutter plugin symlinks.
  - **Sandbox note:** On this machine, `flutter` commands stall if run inside a restricted sandbox without pub/SDK cache access; run `flutter` / `adb` outside sandbox when needed.

---

## Current Project Status & Immediate Next Step

- **Verified working:**
  - `flutter analyze` → `No issues found!`
  - `flutter test` → `13/13` tests passing (`book_timeline_test.dart`, `title_cleaner_test.dart`, `metadata_and_scanner_test.dart`, `widget_test.dart`).
  - `flutter build apk --debug` → builds cleanly (`build\app\outputs\flutter-apk\app-debug.apk`) and was installed/launched on the user's Pixel 9a.
- **Immediate next step:** The user renamed the project directory from `Audiobook Player` to `Vellum` and already tested the first Android build on their Pixel 9a. **Ask the user for their list of UI/UX/behavior adjustments** and iterate from there!

## Commands

```powershell
flutter pub get
flutter analyze
flutter test
flutter devices
flutter run -d Pixel
flutter run -d windows
```
