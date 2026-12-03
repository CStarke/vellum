import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/db/vellum_database.dart';
import '../core/models/audiobook.dart';
import '../features/library/library_scanner.dart';
import '../features/player/vellum_audio_handler.dart';

final vellumDatabaseProvider = Provider<VellumDatabase>((ref) {
  throw UnimplementedError('vellumDatabaseProvider must be overridden');
});

final audioHandlerProvider = Provider<VellumAudioHandler>((ref) {
  throw UnimplementedError('audioHandlerProvider must be overridden');
});

final coverCacheDirProvider = Provider<String>((ref) {
  throw UnimplementedError('coverCacheDirProvider must be overridden');
});

final settingsProvider =
    AsyncNotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

class SettingsNotifier extends AsyncNotifier<AppSettings> {
  @override
  Future<AppSettings> build() async {
    final db = ref.watch(vellumDatabaseProvider);
    return db.getSettings();
  }

  Future<void> updateSettings(AppSettings updated) async {
    final db = ref.read(vellumDatabaseProvider);
    await db.saveSettings(updated);
    state = AsyncData(updated);
    await ref.read(audioHandlerProvider).refreshSettings();
  }
}

final libraryRootsProvider =
    AsyncNotifierProvider<LibraryRootsNotifier, List<LibraryRoot>>(
  LibraryRootsNotifier.new,
);

class LibraryRootsNotifier extends AsyncNotifier<List<LibraryRoot>> {
  @override
  Future<List<LibraryRoot>> build() async {
    final db = ref.watch(vellumDatabaseProvider);
    return db.getLibraryRoots();
  }

  Future<void> refresh() async {
    final db = ref.read(vellumDatabaseProvider);
    state = AsyncData(await db.getLibraryRoots());
  }
}

final booksProvider =
    AsyncNotifierProvider<BooksNotifier, List<BookWithDetails>>(
  BooksNotifier.new,
);

class BooksNotifier extends AsyncNotifier<List<BookWithDetails>> {
  @override
  Future<List<BookWithDetails>> build() async {
    final db = ref.watch(vellumDatabaseProvider);
    return db.getAllBooksWithDetails();
  }

  Future<void> refresh() async {
    final db = ref.read(vellumDatabaseProvider);
    state = AsyncData(await db.getAllBooksWithDetails());
  }
}

class ScanStatus {
  const ScanStatus({
    this.isScanning = false,
    this.booksFound = 0,
    this.currentLabel = '',
    this.error,
  });

  final bool isScanning;
  final int booksFound;
  final String currentLabel;
  final String? error;
}

final scanStatusProvider = NotifierProvider<ScanStatusNotifier, ScanStatus>(
  ScanStatusNotifier.new,
);

class ScanStatusNotifier extends Notifier<ScanStatus> {
  @override
  ScanStatus build() => const ScanStatus();

  void setStatus(ScanStatus status) => state = status;
}

final playbackSnapshotProvider = StreamProvider<ActivePlaybackSnapshot>((ref) async* {
  final handler = ref.watch(audioHandlerProvider);
  yield handler.currentSnapshot;
  yield* handler.snapshotStream;
});

final libraryControllerProvider = Provider<LibraryController>((ref) {
  return LibraryController(ref);
});

class LibraryController {
  LibraryController(this._ref);

  final Ref _ref;

  Future<bool> _ensurePermissions() async {
    if (!Platform.isAndroid) return true;

    // Android 13+ audio + notification permissions, with legacy storage fallback.
    final audioStatus = await Permission.audio.request();
    if (audioStatus.isGranted) {
      await Permission.notification.request();
      return true;
    }

    final storageStatus = await Permission.storage.request();
    if (storageStatus.isGranted) {
      await Permission.notification.request();
      return true;
    }

    return false;
  }

  Future<String?> pickAndAddLibraryFolder() async {
    final permitted = await _ensurePermissions();
    if (!permitted) {
      _ref.read(scanStatusProvider.notifier).setStatus(
            const ScanStatus(
              error: 'Audio storage permission is needed to scan local folders.',
            ),
          );
      return null;
    }

    final selectedDir = await _pickDirectoryPath();
    if (selectedDir == null || selectedDir.trim().isEmpty) return null;

    final normalized = p.normalize(selectedDir);
    final rootId =
        sha1.convert(utf8.encode(normalized)).toString().substring(0, 16);
    final label = p.basename(normalized).isEmpty
        ? normalized
        : p.basename(normalized);

    final root = LibraryRoot(id: rootId, path: normalized, label: label);
    final db = _ref.read(vellumDatabaseProvider);
    await db.upsertLibraryRoot(root);
    await _ref.read(libraryRootsProvider.notifier).refresh();
    await scanRoot(root);
    return normalized;
  }

  Future<String?> _pickDirectoryPath() async {
    final uri = await FilePicker.pickDirectory(
      dialogTitle: 'Select Audiobook Folder',
    );
    if (uri == null) return null;
    if (uri.scheme == 'file') {
      return uri.toFilePath();
    }
    // Map Android Storage Access Framework primary volume URIs to local path.
    if (Platform.isAndroid && uri.scheme == 'content') {
      final decoded = Uri.decodeFull(uri.toString());
      final marker = 'primary:';
      final idx = decoded.lastIndexOf(marker);
      if (idx >= 0) {
        final rel = decoded.substring(idx + marker.length);
        final candidate = rel.isEmpty
            ? '/storage/emulated/0'
            : '/storage/emulated/0/$rel';
        if (await Directory(candidate).exists()) {
          return candidate;
        }
      }
    }
    return uri.toString();
  }

  Future<void> scanRoot(
    LibraryRoot root, {
    bool forceFullRescan = false,
  }) async {
    final db = _ref.read(vellumDatabaseProvider);
    final coverDir = _ref.read(coverCacheDirProvider);
    final settings = await db.getSettings();
    final scanner = LibraryScanner(db: db, coverCacheDirPath: coverDir);

    _ref.read(scanStatusProvider.notifier).setStatus(
          ScanStatus(isScanning: true, currentLabel: 'Scanning ${root.label}...'),
        );

    try {
      final count = await scanner.scanRoot(
        root,
        cleanAlbumPrefixes: settings.cleanAlbumPrefixes,
        forceFullRescan: forceFullRescan,
        onProgress: (prog) {
          _ref.read(scanStatusProvider.notifier).setStatus(
                ScanStatus(
                  isScanning: true,
                  booksFound: prog.booksFound,
                  currentLabel: prog.currentPath,
                ),
              );
        },
      );
      await _ref.read(audioHandlerProvider).clearIfBookMissing();
      await _ref.read(libraryRootsProvider.notifier).refresh();
      await _ref.read(booksProvider.notifier).refresh();
      _ref.read(scanStatusProvider.notifier).setStatus(
            ScanStatus(
              isScanning: false,
              booksFound: count,
              currentLabel: 'Indexed $count audiobook${count == 1 ? '' : 's'}',
            ),
          );
    } catch (e) {
      _ref.read(scanStatusProvider.notifier).setStatus(
            ScanStatus(isScanning: false, error: 'Scan failed: $e'),
          );
    }
  }

  Future<void> rescanAll({bool forceFullRescan = false}) async {
    final db = _ref.read(vellumDatabaseProvider);
    final roots = await db.getLibraryRoots();
    for (final root in roots) {
      await scanRoot(root, forceFullRescan: forceFullRescan);
    }
  }

  Future<void> removeLibraryRoot(String rootId) async {
    final db = _ref.read(vellumDatabaseProvider);
    await db.deleteLibraryRoot(rootId);
    await _ref.read(audioHandlerProvider).clearIfBookMissing();
    await _ref.read(libraryRootsProvider.notifier).refresh();
    await _ref.read(booksProvider.notifier).refresh();
  }

  Future<void> addBookmark({
    required String bookId,
    required String chapterId,
    required int positionInChapterMs,
    required int globalPositionMs,
    required String note,
  }) async {
    final db = _ref.read(vellumDatabaseProvider);
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = sha1
        .convert(utf8.encode('$bookId|$chapterId|$globalPositionMs|$now'))
        .toString()
        .substring(0, 20);
    await db.insertBookmark(
      Bookmark(
        id: id,
        bookId: bookId,
        chapterId: chapterId,
        positionInChapterMs: positionInChapterMs,
        globalPositionMs: globalPositionMs,
        note: note.trim(),
        createdAtMs: now,
      ),
    );
    await _ref.read(booksProvider.notifier).refresh();
  }

  Future<void> updateBookmarkNote(String bookmarkId, String note) async {
    final db = _ref.read(vellumDatabaseProvider);
    await db.updateBookmarkNote(bookmarkId, note.trim());
    await _ref.read(booksProvider.notifier).refresh();
  }

  Future<void> deleteBookmark(String bookmarkId) async {
    final db = _ref.read(vellumDatabaseProvider);
    await db.deleteBookmark(bookmarkId);
    await _ref.read(booksProvider.notifier).refresh();
  }

  Future<String?> pickCoverImage() async {
    final files = await FilePicker.pickFiles(type: FileType.image);
    if (files.isEmpty) return null;
    final path = files.first.path;
    if (path == null || path.trim().isEmpty) return null;
    return path;
  }

  Future<void> updateBookMetadata({
    required Book book,
    required String displayTitle,
    required String? author,
    required String? narrator,
    required String? seriesName,
    required String? seriesIndex,
    required String? coverPath,
  }) async {
    final db = _ref.read(vellumDatabaseProvider);
    String? resolvedCoverPath = coverPath;
    if (coverPath != null &&
        coverPath.isNotEmpty &&
        coverPath != book.coverPath) {
      final src = File(coverPath);
      if (await src.exists()) {
        final coverDir = Directory(_ref.read(coverCacheDirProvider));
        if (!await coverDir.exists()) {
          await coverDir.create(recursive: true);
        }
        final ext = p.extension(coverPath).isNotEmpty
            ? p.extension(coverPath).toLowerCase()
            : '.jpg';
        final target = File(p.join(coverDir.path, '${book.id}_custom$ext'));
        await src.copy(target.path);
        resolvedCoverPath = target.path;
      }
    }

    String? cleanOpt(String? v) =>
        (v != null && v.trim().isNotEmpty) ? v.trim() : null;

    final cleanTitle = displayTitle.trim().isEmpty
        ? book.displayTitle
        : displayTitle.trim();
    final cleanAuthor = cleanOpt(author);
    final cleanNarrator = cleanOpt(narrator);
    final cleanSeries = cleanOpt(seriesName);
    final cleanIndex = cleanOpt(seriesIndex);

    await db.updateBookMetadata(
      bookId: book.id,
      displayTitle: cleanTitle,
      author: cleanAuthor,
      narrator: cleanNarrator,
      seriesName: cleanSeries,
      seriesIndex: cleanIndex,
      coverPath: resolvedCoverPath,
      hasCustomMetadata: true,
    );

    final updatedBook = Book(
      id: book.id,
      rootId: book.rootId,
      rawAlbum: book.rawAlbum,
      displayTitle: cleanTitle,
      author: cleanAuthor,
      narrator: cleanNarrator,
      seriesName: cleanSeries,
      seriesIndex: cleanIndex,
      folderPath: book.folderPath,
      coverPath: resolvedCoverPath,
      totalDurationMs: book.totalDurationMs,
      formatKind: book.formatKind,
      contentHash: book.contentHash,
      addedAtMs: book.addedAtMs,
      hasCustomMetadata: true,
    );
    _ref.read(audioHandlerProvider).updateCurrentBookMetadata(updatedBook);
    await _ref.read(booksProvider.notifier).refresh();
  }

  Future<void> resetBookMetadata(Book book) async {
    final db = _ref.read(vellumDatabaseProvider);
    await db.updateBookMetadata(
      bookId: book.id,
      displayTitle: book.displayTitle,
      author: book.author,
      narrator: book.narrator,
      seriesName: book.seriesName,
      seriesIndex: book.seriesIndex,
      coverPath: book.coverPath,
      hasCustomMetadata: false,
      resetContentHash: true,
    );
    final roots = await db.getLibraryRoots();
    final root = roots.where((r) => r.id == book.rootId).firstOrNull;
    if (root != null) {
      await scanRoot(root, forceFullRescan: true);
    } else {
      await _ref.read(booksProvider.notifier).refresh();
    }
    final refreshed = await _ref.read(booksProvider.future);
    final updated = refreshed.where((b) => b.book.id == book.id).firstOrNull;
    if (updated != null) {
      _ref.read(audioHandlerProvider).updateCurrentBookMetadata(updated.book);
    }
  }

  Future<void> openAndPlayBook(
    BookWithDetails details, {
    bool autoPlay = true,
    int? startGlobalMs,
  }) async {
    final handler = _ref.read(audioHandlerProvider);
    await handler.openBook(
      details,
      autoPlay: autoPlay,
      overrideGlobalMs: startGlobalMs,
    );
    await _ref.read(booksProvider.notifier).refresh();
  }
}

Future<String> resolveCoverCacheDir() async {
  final supportDir = await getApplicationSupportDirectory();
  return p.join(supportDir.path, 'covers');
}
