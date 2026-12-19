import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/db/vellum_database.dart';
import '../core/models/audiobook.dart';
import '../core/utils/debug_log.dart';
import '../features/group_listen/group_listen_controller.dart';
import '../features/library/library_scanner.dart';
import '../features/library/metadata_parser.dart';
import '../features/player/sleep_timer.dart';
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

final initialSettingsProvider = Provider<AppSettings?>((ref) => null);

final settingsProvider =
    AsyncNotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);

class SettingsNotifier extends AsyncNotifier<AppSettings> {
  @override
  Future<AppSettings> build() async {
    final db = ref.watch(vellumDatabaseProvider);
    final preloaded = ref.watch(initialSettingsProvider);
    var disposed = false;
    final sub = db.settingsChanges.listen((updated) {
      if (!disposed && state.value != updated) {
        state = AsyncData(updated);
      }
    });
    ref.onDispose(() {
      disposed = true;
      sub.cancel();
    });
    return preloaded ?? db.getSettings();
  }

  Future<void> updateSettings(AppSettings updated) async {
    final db = ref.read(vellumDatabaseProvider);
    state = AsyncData(updated);
    await db.saveSettings(updated);
  }

  Future<void> patch(
    AppSettings Function(AppSettings current) transform,
  ) async {
    final current = state.value ?? await future;
    await updateSettings(transform(current));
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
    var disposed = false;
    final sub = db.rootsChanges.listen((_) {
      if (!disposed) {
        unawaited(refresh());
      }
    });
    ref.onDispose(() {
      disposed = true;
      sub.cancel();
    });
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
  bool _disposed = false;
  bool _pendingFull = false;
  final Set<String> _pendingIds = <String>{};
  Future<void>? _refreshTask;

  @override
  Future<List<BookWithDetails>> build() async {
    final db = ref.watch(vellumDatabaseProvider);
    _disposed = false;
    final sub = db.bookChanges.listen(_scheduleSync);
    ref.onDispose(() {
      _disposed = true;
      sub.cancel();
    });
    return db.getAllBooksWithDetails();
  }

  void _scheduleSync(Set<String>? ids) {
    if (_disposed) return;
    if (ids == null) {
      _pendingFull = true;
      _pendingIds.clear();
    } else if (!_pendingFull) {
      _pendingIds.addAll(ids);
    }
    _refreshTask ??= _drainUpdates();
  }

  Future<void> _drainUpdates() async {
    try {
      final db = ref.read(vellumDatabaseProvider);
      while (!_disposed && (_pendingFull || _pendingIds.isNotEmpty)) {
        final full = _pendingFull;
        final ids = Set<String>.of(_pendingIds);
        _pendingFull = false;
        _pendingIds.clear();

        final current = state.value;
        if (!full && current != null && ids.length == 1) {
          final bookId = ids.first;
          final updated = await db.getBookWithDetails(bookId);
          if (_disposed) return;
          final idx = current.indexWhere((b) => b.book.id == bookId);
          if (updated == null) {
            if (idx >= 0) {
              state = AsyncData([
                for (var i = 0; i < current.length; i++)
                  if (i != idx) current[i],
              ]);
            }
          } else if (idx >= 0) {
            state = AsyncData([
              for (var i = 0; i < current.length; i++)
                i == idx ? updated : current[i],
            ]);
          } else {
            state = AsyncData(await db.getAllBooksWithDetails());
          }
        } else {
          final all = await db.getAllBooksWithDetails();
          if (_disposed) return;
          state = AsyncData(all);
        }
      }
    } finally {
      _refreshTask = null;
      if (!_disposed && (_pendingFull || _pendingIds.isNotEmpty)) {
        _refreshTask = _drainUpdates();
      }
    }
  }

  Future<void> refresh() async {
    _scheduleSync(null);
    await _refreshTask;
  }
}

/// What a finished scan changed, over every folder it covered.
class ScanResult {
  const ScanResult({
    required this.added,
    required this.removed,
    required this.total,
  });

  final int added;
  final int removed;
  final int total;
}

/// What the user can do about a scan problem.
enum ScanErrorAction { none, retry, openSettings }

class ScanStatus {
  const ScanStatus({
    this.isScanning = false,
    this.booksFound = 0,
    this.expectedBooks,
    this.folder = '',
    this.recentBooks = const [],
    this.result,
    this.error,
    this.errorAction = ScanErrorAction.none,
  });

  final bool isScanning;
  final int booksFound;

  /// Books known before the scan, or null if there were none to go by.
  final int? expectedBooks;

  /// The library folder being scanned.
  final String folder;

  /// Titles of the last few books found, newest last.
  final List<String> recentBooks;

  /// Set once a scan finishes without problems.
  final ScanResult? result;
  final String? error;
  final ScanErrorAction errorAction;
}

final scanStatusProvider = NotifierProvider<ScanStatusNotifier, ScanStatus>(
  ScanStatusNotifier.new,
);

class ScanStatusNotifier extends Notifier<ScanStatus> {
  @override
  ScanStatus build() => const ScanStatus();

  void setStatus(ScanStatus status) => state = status;
}

Stream<T> _seededBroadcastStream<T>(
  T Function() readInitial,
  Stream<T> updates,
) {
  late StreamController<T> controller;
  StreamSubscription<T>? sub;
  controller = StreamController<T>(
    onListen: () {
      sub = updates.listen(
        controller.add,
        onError: controller.addError,
        onDone: controller.close,
      );
      controller.add(readInitial());
    },
    onCancel: () => sub?.cancel(),
  );
  return controller.stream;
}

final playbackSnapshotProvider = StreamProvider<ActivePlaybackSnapshot>((ref) {
  final handler = ref.watch(audioHandlerProvider);
  return _seededBroadcastStream(
    () => handler.currentSnapshot,
    handler.snapshotStream,
  );
});

final sleepTimerProvider = StreamProvider<SleepTimerState>((ref) {
  final handler = ref.watch(audioHandlerProvider);
  return _seededBroadcastStream(
    () => handler.currentSleepTimer,
    handler.sleepTimerStream,
  );
});

final groupListenControllerProvider = Provider<GroupListenController>((ref) {
  final handler = ref.watch(audioHandlerProvider);
  final db = ref.watch(vellumDatabaseProvider);
  final controller = GroupListenController(
    audioHandler: handler,
    loadLibraryBooks: db.getAllBooksWithDetails,
    readSettings: () =>
        ref.read(settingsProvider).value ?? const AppSettings(),
  );
  ref.onDispose(controller.dispose);
  return controller;
});

final groupListenStateProvider = StreamProvider<GroupListenState>((ref) {
  final controller = ref.watch(groupListenControllerProvider);
  return _seededBroadcastStream(
    () => controller.state,
    controller.stateStream,
  );
});

final libraryControllerProvider = Provider<LibraryController>((ref) {
  return LibraryController(ref);
});

class LibraryController {
  LibraryController(this._ref);

  final Ref _ref;
  Future<void>? _activeScan;
  int _bookmarkNonce = 0;

  Future<bool> _ensurePermissions({String? probePath}) async {
    final permitted =
        await ensureAndroidStorageReadPermission(probePath: probePath);
    if (permitted && Platform.isAndroid) {
      await _ensureNotificationPermission();
    }
    return permitted;
  }

  Future<void> _ensureNotificationPermission() async {
    if (!Platform.isAndroid) return;
    try {
      if (!await Permission.notification.isGranted) {
        await Permission.notification.request();
      }
    } catch (e) {
      vlog('app', 'Notification permission request failed', e);
    }
  }

  Future<String?> pickAndAddLibraryFolder() async {
    final selectedDir = await _pickDirectoryPath();
    if (selectedDir == null) return null;
    if (selectedDir.startsWith('content://')) {
      _ref.read(scanStatusProvider.notifier).setStatus(
            const ScanStatus(
              error:
                  'This storage location cannot be read directly; choose a folder on internal storage.',
            ),
          );
      return null;
    }
    if (selectedDir.trim().isEmpty) return null;

    final normalized = p.normalize(selectedDir);
    final permitted = await _ensurePermissions(probePath: normalized);
    if (!permitted) {
      _ref.read(scanStatusProvider.notifier).setStatus(
            const ScanStatus(
              error: 'Audio storage permission is needed to scan local folders.',
              errorAction: ScanErrorAction.openSettings,
            ),
          );
      return null;
    }
    final rootId =
        sha1.convert(utf8.encode(normalized)).toString().substring(0, 16);
    final label = p.basename(normalized).isEmpty
        ? normalized
        : p.basename(normalized);

    final root = LibraryRoot(id: rootId, path: normalized, label: label);
    await _ref.read(vellumDatabaseProvider).upsertLibraryRoot(root);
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

  Future<bool> scanRoot(LibraryRoot root, {bool forceFullRescan = false}) =>
      _scanRoots([root], forceFullRescan: forceFullRescan);

  Future<void> rescanAll({bool forceFullRescan = false}) async {
    final roots = await _ref.read(vellumDatabaseProvider).getLibraryRoots();
    if (roots.isEmpty) return;
    await _scanRoots(roots, forceFullRescan: forceFullRescan);
  }

  Future<Set<String>> _bookIdsIn(List<LibraryRoot> roots) async {
    final db = _ref.read(vellumDatabaseProvider);
    return {
      for (final root in roots)
        ...(await db.getBookScanIndexForRoot(root.id)).keys,
    };
  }

  /// Scans [roots] as one scan with one result. A problem in one folder does
  /// not stop the others.
  Future<bool> _scanRoots(
    List<LibraryRoot> roots, {
    required bool forceFullRescan,
  }) async {
    while (_activeScan != null) {
      await _activeScan;
    }
    final completer = Completer<void>();
    _activeScan = completer.future;
    final status = _ref.read(scanStatusProvider.notifier);
    final errors = <String>[];
    var action = ScanErrorAction.retry;
    void fail(LibraryRoot root, String reason) =>
        errors.add(roots.length == 1 ? reason : '${root.label}: $reason');
    try {
      final before = await _bookIdsIn(roots);
      var found = 0;
      var recent = const <String>[];
      for (final root in roots) {
        try {
          if (!await _canRead(root)) {
            action = ScanErrorAction.openSettings;
            fail(
              root,
              'Storage permission is needed to read audiobooks. Grant Audio '
              'access in Settings and rescan.',
            );
            continue;
          }
          final foundBefore = found;
          var reported = 0;
          void report(int count, [String? title]) {
            // A book met early is reported again once it is saved.
            if (title != null && count > reported) {
              recent = [...recent.skip(math.max(0, recent.length - 7)), title];
            }
            reported = count;
            status.setStatus(
              ScanStatus(
                isScanning: true,
                booksFound: foundBefore + count,
                expectedBooks: before.isEmpty ? null : before.length,
                folder: root.label,
                recentBooks: recent,
              ),
            );
          }

          report(0);
          final db = _ref.read(vellumDatabaseProvider);
          final settings = await db.getSettings();
          final scanner = LibraryScanner(
            db: db,
            coverCacheDirPath: _ref.read(coverCacheDirProvider),
          );
          found += await scanner.scanRoot(
            root,
            cleanAlbumPrefixes: settings.cleanAlbumPrefixes,
            forceFullRescan: forceFullRescan,
            onProgress: (prog) => report(prog.booksFound, prog.currentPath),
          );
          final skipped = scanner.unreadableDirs;
          if (skipped.isNotEmpty) {
            fail(
              root,
              "Couldn't read everything in "
              '${skipped.map(p.basename).join(', ')}. '
              'Existing books there were left unchanged.',
            );
          }
        } catch (e) {
          vlog('scan', 'Scan of ${root.path} failed', e);
          final reason = e is FileSystemException && e.osError == null
              ? '${e.message}.'
              : '$e';
          fail(root, 'Scan failed: $reason');
        }
      }
      if (errors.isEmpty) {
        final after = await _bookIdsIn(roots);
        status.setStatus(
          ScanStatus(
            booksFound: found,
            expectedBooks: before.isEmpty ? null : before.length,
            recentBooks: recent,
            result: ScanResult(
              added: after.difference(before).length,
              removed: before.difference(after).length,
              total: after.length,
            ),
          ),
        );
      }
    } catch (e) {
      vlog('scan', 'Scan failed', e);
      errors.add('Scan failed: $e');
    } finally {
      if (errors.isNotEmpty) {
        status.setStatus(
          ScanStatus(error: errors.join('\n'), errorAction: action),
        );
      }
      _activeScan = null;
      completer.complete();
    }
    return errors.isEmpty;
  }

  Future<bool> _canRead(LibraryRoot root) async {
    final sampleFile = await _ref
        .read(vellumDatabaseProvider)
        .getSampleChapterPathForRoot(root.id);
    return _ensurePermissions(probePath: sampleFile ?? root.path);
  }

  void dismissScanError() =>
      _ref.read(scanStatusProvider.notifier).setStatus(const ScanStatus());

  Future<void> openPermissionSettings() async {
    dismissScanError();
    await openAppSettings();
  }

  Future<void> removeLibraryRoot(String rootId) async {
    await _ref.read(vellumDatabaseProvider).deleteLibraryRoot(rootId);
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
    final nonce = ++_bookmarkNonce;
    final id = sha1
        .convert(utf8.encode('$bookId|$chapterId|$globalPositionMs|$now|$nonce'))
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
  }

  Future<void> updateBookmarkNote(String bookmarkId, String note) =>
      _ref.read(vellumDatabaseProvider).updateBookmarkNote(bookmarkId, note.trim());

  Future<void> deleteBookmark(String bookmarkId) =>
      _ref.read(vellumDatabaseProvider).deleteBookmark(bookmarkId);

  Future<String?> pickCoverImage() async {
    final files = await FilePicker.pickFiles(type: FileType.image);
    if (files.isEmpty) return null;
    final path = files.first.path;
    if (path == null || path.trim().isEmpty) return null;
    return path;
  }

  String? _cleanOptionalText(String? value) =>
      (value != null && value.trim().isNotEmpty) ? value.trim() : null;

  String _coverExtOrDefault(String path) {
    final ext = p.extension(path).toLowerCase();
    return ext.isNotEmpty ? ext : '.jpg';
  }

  Future<String?> _resolveCustomCoverForBook(
    Book book,
    String? coverPath,
  ) async {
    if (coverPath == null ||
        coverPath.isEmpty ||
        coverPath == book.coverPath) {
      return coverPath;
    }
    final src = File(coverPath);
    if (!await src.exists()) return coverPath;

    return writeCachedCoverBytes(
      _ref.read(coverCacheDirProvider),
      book.id,
      await src.readAsBytes(),
      _coverExtOrDefault(coverPath),
    );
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
    final resolvedCoverPath = await _resolveCustomCoverForBook(book, coverPath);

    final cleanTitle = displayTitle.trim().isEmpty
        ? book.displayTitle
        : displayTitle.trim();
    final cleanAuthor = _cleanOptionalText(author);
    final cleanNarrator = _cleanOptionalText(narrator);
    final cleanSeries = _cleanOptionalText(seriesName);
    final cleanIndex = _cleanOptionalText(seriesIndex);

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
  }

  Future<void> updateMultipleBooksMetadata({
    required List<Book> books,
    bool updateAuthor = false,
    String? author,
    bool updateNarrator = false,
    String? narrator,
    bool updateSeriesName = false,
    String? seriesName,
    bool updateCover = false,
    String? coverPath,
    Map<String, String>? seriesIndicesByBookId,
  }) async {
    if (books.isEmpty) return;

    final db = _ref.read(vellumDatabaseProvider);
    final coverPathsByBookId = <String, String?>{};
    if (updateCover) {
      final src = (coverPath != null && coverPath.isNotEmpty)
          ? File(coverPath)
          : null;
      if (src != null && await src.exists()) {
        final bytes = await src.readAsBytes();
        final coverDir = _ref.read(coverCacheDirProvider);
        final ext = _coverExtOrDefault(coverPath!);
        for (final book in books) {
          coverPathsByBookId[book.id] = coverPath == book.coverPath
              ? coverPath
              : await writeCachedCoverBytes(coverDir, book.id, bytes, ext);
        }
      } else {
        for (final book in books) {
          coverPathsByBookId[book.id] = coverPath;
        }
      }
    }

    final patch = BookMetadataBatchPatch(
      updateAuthor: updateAuthor,
      author: updateAuthor ? _cleanOptionalText(author) : null,
      updateNarrator: updateNarrator,
      narrator: updateNarrator ? _cleanOptionalText(narrator) : null,
      updateSeriesName: updateSeriesName,
      seriesName: updateSeriesName ? _cleanOptionalText(seriesName) : null,
      updateCover: updateCover,
      coverPathsByBookId: coverPathsByBookId,
      seriesIndicesByBookId: seriesIndicesByBookId,
    );

    await db.updateBooksMetadataBatch(
      bookIds: [for (final b in books) b.id],
      patch: patch,
    );
  }

  Future<void> resetBookMetadata(Book book) =>
      resetMultipleBooksMetadata([book]);

  Future<void> resetMultipleBooksMetadata(List<Book> books) async {
    if (books.isEmpty) return;

    final db = _ref.read(vellumDatabaseProvider);
    await db.resetBooksMetadataFlags([for (final b in books) b.id]);

    final detailsList = <BookWithDetails>[];
    for (final book in books) {
      final details = await db.getBookWithDetails(book.id);
      if (details != null) detailsList.add(details);
    }
    if (detailsList.isEmpty) return;

    final settings = await db.getSettings();
    final scanner = LibraryScanner(
      db: db,
      coverCacheDirPath: _ref.read(coverCacheDirProvider),
    );
    final skipped = await scanner.reparseBooks(
      detailsList,
      cleanAlbumPrefixes: settings.cleanAlbumPrefixes,
    );
    if (skipped.isNotEmpty) {
      _ref.read(scanStatusProvider.notifier).setStatus(
            ScanStatus(
              error: "Couldn't re-read the files for ${skipped.join(', ')}, "
                  'so nothing was changed there. Check the files are available.',
            ),
          );
    }
  }

  Future<void> openAndPlayBook(
    BookWithDetails details, {
    bool autoPlay = true,
    int? startGlobalMs,
  }) async {
    if (autoPlay) {
      await _ensureNotificationPermission();
    }
    await _ref.read(audioHandlerProvider).openBook(
          details,
          autoPlay: autoPlay,
          overrideGlobalMs: startGlobalMs,
        );
  }
}

Future<String> resolveCoverCacheDir() async {
  final supportDir = await getApplicationSupportDirectory();
  return p.join(supportDir.path, 'covers');
}

Future<bool> _canOpenFileOrListDir(String path) async {
  try {
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.file) {
      final raf = await File(path).open();
      await raf.close();
      return true;
    }
    if (type == FileSystemEntityType.directory) {
      await for (final entity in Directory(path).list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          final ext = p.extension(entity.path).toLowerCase();
          if (AudioMetadataParser.supportedExtensions.contains(ext)) {
            final raf = await entity.open();
            await raf.close();
            return true;
          }
        }
      }
      return true;
    }
    return true;
  } on FileSystemException catch (e) {
    // EACCES (13) or EPERM (1) indicates Android Scoped Storage denial.
    final code = e.osError?.errorCode;
    if (code == 13 || code == 1) return false;
    // Not a permission problem; the scan or player reports the real error.
    vlog('app', 'Storage probe failed for $path', e);
    return true;
  } catch (e) {
    vlog('app', 'Storage probe failed for $path', e);
    return true;
  }
}

/// Ensures Vellum can read local audiobook files on Android using scoped
/// audio/storage permissions (without `MANAGE_EXTERNAL_STORAGE`), checking
/// existing grants first so background Android Auto playback never prompts.
Future<bool> ensureAndroidStorageReadPermission({String? probePath}) async {
  if (!Platform.isAndroid) return true;

  try {
    var hasMediaPerm =
        await Permission.audio.isGranted || await Permission.storage.isGranted;
    if (!hasMediaPerm) {
      hasMediaPerm = (await Permission.audio.request()).isGranted;
      if (!hasMediaPerm) {
        hasMediaPerm = (await Permission.storage.request()).isGranted;
      }
    }
    if (!hasMediaPerm) return false;
    if (probePath == null) return true;
    return await _canOpenFileOrListDir(probePath);
  } catch (e) {
    vlog('app', 'Storage permission check failed', e);
    return false;
  }
}
