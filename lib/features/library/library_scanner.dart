import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/db/vellum_database.dart';
import '../../core/models/audiobook.dart';
import '../../core/utils/debug_log.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/title_cleaner.dart';
import 'metadata_parser.dart';
import 'parsers/parser_utils.dart' show finalizeChapterDurations;

class ScanProgress {
  const ScanProgress({
    required this.booksFound,
    required this.currentPath,
  });

  final int booksFound;
  final String currentPath;
}

/// Writes [bytes] into [cacheDirPath] with a short content-hashed filename so
/// artwork updates get a fresh path without manual image cache eviction.
Future<String> writeCachedCoverBytes(
  String cacheDirPath,
  String bookId,
  List<int> bytes,
  String ext,
) async {
  final cacheDir = Directory(cacheDirPath);
  if (!await cacheDir.exists()) {
    await cacheDir.create(recursive: true);
  }
  final normalizedExt =
      ext.startsWith('.') ? ext.toLowerCase() : '.${ext.toLowerCase()}';
  final hash = sha1.convert(bytes).toString().substring(0, 8);
  final target = File(p.join(cacheDir.path, '${bookId}_$hash$normalizedExt'));
  if (!await target.exists()) {
    await target.writeAsBytes(bytes, flush: true);
  }
  return target.path;
}

class LibraryScanner {
  LibraryScanner({
    required this.db,
    required this.coverCacheDirPath,
    Future<ExtractedAudioMetadata> Function(String path)? readMetadata,
    Future<CueSheetData> Function(String path)? readCue,
  })  : _readMetadata = readMetadata ?? AudioMetadataParser.parseFile,
        _readCue = readCue ?? CueParser.parseFile;

  final VellumDatabase db;
  final String coverCacheDirPath;
  final Future<ExtractedAudioMetadata> Function(String path) _readMetadata;
  final Future<CueSheetData> Function(String path) _readCue;

  /// Folders from the last [scanRoot] that could not be fully read. Their
  /// existing books were left exactly as they were.
  Set<String> get unreadableDirs => Set.unmodifiable(_unreadableDirs);
  Set<String> _unreadableDirs = const {};

  static const _imageExts = {'.jpg', '.jpeg', '.png', '.webp'};
  static final _discDirRe = RegExp(
    r'^(cd|disc|disk|part|pt)\s*0*(\d+)$',
    caseSensitive: false,
  );
  static final _nonAlphaNumRe = RegExp(r'[^\p{L}\p{N}]', unicode: true);

  /// Books met while reading a folder of loose files but not saved yet, since
  /// every file has to be read before they can be grouped.
  int _sighted = 0;

  void _recordDiscoveredBook(
    Set<String>? discoveredBookIds,
    String bookId,
    String currentPath,
    void Function(ScanProgress)? onProgress,
  ) {
    if (discoveredBookIds == null) return;
    discoveredBookIds.add(bookId);
    onProgress?.call(
      ScanProgress(
        booksFound: discoveredBookIds.length + _sighted,
        currentPath: currentPath,
      ),
    );
  }

  String? _firstNonEmpty(Iterable<String?> values) {
    for (final v in values) {
      final trimmed = v?.trim();
      if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    }
    return null;
  }

  Future<int> scanRoot(
    LibraryRoot root, {
    required bool cleanAlbumPrefixes,
    bool forceFullRescan = false,
    void Function(ScanProgress)? onProgress,
  }) async {
    final dir = Directory(root.path);
    _unreadableDirs = const {};
    _sighted = 0;
    if (!await dir.exists()) {
      throw FileSystemException(
        'Folder not found, so its existing books were kept. Check that the '
        'drive, card or share is connected',
        root.path,
      );
    }

    final existingIndex = forceFullRescan
        ? const <String, ({String contentHash, String? coverPath})>{}
        : await db.getBookScanIndexForRoot(root.id);
    final discoveredBookIds = <String>{};
    final failedDirs = <String>{};
    _unreadableDirs = failedDirs;
    final ok = await _scanDirectory(
      dir,
      root: root,
      isRootDir: true,
      cleanAlbumPrefixes: cleanAlbumPrefixes,
      existingIndex: existingIndex,
      discoveredBookIds: discoveredBookIds,
      failedDirs: failedDirs,
      onProgress: onProgress,
    );
    if (!ok) {
      throw FileSystemException(
        'Could not list root library directory',
        root.path,
      );
    }

    // Deleting a book also deletes its progress and bookmarks, so never treat
    // "found nothing" as "everything was removed": an empty-looking root is far
    // more likely to be an unmounted card, a disconnected share, or lost media
    // access than a deliberately emptied library.
    if (discoveredBookIds.isEmpty && await db.countBooksForRoot(root.id) > 0) {
      // Already explained by unreadable folders, which the caller reports.
      if (failedDirs.isNotEmpty) return 0;
      throw FileSystemException(
        'No audiobooks found, so your existing books, progress and bookmarks '
        'were kept. Check the folder is available, or remove it from the library',
        root.path,
      );
    }

    // Books inside folders that could not be listed are kept as-is.
    await db.deleteMissingBooksForRoot(
      root.id,
      discoveredBookIds,
      protectedDirs: failedDirs,
    );
    await _pruneOrphanedCachedCovers();
    await db.updateLibraryRootScanned(
      root.id,
      DateTime.now().millisecondsSinceEpoch,
    );
    return discoveredBookIds.length;
  }

  /// Re-reads file tags and sidecar/embedded artwork for only [books], avoiding
  /// a full root directory walk or wiping `content_hash`.
  ///
  /// Books whose files can't all be read are left unchanged, since saving a
  /// partial read would drop their chapters. Returns the titles skipped.
  Future<List<String>> reparseBooks(
    List<BookWithDetails> books, {
    required bool cleanAlbumPrefixes,
  }) async {
    final skipped = <String>[];
    for (final details in books) {
      try {
        await _reparseBook(details, cleanAlbumPrefixes: cleanAlbumPrefixes);
      } on Exception catch (e) {
        vlog('scan', 'Could not re-read "${details.book.displayTitle}"', e);
        skipped.add(details.book.displayTitle);
      }
    }
    await _pruneOrphanedCachedCovers();
    return skipped;
  }

  Future<void> _reparseBook(
    BookWithDetails details, {
    required bool cleanAlbumPrefixes,
  }) async {
    final book = details.book;
    final seenPaths = <String>{};
    final audioFiles = <File>[];
    final discByPath = <String, int?>{};
    for (final ch in details.chapters) {
      if (seenPaths.add(ch.filePath)) {
        final file = File(ch.filePath);
        if (!await file.exists()) {
          throw FileSystemException('Audio file is missing', ch.filePath);
        }
        audioFiles.add(file);
        discByPath[ch.filePath] = ch.discNum;
      }
    }
    if (audioFiles.isEmpty) return;

    final bookDir = Directory(book.folderPath);
    final cueFiles = <File>[];
    final imageFiles = <File>[];
    var folderAudioCount = 0;
    final imageDirs = {
      bookDir.path,
      for (final f in audioFiles) p.dirname(f.path),
    };
    for (final dirPath in imageDirs) {
      await for (final entity in Directory(dirPath).list(followLinks: false)) {
        if (entity is! File) continue;
        final ext = p.extension(entity.path).toLowerCase();
        if (_imageExts.contains(ext)) {
          imageFiles.add(entity);
        } else if (dirPath == bookDir.path) {
          if (ext == '.cue') {
            cueFiles.add(entity);
          } else if (AudioMetadataParser.isSupportedAudioFile(entity.path)) {
            folderAudioCount++;
          }
        }
      }
    }

    final root = LibraryRoot(
      id: book.rootId,
      path: book.folderPath,
      label: p.basename(book.folderPath),
    );

    if (book.formatKind == AudiobookFormat.cueSheet) {
      File? matchingCue;
      CueSheetData? cueData;
      for (final cue in cueFiles) {
        if (_stableId('${book.rootId}|cue|${cue.path}') == book.id) {
          // If this throws, the book is skipped rather than re-saved as a
          // single file, which would discard its chapters.
          cueData = await _readCue(cue.path);
          matchingCue = cue;
          break;
        }
      }
      if (matchingCue != null && cueData != null) {
        final pairedAudio = audioFiles.first;
        final hash = await _computeContentHash(
          [pairedAudio, matchingCue, ...imageFiles],
          cleanAlbumPrefixes: cleanAlbumPrefixes,
        );
        await _saveCueBook(
          rootId: book.rootId,
          dir: bookDir,
          cueFile: matchingCue,
          initialCue: cueData,
          pairedAudio: pairedAudio,
          cueBookId: book.id,
          cueContentHash: hash,
          imageFiles: imageFiles,
          cleanAlbumPrefixes: cleanAlbumPrefixes,
          isSharedFolder: cueFiles.length > 1 || folderAudioCount > 1,
        );
        return;
      }
    }

    if (audioFiles.length == 1 && book.formatKind != AudiobookFormat.multiFile) {
      final track = _ScannedTrack(
        file: audioFiles.first,
        meta: await _readMetadata(audioFiles.first.path),
      );
      await _saveSingleFileBook(
        root: root,
        bookDir: bookDir,
        track: track,
        bookIdOverride: book.id,
        imageFiles: imageFiles,
        cleanAlbumPrefixes: cleanAlbumPrefixes,
        isSharedFolder: folderAudioCount > 1,
      );
    } else {
      final tracks = [
        for (final file in audioFiles)
          _ScannedTrack(
            file: file,
            meta: await _readMetadata(file.path),
            discOverride: discByPath[file.path],
          ),
      ];
      await _saveMultiFileBook(
        root: root,
        bookDir: bookDir,
        tracks: tracks,
        bookIdOverride: book.id,
        imageFiles: imageFiles,
        cleanAlbumPrefixes: cleanAlbumPrefixes,
        isSharedFolder: folderAudioCount > audioFiles.length,
      );
    }
  }

  Future<void> _pruneOrphanedCachedCovers() async {
    final cacheDir = Directory(coverCacheDirPath);
    if (!await cacheDir.exists()) return;
    final activeCoverPaths = await db.getAllBookCoverPaths();
    try {
      await for (final entity in cacheDir.list(followLinks: false)) {
        if (entity is File && !activeCoverPaths.contains(entity.path)) {
          try {
            await entity.delete();
          } catch (e) {
            vlog('scan', 'Could not delete old cover ${entity.path}', e);
          }
        }
      }
    } catch (e) {
      vlog('scan', 'Could not clean up the cover cache', e);
    }
  }

  /// Reads tags for [file], or returns null and marks [dir] as failed when the
  /// file can't be read, so its book is neither overwritten nor deleted.
  Future<ExtractedAudioMetadata?> _readMetaOrProtect(
    File file,
    Directory dir,
    Set<String> failedDirs,
  ) async {
    try {
      return await _readMetadata(file.path);
    } on UnreadableAudioFileException catch (e) {
      vlog('scan', 'Skipped unreadable audio file', e);
      failedDirs.add(dir.path);
      return null;
    }
  }

  Future<bool> _scanDirectory(
    Directory dir, {
    required LibraryRoot root,
    bool isRootDir = false,
    required bool cleanAlbumPrefixes,
    required Map<String, ({String contentHash, String? coverPath})>
        existingIndex,
    required Set<String> discoveredBookIds,
    required Set<String> failedDirs,
    void Function(ScanProgress)? onProgress,
  }) async {
    List<FileSystemEntity> entries;
    try {
      entries = await dir.list(followLinks: false).toList();
    } catch (e) {
      vlog('scan', 'Could not list ${dir.path}', e);
      if (isRootDir) return false;
      // Keep going, but protect every book under this folder from deletion.
      failedDirs.add(dir.path);
      return true;
    }

    final audioFiles = <File>[];
    final cueFiles = <File>[];
    final imageFiles = <File>[];
    final subDirs = <Directory>[];

    for (final entity in entries) {
      if (entity is Directory) {
        final name = p.basename(entity.path);
        if (!name.startsWith('.')) {
          subDirs.add(entity);
        }
      } else if (entity is File) {
        final ext = p.extension(entity.path).toLowerCase();
        if (AudioMetadataParser.isSupportedAudioFile(entity.path)) {
          audioFiles.add(entity);
        } else if (ext == '.cue') {
          cueFiles.add(entity);
        } else if (_imageExts.contains(ext)) {
          imageFiles.add(entity);
        }
      }
    }

    final consumedAudioPaths = <String>{};

    // 1. Handle .cue sheet paired books first
    for (final cueFile in cueFiles) {
      CueSheetData initialCue;
      try {
        initialCue = await _readCue(cueFile.path);
      } catch (e) {
        vlog('scan', 'Skipped unreadable CUE sheet ${cueFile.path}', e);
        // Keep the existing CUE book, and don't import its audio as a second,
        // chapterless book. Without the sheet, only a matching name says which
        // file that is; otherwise hold back the whole folder.
        failedDirs.add(dir.path);
        final stem = p.basenameWithoutExtension(cueFile.path).toLowerCase();
        final paired = audioFiles.where(
          (f) => p.basenameWithoutExtension(f.path).toLowerCase() == stem,
        );
        consumedAudioPaths.addAll(
          (paired.isEmpty ? audioFiles : paired).map((f) => f.path),
        );
        continue;
      }
      File? pairedAudio;
      if (initialCue.targetAudioFileName != null) {
        final candidate =
            File(p.join(dir.path, initialCue.targetAudioFileName!));
        if (await candidate.exists()) {
          pairedAudio = candidate;
        }
      }
      if (pairedAudio == null) {
        final cueStem = p.basenameWithoutExtension(cueFile.path).toLowerCase();
        for (final af in audioFiles) {
          if (p.basenameWithoutExtension(af.path).toLowerCase() == cueStem) {
            pairedAudio = af;
            break;
          }
        }
      }
      if (pairedAudio == null) continue;

      consumedAudioPaths.add(pairedAudio.path);
      final cueBookId = _stableId('${root.id}|cue|${cueFile.path}');
      final cueContentHash = await _computeContentHash(
        [pairedAudio, cueFile, ...imageFiles],
        cleanAlbumPrefixes: cleanAlbumPrefixes,
      );
      if (await _canSkipBook(cueBookId, cueContentHash, existingIndex)) {
        _recordDiscoveredBook(
          discoveredBookIds,
          cueBookId,
          p.basenameWithoutExtension(cueFile.path),
          onProgress,
        );
        continue;
      }

      final meta = await _readMetaOrProtect(pairedAudio, dir, failedDirs);
      if (meta == null) continue;
      await _saveCueBook(
        rootId: root.id,
        dir: dir,
        cueFile: cueFile,
        initialCue: initialCue,
        pairedAudio: pairedAudio,
        cueBookId: cueBookId,
        cueContentHash: cueContentHash,
        imageFiles: imageFiles,
        cleanAlbumPrefixes: cleanAlbumPrefixes,
        isSharedFolder: cueFiles.length > 1 || audioFiles.length > 1,
        discoveredBookIds: discoveredBookIds,
        onProgress: onProgress,
        parsedMeta: meta,
      );
    }

    // 2. Check if subdirectories are disc folders (CD1, CD2, Disc 1, etc.)
    final discDirs = <Directory>[];
    final regularSubDirs = <Directory>[];
    for (final sub in subDirs) {
      if (_discDirRe.hasMatch(p.basename(sub.path))) {
        discDirs.add(sub);
      } else {
        regularSubDirs.add(sub);
      }
    }

    final remainingAudio = audioFiles
        .where((f) => !consumedAudioPaths.contains(f.path))
        .toList();

    final hasCueSibling = consumedAudioPaths.isNotEmpty;

    if (discDirs.isNotEmpty && remainingAudio.isEmpty && !hasCueSibling) {
      // Collect multi-disc tracks into one book for this folder.
      discDirs.sort((a, b) => naturalCompare(p.basename(a.path), p.basename(b.path)));
      final discAudioEntries = <(File file, int? disc)>[];
      final discImages = <File>[...imageFiles];
      var discListingFailed = false;

      for (final discDir in discDirs) {
        final discMatch = _discDirRe.firstMatch(p.basename(discDir.path));
        final inferredDisc = int.tryParse(discMatch?.group(2) ?? '');
        try {
          await for (final entity in discDir.list(followLinks: false)) {
            if (entity is File) {
              final ext = p.extension(entity.path).toLowerCase();
              if (AudioMetadataParser.isSupportedAudioFile(entity.path)) {
                discAudioEntries.add((entity, inferredDisc));
              } else if (_imageExts.contains(ext)) {
                discImages.add(entity);
              }
            }
          }
        } catch (e) {
          vlog('scan', 'Could not list disc folder ${discDir.path}', e);
          discListingFailed = true;
        }
      }

      if (discListingFailed) {
        // A partial track list would overwrite the book with missing discs.
        // Leave the existing book untouched until every disc can be read.
        failedDirs.add(dir.path);
      } else if (discAudioEntries.isNotEmpty) {
        final discBookId = _stableId('${root.id}|dir|${dir.path}');
        final discHash = await _computeContentHash(
          [
            for (final e in discAudioEntries) e.$1,
            ...discImages,
          ],
          cleanAlbumPrefixes: cleanAlbumPrefixes,
        );
        if (await _canSkipBook(discBookId, discHash, existingIndex)) {
          _recordDiscoveredBook(
            discoveredBookIds,
            discBookId,
            p.basename(dir.path),
            onProgress,
          );
        } else {
          final multiDiscTracks = <_ScannedTrack>[];
          var allRead = true;
          for (final entry in discAudioEntries) {
            final meta = await _readMetaOrProtect(entry.$1, dir, failedDirs);
            if (meta == null) {
              allRead = false;
              break;
            }
            multiDiscTracks.add(
              _ScannedTrack(
                file: entry.$1,
                meta: meta,
                discOverride: meta.discNumber ?? entry.$2,
              ),
            );
          }
          if (allRead) {
            await _saveMultiFileBook(
              root: root,
              bookDir: dir,
              tracks: multiDiscTracks,
              imageFiles: discImages,
              cleanAlbumPrefixes: cleanAlbumPrefixes,
              contentHashOverride: discHash,
              isSharedFolder: false,
              discoveredBookIds: discoveredBookIds,
              onProgress: onProgress,
            );
          }
        }
      }
    } else if (remainingAudio.isNotEmpty) {
      final dirBookId = _stableId('${root.id}|dir|${dir.path}');
      final allNonM4b = remainingAudio.every(
        (f) => p.extension(f.path).toLowerCase() != '.m4b',
      );
      final wholeFolderHash = remainingAudio.length > 1 && allNonM4b
          ? await _computeContentHash(
              [...remainingAudio, ...imageFiles],
              cleanAlbumPrefixes: cleanAlbumPrefixes,
            )
          : null;

      if (wholeFolderHash != null &&
          await _canSkipBook(dirBookId, wholeFolderHash, existingIndex)) {
        _recordDiscoveredBook(
          discoveredBookIds,
          dirBookId,
          p.basename(dir.path),
          onProgress,
        );
      } else if (remainingAudio.length == 1) {
        final file = remainingAudio.first;
        final singleBookId = _stableId('${root.id}|file|${file.path}');
        final singleHash = await _computeContentHash(
          [file, ...imageFiles],
          cleanAlbumPrefixes: cleanAlbumPrefixes,
        );
        if (await _canSkipBook(singleBookId, singleHash, existingIndex)) {
          _recordDiscoveredBook(
            discoveredBookIds,
            singleBookId,
            p.basenameWithoutExtension(file.path),
            onProgress,
          );
        } else {
          final meta = await _readMetaOrProtect(file, dir, failedDirs);
          if (meta != null) {
            await _saveSingleFileBook(
              root: root,
              bookDir: dir,
              track: _ScannedTrack(file: file, meta: meta),
              imageFiles: imageFiles,
              cleanAlbumPrefixes: cleanAlbumPrefixes,
              contentHashOverride: singleHash,
              isSharedFolder: hasCueSibling,
              discoveredBookIds: discoveredBookIds,
              onProgress: onProgress,
            );
          }
        }
      } else {
        // .m4b files are books of their own and are checked one by one below.
        final loose = [
          for (final f in remainingAudio)
            if (p.extension(f.path).toLowerCase() != '.m4b') f,
        ];
        final unchanged = await _unchangedLooseBooks(
          root: root,
          dir: dir,
          loose: loose,
          imageFiles: imageFiles,
          cleanAlbumPrefixes: cleanAlbumPrefixes,
          existingIndex: existingIndex,
        );
        for (final book in unchanged) {
          _recordDiscoveredBook(
            discoveredBookIds,
            book.bookId,
            book.title,
            onProgress,
          );
        }
        final unchangedPaths = {for (final book in unchanged) ...book.files};

        final multiFileCandidates = <_ScannedTrack>[];
        String albumOf(_ScannedTrack t) {
          final album = t.meta.album?.trim() ?? '';
          return album.isEmpty ? p.basename(dir.path) : album;
        }

        final sightedAlbums = <String>{};
        var sawStandalone = false;
        var partUnreadable = false;
        for (final file in remainingAudio) {
          if (unchangedPaths.contains(file.path)) continue;
          final ext = p.extension(file.path).toLowerCase();
          final singleBookId = _stableId('${root.id}|file|${file.path}');
          String? singleHash;
          if (ext == '.m4b') {
            singleHash = await _computeContentHash(
              [file, ...imageFiles],
              cleanAlbumPrefixes: cleanAlbumPrefixes,
            );
            if (await _canSkipBook(singleBookId, singleHash, existingIndex)) {
              sawStandalone = true;
              _recordDiscoveredBook(
                discoveredBookIds,
                singleBookId,
                p.basenameWithoutExtension(file.path),
                onProgress,
              );
              continue;
            }
          }

          final meta = await _readMetaOrProtect(file, dir, failedDirs);
          if (meta == null) {
            if (ext == '.m4b') {
              sawStandalone = true;
            } else {
              partUnreadable = true;
            }
            continue;
          }
          final track = _ScannedTrack(file: file, meta: meta);
          if (track.meta.chapters.isNotEmpty || ext == '.m4b') {
            sawStandalone = true;
            singleHash ??= await _computeContentHash(
              [file, ...imageFiles],
              cleanAlbumPrefixes: cleanAlbumPrefixes,
            );
            if (await _canSkipBook(singleBookId, singleHash, existingIndex)) {
              _recordDiscoveredBook(
                discoveredBookIds,
                singleBookId,
                p.basenameWithoutExtension(file.path),
                onProgress,
              );
            } else {
              await _saveSingleFileBook(
                root: root,
                bookDir: dir,
                track: track,
                imageFiles: imageFiles,
                cleanAlbumPrefixes: cleanAlbumPrefixes,
                contentHashOverride: singleHash,
                isSharedFolder: true,
                discoveredBookIds: discoveredBookIds,
                onProgress: onProgress,
              );
            }
          } else {
            multiFileCandidates.add(track);
            final album = albumOf(track);
            if (sightedAlbums.add(album)) {
              _sighted++;
              onProgress?.call(
                ScanProgress(
                  booksFound: discoveredBookIds.length + _sighted,
                  currentPath: parseBookTitle(
                    album,
                    cleanPrefixes: cleanAlbumPrefixes,
                  ).displayTitle,
                ),
              );
            }
          }
        }

        // With a part unreadable we can't tell which book it belongs to, so
        // saving would drop chapters or split the book. Leave them untouched.
        if (partUnreadable) _sighted -= sightedAlbums.length;
        if (multiFileCandidates.isNotEmpty && !partUnreadable) {
          // Group by Album tag if multiple distinct albums live in the same folder.
          final byAlbum = <String, List<_ScannedTrack>>{};
          for (final t in multiFileCandidates) {
            (byAlbum[albumOf(t)] ??= []).add(t);
          }

          if (byAlbum.length == 1 && !sawStandalone) {
            _sighted--;
            await _saveMultiFileBook(
              root: root,
              bookDir: dir,
              tracks: multiFileCandidates,
              imageFiles: imageFiles,
              cleanAlbumPrefixes: cleanAlbumPrefixes,
              contentHashOverride: wholeFolderHash,
              isSharedFolder: hasCueSibling,
              discoveredBookIds: discoveredBookIds,
              onProgress: onProgress,
            );
          } else {
            for (final entry in byAlbum.entries) {
              _sighted--;
              final albumSuffix = entry.key;
              final albumBookId =
                  _stableId('${root.id}|dir|${dir.path}|$albumSuffix');
              final albumHash = await _computeContentHash(
                [
                  for (final t in entry.value) t.file,
                  ...imageFiles,
                ],
                cleanAlbumPrefixes: cleanAlbumPrefixes,
              );
              if (await _canSkipBook(albumBookId, albumHash, existingIndex)) {
                _recordDiscoveredBook(
                  discoveredBookIds,
                  albumBookId,
                  entry.key,
                  onProgress,
                );
                continue;
              }
              await _saveMultiFileBook(
                root: root,
                bookDir: dir,
                tracks: entry.value,
                imageFiles: imageFiles,
                albumKeySuffix: albumSuffix,
                cleanAlbumPrefixes: cleanAlbumPrefixes,
                contentHashOverride: albumHash,
                isSharedFolder: byAlbum.length > 1 || sawStandalone || hasCueSibling,
                discoveredBookIds: discoveredBookIds,
                onProgress: onProgress,
              );
            }
          }
        }
      }
      if (discDirs.isNotEmpty) {
        regularSubDirs.addAll(discDirs);
      }
    } else if (discDirs.isNotEmpty) {
      regularSubDirs.addAll(discDirs);
    }

    // 3. Recurse into non-disc subdirectories
    for (final sub in regularSubDirs) {
      await _scanDirectory(
        sub,
        root: root,
        cleanAlbumPrefixes: cleanAlbumPrefixes,
        existingIndex: existingIndex,
        discoveredBookIds: discoveredBookIds,
        failedDirs: failedDirs,
        onProgress: onProgress,
      );
    }
    return true;
  }

  Future<void> _saveCueBook({
    required String rootId,
    required Directory dir,
    required File cueFile,
    required CueSheetData initialCue,
    required File pairedAudio,
    required String cueBookId,
    required String cueContentHash,
    required List<File> imageFiles,
    required bool cleanAlbumPrefixes,
    required bool isSharedFolder,
    Set<String>? discoveredBookIds,
    void Function(ScanProgress)? onProgress,
    ExtractedAudioMetadata? parsedMeta,
  }) async {
    final meta =
        parsedMeta ?? await _readMetadata(pairedAudio.path);
    final cueChapters = meta.durationMs > 0
        ? finalizeChapterDurations(
            [
              for (final ch in initialCue.chapters)
                (ch.startOffsetMs, ch.title),
            ],
            meta.durationMs,
          )
        : initialCue.chapters;
    if (cueChapters.isEmpty) return;

    final rawAlbum = initialCue.albumTitle ??
        meta.album ??
        p.basenameWithoutExtension(pairedAudio.path);
    final parsed = parseBookTitle(rawAlbum, cleanPrefixes: cleanAlbumPrefixes);
    final coverPath = await _resolveCover(
      bookId: cueBookId,
      rawAlbum: rawAlbum,
      displayTitle: parsed.displayTitle,
      folderName: p.basename(dir.path),
      audioStem: p.basenameWithoutExtension(pairedAudio.path),
      imageFiles: imageFiles,
      embeddedBytes: meta.coverBytes,
      embeddedExt: meta.coverExtension,
      isSharedFolder: isSharedFolder,
    );

    final totalMs = meta.durationMs > 0
        ? meta.durationMs
        : cueChapters.fold<int>(0, (s, c) => s + c.durationMs);
    final chapters = [
      for (var i = 0; i < cueChapters.length; i++)
        Chapter(
          id: _stableId('$cueBookId|ch|$i'),
          bookId: cueBookId,
          indexNum: i,
          title: cueChapters[i].title,
          filePath: pairedAudio.path,
          startOffsetMs: cueChapters[i].startOffsetMs,
          durationMs: cueChapters[i].durationMs,
          trackNum: i + 1,
        ),
    ];

    final credits = _resolveCredits(
      albumArtist: meta.albumArtist,
      artist: meta.artist,
      composer: meta.composer,
      explicitNarrator: meta.narrator,
      cuePerformer: initialCue.performer,
    );

    final book = Book(
      id: cueBookId,
      rootId: rootId,
      rawAlbum: rawAlbum,
      displayTitle: parsed.displayTitle,
      author: credits.author,
      narrator: credits.narrator,
      seriesName: _firstNonEmpty([meta.seriesName]) ?? parsed.seriesName,
      seriesIndex: _firstNonEmpty([meta.seriesIndex]) ?? parsed.seriesIndex,
      folderPath: dir.path,
      coverPath: coverPath,
      totalDurationMs: totalMs,
      formatKind: AudiobookFormat.cueSheet,
      contentHash: cueContentHash,
      addedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await db.upsertScannedBook(book, chapters);
    _recordDiscoveredBook(
      discoveredBookIds,
      cueBookId,
      book.displayTitle,
      onProgress,
    );
  }

  Future<void> _saveSingleFileBook({
    required LibraryRoot root,
    required Directory bookDir,
    required _ScannedTrack track,
    required List<File> imageFiles,
    required bool cleanAlbumPrefixes,
    String? bookIdOverride,
    String? contentHashOverride,
    required bool isSharedFolder,
    Set<String>? discoveredBookIds,
    void Function(ScanProgress)? onProgress,
  }) async {
    final meta = track.meta;
    final ext = p.extension(track.file.path).toLowerCase();
    final fallbackTitle = p.basenameWithoutExtension(track.file.path);
    final rawAlbum = (meta.album?.trim().isNotEmpty == true)
        ? meta.album!.trim()
        : ((meta.title?.trim().isNotEmpty == true)
            ? meta.title!.trim()
            : fallbackTitle);
    final parsed = parseBookTitle(rawAlbum, cleanPrefixes: cleanAlbumPrefixes);
    final bookId = bookIdOverride ?? _stableId('${root.id}|file|${track.file.path}');

    final coverPath = await _resolveCover(
      bookId: bookId,
      rawAlbum: rawAlbum,
      displayTitle: parsed.displayTitle,
      folderName: p.basename(bookDir.path),
      audioStem: fallbackTitle,
      imageFiles: imageFiles,
      embeddedBytes: meta.coverBytes,
      embeddedExt: meta.coverExtension,
      isSharedFolder: isSharedFolder,
    );

    final formatKind = switch (ext) {
      '.m4b' || '.m4a' || '.mp4'
          when meta.chapters.isNotEmpty || ext == '.m4b' =>
        AudiobookFormat.m4b,
      '.mp3' when meta.chapters.isNotEmpty => AudiobookFormat.id3Chap,
      '.flac' || '.ogg' || '.opus' when meta.chapters.isNotEmpty =>
        AudiobookFormat.vorbisChap,
      _ => AudiobookFormat.singleFile,
    };

    final chapters = meta.chapters.isNotEmpty
        ? [
            for (var i = 0; i < meta.chapters.length; i++)
              Chapter(
                id: _stableId('$bookId|ch|$i'),
                bookId: bookId,
                indexNum: i,
                title: meta.chapters[i].title,
                filePath: track.file.path,
                startOffsetMs: meta.chapters[i].startOffsetMs,
                durationMs: meta.chapters[i].durationMs,
                trackNum: i + 1,
              ),
          ]
        : [
            Chapter(
              id: _stableId('$bookId|ch|0'),
              bookId: bookId,
              indexNum: 0,
              title: (meta.title?.trim().isNotEmpty == true)
                  ? meta.title!.trim()
                  : parsed.displayTitle,
              filePath: track.file.path,
              startOffsetMs: 0,
              durationMs: meta.durationMs,
              trackNum: 1,
            ),
          ];

    final totalMs = meta.durationMs > 0
        ? meta.durationMs
        : chapters.fold<int>(0, (s, c) => s + c.durationMs);

    final credits = _resolveCredits(
      albumArtist: meta.albumArtist,
      artist: meta.artist,
      composer: meta.composer,
      explicitNarrator: meta.narrator,
    );
    final contentHash = contentHashOverride ??
        await _computeContentHash(
          [track.file, ...imageFiles],
          cleanAlbumPrefixes: cleanAlbumPrefixes,
        );

    final resolvedSeriesName = (meta.seriesName?.trim().isNotEmpty == true)
        ? meta.seriesName!.trim()
        : parsed.seriesName;
    final resolvedSeriesIndex = (meta.seriesIndex?.trim().isNotEmpty == true)
        ? meta.seriesIndex!.trim()
        : parsed.seriesIndex;

    final book = Book(
      id: bookId,
      rootId: root.id,
      rawAlbum: rawAlbum,
      displayTitle: parsed.displayTitle,
      author: credits.author,
      narrator: credits.narrator,
      seriesName: resolvedSeriesName,
      seriesIndex: resolvedSeriesIndex,
      folderPath: bookDir.path,
      coverPath: coverPath,
      totalDurationMs: totalMs,
      formatKind: formatKind,
      contentHash: contentHash,
      addedAtMs: DateTime.now().millisecondsSinceEpoch,
    );

    await db.upsertScannedBook(book, chapters);
    _recordDiscoveredBook(
      discoveredBookIds,
      bookId,
      book.displayTitle,
      onProgress,
    );
  }

  Future<void> _saveMultiFileBook({
    required LibraryRoot root,
    required Directory bookDir,
    required List<_ScannedTrack> tracks,
    required List<File> imageFiles,
    String? albumKeySuffix,
    String? bookIdOverride,
    required bool cleanAlbumPrefixes,
    String? contentHashOverride,
    required bool isSharedFolder,
    Set<String>? discoveredBookIds,
    void Function(ScanProgress)? onProgress,
  }) async {
    tracks.sort((a, b) {
      final discA = a.discOverride ?? a.meta.discNumber ?? 0;
      final discB = b.discOverride ?? b.meta.discNumber ?? 0;
      if (discA != discB) return discA.compareTo(discB);

      final trkA = a.meta.trackNumber;
      final trkB = b.meta.trackNumber;
      if (trkA != null && trkB != null) {
        if (trkA != trkB) return trkA.compareTo(trkB);
      } else if (trkA != null || trkB != null) {
        return trkA != null ? -1 : 1;
      }
      return naturalCompare(
        p.basename(a.file.path),
        p.basename(b.file.path),
      );
    });

    final firstMeta = tracks
        .map((t) => t.meta)
        .firstWhere(
          (m) => m.album?.trim().isNotEmpty == true,
          orElse: () => tracks.first.meta,
        );

    final rawAlbum = (firstMeta.album?.trim().isNotEmpty == true)
        ? firstMeta.album!.trim()
        : p.basename(bookDir.path);
    final parsed = parseBookTitle(rawAlbum, cleanPrefixes: cleanAlbumPrefixes);

    final idSource = albumKeySuffix == null
        ? '${root.id}|dir|${bookDir.path}'
        : '${root.id}|dir|${bookDir.path}|$albumKeySuffix';
    final bookId = bookIdOverride ?? _stableId(idSource);

    final coverTrack = tracks.firstWhere(
      (t) => t.meta.coverBytes != null,
      orElse: () => tracks.first,
    );

    final coverPath = await _resolveCover(
      bookId: bookId,
      rawAlbum: rawAlbum,
      displayTitle: parsed.displayTitle,
      folderName: p.basename(bookDir.path),
      audioStem: null,
      imageFiles: imageFiles,
      embeddedBytes: coverTrack.meta.coverBytes,
      embeddedExt: coverTrack.meta.coverExtension,
      isSharedFolder: isSharedFolder,
    );

    final chapters = <Chapter>[];
    for (var i = 0; i < tracks.length; i++) {
      final t = tracks[i];
      final rawTitle = t.meta.title?.trim();
      final chapterTitle = (rawTitle != null && rawTitle.isNotEmpty)
          ? rawTitle
          : p.basenameWithoutExtension(t.file.path);
      chapters.add(
        Chapter(
          id: _stableId('$bookId|ch|${t.file.path}'),
          bookId: bookId,
          indexNum: i,
          title: chapterTitle,
          filePath: t.file.path,
          startOffsetMs: 0,
          durationMs: t.meta.durationMs,
          trackNum: t.meta.trackNumber ?? (i + 1),
          discNum: t.discOverride ?? t.meta.discNumber,
        ),
      );
    }

    final totalMs = chapters.fold<int>(0, (s, c) => s + c.durationMs);
    final credits = _resolveCredits(
      albumArtist: _firstNonEmpty(tracks.map((t) => t.meta.albumArtist)),
      artist: _firstNonEmpty(tracks.map((t) => t.meta.artist)),
      composer: _firstNonEmpty(tracks.map((t) => t.meta.composer)),
      explicitNarrator: _firstNonEmpty(tracks.map((t) => t.meta.narrator)),
    );
    final metaSeriesName = _firstNonEmpty(tracks.map((t) => t.meta.seriesName));
    final metaSeriesIndex =
        _firstNonEmpty(tracks.map((t) => t.meta.seriesIndex));
    final contentHash = contentHashOverride ??
        await _computeContentHash(
          [
            for (final t in tracks) t.file,
            ...imageFiles,
          ],
          cleanAlbumPrefixes: cleanAlbumPrefixes,
        );

    final book = Book(
      id: bookId,
      rootId: root.id,
      rawAlbum: rawAlbum,
      displayTitle: parsed.displayTitle,
      author: credits.author,
      narrator: credits.narrator,
      seriesName: metaSeriesName ?? parsed.seriesName,
      seriesIndex: metaSeriesIndex ?? parsed.seriesIndex,
      folderPath: bookDir.path,
      coverPath: coverPath,
      totalDurationMs: totalMs,
      formatKind: AudiobookFormat.multiFile,
      contentHash: contentHash,
      addedAtMs: DateTime.now().millisecondsSinceEpoch,
    );

    await db.upsertScannedBook(book, chapters);
    _recordDiscoveredBook(
      discoveredBookIds,
      bookId,
      book.displayTitle,
      onProgress,
    );
  }

  /// Resolves cover artwork in priority order:
  /// 1. Sidecar image matching book/album/folder/file name (e.g. `<BookName>.jpg`)
  /// 2. Standard sidecar names (`cover.jpg`, `folder.jpg`, `front.jpg`, etc.)
  /// 3. Embedded audio artwork cached locally
  /// 4. Any remaining image file in the folder
  Future<String?> _resolveCover({
    required String bookId,
    required String rawAlbum,
    required String displayTitle,
    required String folderName,
    required String? audioStem,
    required List<File> imageFiles,
    required List<int>? embeddedBytes,
    required String? embeddedExt,
    required bool isSharedFolder,
  }) async {
    String norm(String s) => s.toLowerCase().replaceAll(_nonAlphaNumRe, '');

    final titleKeys = <String>{
      norm(rawAlbum),
      norm(displayTitle),
      if (!isSharedFolder) norm(folderName),
      if (audioStem != null) norm(audioStem),
    }..removeWhere((s) => s.isEmpty);

    // 1. Named sidecar image matching book/album/file name
    for (final img in imageFiles) {
      final stemNorm = norm(p.basenameWithoutExtension(img.path));
      if (titleKeys.contains(stemNorm)) {
        return img.path;
      }
    }

    // 2. Standard sidecar filenames (only before embedded art for dedicated folders)
    const standardNames = {'cover', 'folder', 'front', 'albumart', 'poster'};
    if (!isSharedFolder) {
      for (final img in imageFiles) {
        final stemLower = p.basenameWithoutExtension(img.path).toLowerCase();
        if (standardNames.contains(stemLower)) {
          return img.path;
        }
      }
    }

    // 3. Embedded artwork cached in app support dir
    if (embeddedBytes != null && embeddedBytes.isNotEmpty) {
      return writeCachedCoverBytes(
        coverCacheDirPath,
        bookId,
        embeddedBytes,
        embeddedExt ?? 'jpg',
      );
    }

    // 4. First available image in a dedicated book folder
    if (!isSharedFolder && imageFiles.isNotEmpty) {
      final sorted = [...imageFiles]
        ..sort((a, b) => naturalCompare(p.basename(a.path), p.basename(b.path)));
      return sorted.first.path;
    }

    return null;
  }

  ({String? author, String? narrator}) _resolveCredits({
    String? albumArtist,
    String? artist,
    String? composer,
    String? explicitNarrator,
    String? cuePerformer,
  }) {
    String? clean(String? v) =>
        (v != null && v.trim().isNotEmpty) ? v.trim() : null;

    final aArt = clean(albumArtist);
    final art = clean(artist);
    final comp = clean(composer);
    final explNar = clean(explicitNarrator);
    final cuePerf = clean(cuePerformer);

    String? author = aArt ?? cuePerf;
    if (author == null &&
        explNar != null &&
        art != null &&
        art.toLowerCase() != explNar.toLowerCase()) {
      author = art;
    }

    final String? narrator = explNar ?? art ?? comp;

    return (author: author, narrator: narrator);
  }

  Future<String> _computeContentHash(
    List<File> files, {
    required bool cleanAlbumPrefixes,
  }) async {
    final sorted = [...files]..sort((a, b) => a.path.compareTo(b.path));
    final parts = <String>['clean=$cleanAlbumPrefixes'];
    for (final file in sorted) {
      try {
        final stat = await file.stat();
        parts.add(
          '${file.path}:${stat.size}:${stat.modified.millisecondsSinceEpoch}',
        );
      } catch (e) {
        vlog('scan', 'Could not stat ${file.path}', e);
        parts.add(file.path);
      }
    }
    return _stableId(parts.join('|'));
  }

  /// The books made from the [loose] files of [dir], if none of those files
  /// changed since the last scan, so their tags need not be read again.
  ///
  /// All or nothing: a new or changed file could belong to any of the books, so
  /// then this returns none and the whole folder is read and grouped afresh.
  Future<List<({String bookId, String title, Set<String> files})>>
      _unchangedLooseBooks({
    required LibraryRoot root,
    required Directory dir,
    required List<File> loose,
    required List<File> imageFiles,
    required bool cleanAlbumPrefixes,
    required Map<String, ({String contentHash, String? coverPath})>
        existingIndex,
  }) async {
    if (loose.isEmpty || existingIndex.isEmpty) return const [];
    final byPath = {for (final f in loose) f.path: f};
    final unclaimed = byPath.keys.toSet();
    final books = <({String bookId, String title, Set<String> files})>[];
    for (final book in await db.getBookFilesInFolder(root.id, dir.path)) {
      if (!book.files.every(byPath.containsKey)) continue;
      final hash = await _computeContentHash(
        [for (final path in book.files) byPath[path]!, ...imageFiles],
        cleanAlbumPrefixes: cleanAlbumPrefixes,
      );
      if (!await _canSkipBook(book.bookId, hash, existingIndex)) continue;
      // Two books sharing a file means the folder needs sorting out.
      if (!unclaimed.containsAll(book.files)) return const [];
      unclaimed.removeAll(book.files);
      books.add(book);
    }
    return unclaimed.isEmpty ? books : const [];
  }

  Future<bool> _canSkipBook(
    String bookId,
    String contentHash,
    Map<String, ({String contentHash, String? coverPath})> existingIndex,
  ) async {
    final entry = existingIndex[bookId];
    if (entry == null || entry.contentHash != contentHash) return false;
    if (entry.coverPath != null && !await File(entry.coverPath!).exists()) {
      return false;
    }
    return true;
  }

  String _stableId(String input) {
    return sha1.convert(utf8.encode(input)).toString().substring(0, 20);
  }
}

class _ScannedTrack {
  const _ScannedTrack({
    required this.file,
    required this.meta,
    this.discOverride,
  });

  final File file;
  final ExtractedAudioMetadata meta;
  final int? discOverride;
}
