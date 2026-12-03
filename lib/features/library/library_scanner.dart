import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../core/db/vellum_database.dart';
import '../../core/models/audiobook.dart';
import '../../core/utils/time_format.dart';
import '../../core/utils/title_cleaner.dart';
import 'metadata_parser.dart';

class ScanProgress {
  const ScanProgress({
    required this.booksFound,
    required this.currentPath,
  });

  final int booksFound;
  final String currentPath;
}

class LibraryScanner {
  LibraryScanner({
    required this.db,
    required this.coverCacheDirPath,
  });

  final VellumDatabase db;
  final String coverCacheDirPath;

  static const _imageExts = {'.jpg', '.jpeg', '.png', '.webp'};
  static final _discDirRe = RegExp(
    r'^(cd|disc|disk|part|pt)\s*0*(\d+)$',
    caseSensitive: false,
  );

  Future<int> scanRoot(
    LibraryRoot root, {
    required bool cleanAlbumPrefixes,
    bool forceFullRescan = false,
    void Function(ScanProgress)? onProgress,
  }) async {
    final dir = Directory(root.path);
    if (!await dir.exists()) {
      return 0;
    }

    final existingIndex = forceFullRescan
        ? const <String, ({String contentHash, String? coverPath})>{}
        : await db.getBookScanIndexForRoot(root.id);
    final discoveredBookIds = <String>{};
    await _scanDirectory(
      dir,
      root: root,
      cleanAlbumPrefixes: cleanAlbumPrefixes,
      existingIndex: existingIndex,
      discoveredBookIds: discoveredBookIds,
      onProgress: onProgress,
    );

    await db.deleteMissingBooksForRoot(root.id, discoveredBookIds);
    await db.updateLibraryRootScanned(
      root.id,
      DateTime.now().millisecondsSinceEpoch,
    );
    return discoveredBookIds.length;
  }

  Future<void> _scanDirectory(
    Directory dir, {
    required LibraryRoot root,
    required bool cleanAlbumPrefixes,
    required Map<String, ({String contentHash, String? coverPath})>
        existingIndex,
    required Set<String> discoveredBookIds,
    void Function(ScanProgress)? onProgress,
  }) async {
    List<FileSystemEntity> entries;
    try {
      entries = await dir.list(followLinks: false).toList();
    } catch (_) {
      return;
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
      final cueData = await CueParser.parseFile(cueFile.path);
      File? pairedAudio;
      if (cueData.targetAudioFileName != null) {
        final candidate = File(p.join(dir.path, cueData.targetAudioFileName!));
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
        discoveredBookIds.add(cueBookId);
        onProgress?.call(
          ScanProgress(
            booksFound: discoveredBookIds.length,
            currentPath: p.basenameWithoutExtension(cueFile.path),
          ),
        );
        continue;
      }

      final meta = await AudioMetadataParser.parseFile(pairedAudio.path);
      final finalCue = await CueParser.parseFile(
        cueFile.path,
        totalAudioDurationMs: meta.durationMs,
      );

      if (finalCue.chapters.isNotEmpty) {
        final rawAlbum = finalCue.albumTitle ??
            meta.album ??
            p.basenameWithoutExtension(pairedAudio.path);
        final parsed =
            parseBookTitle(rawAlbum, cleanPrefixes: cleanAlbumPrefixes);
        final coverPath = await _resolveCover(
          bookId: cueBookId,
          rawAlbum: rawAlbum,
          displayTitle: parsed.displayTitle,
          folderName: p.basename(dir.path),
          audioStem: p.basenameWithoutExtension(pairedAudio.path),
          imageFiles: imageFiles,
          embeddedBytes: meta.coverBytes,
          embeddedExt: meta.coverExtension,
          isSharedFolder: cueFiles.length > 1 || audioFiles.length > 1,
        );

        final totalMs = meta.durationMs > 0
            ? meta.durationMs
            : finalCue.chapters.fold<int>(0, (s, c) => s + c.durationMs);
        final chapters = [
          for (var i = 0; i < finalCue.chapters.length; i++)
            Chapter(
              id: _stableId('$cueBookId|ch|$i'),
              bookId: cueBookId,
              indexNum: i,
              title: finalCue.chapters[i].title,
              filePath: pairedAudio.path,
              startOffsetMs: finalCue.chapters[i].startOffsetMs,
              durationMs: finalCue.chapters[i].durationMs,
              trackNum: i + 1,
            ),
        ];

        final credits = _resolveCredits(
          albumArtist: meta.albumArtist,
          artist: meta.artist,
          composer: meta.composer,
          explicitNarrator: meta.narrator,
          cuePerformer: finalCue.performer,
        );

        final book = Book(
          id: cueBookId,
          rootId: root.id,
          rawAlbum: rawAlbum,
          displayTitle: parsed.displayTitle,
          author: credits.author,
          narrator: credits.narrator,
          seriesName: parsed.seriesName,
          seriesIndex: parsed.seriesIndex,
          folderPath: dir.path,
          coverPath: coverPath,
          totalDurationMs: totalMs,
          formatKind: AudiobookFormat.cueSheet,
          contentHash: cueContentHash,
          addedAtMs: DateTime.now().millisecondsSinceEpoch,
        );
        await db.upsertScannedBook(book, chapters);
        discoveredBookIds.add(cueBookId);
        onProgress?.call(
          ScanProgress(
            booksFound: discoveredBookIds.length,
            currentPath: book.displayTitle,
          ),
        );
      }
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

    if (discDirs.isNotEmpty && remainingAudio.isEmpty) {
      // Collect multi-disc tracks into one book for this folder.
      discDirs.sort((a, b) => naturalCompare(p.basename(a.path), p.basename(b.path)));
      final discAudioEntries = <(File file, int? disc)>[];
      final discImages = <File>[...imageFiles];

      for (final discDir in discDirs) {
        final discMatch = _discDirRe.firstMatch(p.basename(discDir.path));
        final inferredDisc = int.tryParse(discMatch?.group(2) ?? '');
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
      }

      if (discAudioEntries.isNotEmpty) {
        final discBookId = _stableId('${root.id}|dir|${dir.path}');
        final discHash = await _computeContentHash(
          [
            for (final e in discAudioEntries) e.$1,
            ...discImages,
          ],
          cleanAlbumPrefixes: cleanAlbumPrefixes,
        );
        if (await _canSkipBook(discBookId, discHash, existingIndex)) {
          discoveredBookIds.add(discBookId);
          onProgress?.call(
            ScanProgress(
              booksFound: discoveredBookIds.length,
              currentPath: p.basename(dir.path),
            ),
          );
        } else {
          final multiDiscTracks = <_ScannedTrack>[];
          for (final entry in discAudioEntries) {
            final meta = await AudioMetadataParser.parseFile(entry.$1.path);
            multiDiscTracks.add(
              _ScannedTrack(
                file: entry.$1,
                meta: meta,
                discOverride: meta.discNumber ?? entry.$2,
              ),
            );
          }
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
        discoveredBookIds.add(dirBookId);
        onProgress?.call(
          ScanProgress(
            booksFound: discoveredBookIds.length,
            currentPath: p.basename(dir.path),
          ),
        );
      } else if (remainingAudio.length == 1) {
        final file = remainingAudio.first;
        final singleBookId = _stableId('${root.id}|file|${file.path}');
        final singleHash = await _computeContentHash(
          [file, ...imageFiles],
          cleanAlbumPrefixes: cleanAlbumPrefixes,
        );
        if (await _canSkipBook(singleBookId, singleHash, existingIndex)) {
          discoveredBookIds.add(singleBookId);
          onProgress?.call(
            ScanProgress(
              booksFound: discoveredBookIds.length,
              currentPath: p.basenameWithoutExtension(file.path),
            ),
          );
        } else {
          final meta = await AudioMetadataParser.parseFile(file.path);
          await _saveSingleFileBook(
            root: root,
            bookDir: dir,
            track: _ScannedTrack(file: file, meta: meta),
            imageFiles: imageFiles,
            cleanAlbumPrefixes: cleanAlbumPrefixes,
            contentHashOverride: singleHash,
            isSharedFolder: false,
            discoveredBookIds: discoveredBookIds,
            onProgress: onProgress,
          );
        }
      } else {
        final multiFileCandidates = <_ScannedTrack>[];
        var sawStandalone = false;
        for (final file in remainingAudio) {
          final ext = p.extension(file.path).toLowerCase();
          final singleBookId = _stableId('${root.id}|file|${file.path}');
          final singleHash = await _computeContentHash(
            [file, ...imageFiles],
            cleanAlbumPrefixes: cleanAlbumPrefixes,
          );
          if (ext == '.m4b' &&
              await _canSkipBook(singleBookId, singleHash, existingIndex)) {
            sawStandalone = true;
            discoveredBookIds.add(singleBookId);
            onProgress?.call(
              ScanProgress(
                booksFound: discoveredBookIds.length,
                currentPath: p.basenameWithoutExtension(file.path),
              ),
            );
            continue;
          }

          final meta = await AudioMetadataParser.parseFile(file.path);
          final track = _ScannedTrack(file: file, meta: meta);
          if (track.meta.chapters.isNotEmpty || ext == '.m4b') {
            sawStandalone = true;
            if (await _canSkipBook(singleBookId, singleHash, existingIndex)) {
              discoveredBookIds.add(singleBookId);
              onProgress?.call(
                ScanProgress(
                  booksFound: discoveredBookIds.length,
                  currentPath: p.basenameWithoutExtension(file.path),
                ),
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
          }
        }

        if (multiFileCandidates.isNotEmpty) {
          // Group by Album tag if multiple distinct albums live in the same folder.
          final byAlbum = <String, List<_ScannedTrack>>{};
          for (final t in multiFileCandidates) {
            final key = (t.meta.album?.trim().isNotEmpty == true)
                ? t.meta.album!.trim()
                : p.basename(dir.path);
            (byAlbum[key] ??= []).add(t);
          }

          if (byAlbum.length == 1 && !sawStandalone) {
            await _saveMultiFileBook(
              root: root,
              bookDir: dir,
              tracks: multiFileCandidates,
              imageFiles: imageFiles,
              cleanAlbumPrefixes: cleanAlbumPrefixes,
              contentHashOverride: wholeFolderHash,
              isSharedFolder: false,
              discoveredBookIds: discoveredBookIds,
              onProgress: onProgress,
            );
          } else {
            for (final entry in byAlbum.entries) {
              final albumHash = await _computeContentHash(
                [
                  for (final t in entry.value) t.file,
                  ...imageFiles,
                ],
                cleanAlbumPrefixes: cleanAlbumPrefixes,
              );
              await _saveMultiFileBook(
                root: root,
                bookDir: dir,
                tracks: entry.value,
                imageFiles: imageFiles,
                albumKeySuffix:
                    (byAlbum.length == 1 && !sawStandalone) ? null : entry.key,
                cleanAlbumPrefixes: cleanAlbumPrefixes,
                contentHashOverride: albumHash,
                isSharedFolder: byAlbum.length > 1 || sawStandalone,
                discoveredBookIds: discoveredBookIds,
                onProgress: onProgress,
              );
            }
          }
        }
      }
    }

    // 3. Recurse into non-disc subdirectories
    for (final sub in regularSubDirs) {
      await _scanDirectory(
        sub,
        root: root,
        cleanAlbumPrefixes: cleanAlbumPrefixes,
        existingIndex: existingIndex,
        discoveredBookIds: discoveredBookIds,
        onProgress: onProgress,
      );
    }
  }

  Future<void> _saveSingleFileBook({
    required LibraryRoot root,
    required Directory bookDir,
    required _ScannedTrack track,
    required List<File> imageFiles,
    required bool cleanAlbumPrefixes,
    String? contentHashOverride,
    required bool isSharedFolder,
    required Set<String> discoveredBookIds,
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
    final bookId = _stableId('${root.id}|file|${track.file.path}');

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

    final book = Book(
      id: bookId,
      rootId: root.id,
      rawAlbum: rawAlbum,
      displayTitle: parsed.displayTitle,
      author: credits.author,
      narrator: credits.narrator,
      seriesName: parsed.seriesName,
      seriesIndex: parsed.seriesIndex,
      folderPath: bookDir.path,
      coverPath: coverPath,
      totalDurationMs: totalMs,
      formatKind: formatKind,
      contentHash: contentHash,
      addedAtMs: DateTime.now().millisecondsSinceEpoch,
    );

    await db.upsertScannedBook(book, chapters);
    discoveredBookIds.add(bookId);
    onProgress?.call(
      ScanProgress(
        booksFound: discoveredBookIds.length,
        currentPath: book.displayTitle,
      ),
    );
  }

  Future<void> _saveMultiFileBook({
    required LibraryRoot root,
    required Directory bookDir,
    required List<_ScannedTrack> tracks,
    required List<File> imageFiles,
    String? albumKeySuffix,
    required bool cleanAlbumPrefixes,
    String? contentHashOverride,
    required bool isSharedFolder,
    required Set<String> discoveredBookIds,
    void Function(ScanProgress)? onProgress,
  }) async {
    tracks.sort((a, b) {
      final discA = a.discOverride ?? a.meta.discNumber ?? 0;
      final discB = b.discOverride ?? b.meta.discNumber ?? 0;
      if (discA != discB) return discA.compareTo(discB);

      final trkA = a.meta.trackNumber;
      final trkB = b.meta.trackNumber;
      if (trkA != null && trkB != null && trkA != trkB) {
        return trkA.compareTo(trkB);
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
    final bookId = _stableId(idSource);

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
          id: _stableId('$bookId|ch|$i|${t.file.path}'),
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
    String? author;
    String? narrator;
    for (final t in tracks) {
      final credits = _resolveCredits(
        albumArtist: t.meta.albumArtist,
        artist: t.meta.artist,
        composer: t.meta.composer,
        explicitNarrator: t.meta.narrator,
      );
      author ??= credits.author;
      narrator ??= credits.narrator;
    }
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
      author: author,
      narrator: narrator,
      seriesName: parsed.seriesName,
      seriesIndex: parsed.seriesIndex,
      folderPath: bookDir.path,
      coverPath: coverPath,
      totalDurationMs: totalMs,
      formatKind: AudiobookFormat.multiFile,
      contentHash: contentHash,
      addedAtMs: DateTime.now().millisecondsSinceEpoch,
    );

    await db.upsertScannedBook(book, chapters);
    discoveredBookIds.add(bookId);
    onProgress?.call(
      ScanProgress(
        booksFound: discoveredBookIds.length,
        currentPath: book.displayTitle,
      ),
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
    String norm(String s) =>
        s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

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
      final cacheDir = Directory(coverCacheDirPath);
      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }
      final ext = embeddedExt ?? 'jpg';
      final target = File(p.join(cacheDir.path, '$bookId.$ext'));
      await target.writeAsBytes(embeddedBytes, flush: true);
      return target.path;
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

    String? narrator = explNar ?? art ?? comp;
    if (narrator == null && aArt != null) {
      narrator = aArt;
    }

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
      } catch (_) {
        parts.add(file.path);
      }
    }
    return _stableId(parts.join('|'));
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
