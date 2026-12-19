import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/audiobook.dart';
import '../../core/utils/library_grouping.dart';
import '../../state/vellum_providers.dart';
import '../theme/vellum_theme.dart';
import '../widgets/batch_edit_books_dialog.dart';
import '../widgets/collection_folders.dart';
import '../widgets/folder_flight_overlay.dart';
import '../widgets/library_book_tiles.dart';
import '../widgets/mini_player_bar.dart';
import 'book_detail_screen.dart';
import 'settings_screen.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _CapturedBookPose {
  const _CapturedBookPose({
    required this.rect,
    required this.angle,
    required this.opacity,
    required this.spawnedFromAnchor,
  });

  final Rect rect;
  final double angle;
  final double opacity;
  final bool spawnedFromAnchor;
}

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with BookMultiSelectMixin<LibraryScreen>, TickerProviderStateMixin<LibraryScreen> {
  static const Duration _shelfFlightDuration = Duration(milliseconds: 1000);
  static const Duration _stackFlightDuration = Duration(milliseconds: 800);

  bool _searching = false;
  String _query = '';
  String? _selectionScope;
  ({
    String sectionKey,
    bool isFallback,
    LibraryGroupBy groupBy,
    LibraryGroupStyle groupStyle,
  })? _expandedFolder;

  late final AnimationController _flightController;
  late final ScrollController _expandedScrollController;
  final TextEditingController _searchController = TextEditingController();
  ScrollController? _collapsingScrollController;
  double _frozenExpandedScrollOffset = 0.0;
  bool _isAnimatingFlight = false;
  bool _flightOverlayReady = false;
  bool _flightReverse = false;
  bool _flightIsShelf = false;
  bool _flightIsGrid = true;
  bool _flightCompactGrid = false;
  bool _flightShowSeriesBadge = false;
  double _flightEndCornerRadius = 12.0;
  List<FolderFlightItem> _activeFlightItems = const [];
  String? _flightSectionId;
  LibrarySection? _collapsingSection;
  Set<String> _hiddenCoverBookIds = const {};
  Set<String> _fadeCoverBookIds = const {};

  final GlobalKey _bodyStackKey = GlobalKey();
  final Map<String, GlobalKey> _folderTileKeys = {};
  final Map<String, GlobalKey> _folderItemKeys = {};
  final Map<String, GlobalKey> _folderOverflowKeys = {};
  final Map<String, GlobalKey> _expandedCoverKeys = {};

  @override
  void initState() {
    super.initState();
    _expandedScrollController = ScrollController();
    _flightController = AnimationController(
      vsync: this,
      duration: _stackFlightDuration,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _finishFlight();
        }
      });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _collapsingScrollController?.dispose();
    _expandedScrollController.dispose();
    _flightController.dispose();
    super.dispose();
  }

  String _sectionStorageId(
    LibraryGroupBy groupBy,
    LibraryGroupStyle groupStyle,
    LibrarySection section,
  ) {
    final normalizedTitle = (section.title ?? '').trim().toLowerCase();
    return '${groupBy.name}:${groupStyle.name}:${section.isFallback}:$normalizedTitle';
  }

  void _pruneStaleKeys({
    required List<BookWithDetails> allBooks,
    required List<LibrarySection> sections,
    required LibraryGroupBy groupBy,
    required LibraryGroupStyle groupStyle,
  }) {
    final validBookIds = {for (final b in allBooks) b.book.id};
    _expandedCoverKeys.removeWhere((id, _) => !validBookIds.contains(id));

    final activeSectionIds = {
      for (final s in sections) _sectionStorageId(groupBy, groupStyle, s),
    };
    _folderTileKeys.removeWhere((id, _) => !activeSectionIds.contains(id));
    _folderOverflowKeys.removeWhere((id, _) => !activeSectionIds.contains(id));
    _folderItemKeys.removeWhere((compositeKey, _) {
      final sep = compositeKey.indexOf('::');
      if (sep < 0) return true;
      final sectionId = compositeKey.substring(0, sep);
      final bookId = compositeKey.substring(sep + 2);
      return !activeSectionIds.contains(sectionId) ||
          !validBookIds.contains(bookId);
    });
  }

  GlobalKey _folderTileKey(String sectionId) =>
      _folderTileKeys.putIfAbsent(sectionId, GlobalKey.new);

  GlobalKey _folderItemKey(String sectionId, String bookId) =>
      _folderItemKeys.putIfAbsent('$sectionId::$bookId', GlobalKey.new);

  GlobalKey _folderOverflowKey(String sectionId) =>
      _folderOverflowKeys.putIfAbsent(sectionId, GlobalKey.new);

  GlobalKey _expandedCoverKey(String bookId) =>
      _expandedCoverKeys.putIfAbsent(bookId, GlobalKey.new);

  Rect? _bodyLocalRectOf(GlobalKey? key) {
    final ctx = key?.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return null;
    final ancestor = _bodyStackKey.currentContext?.findRenderObject();
    final offset = box.localToGlobal(Offset.zero, ancestor: ancestor);
    return offset & box.size;
  }

  void _disposeCollapsingScrollController() {
    _collapsingScrollController?.dispose();
    _collapsingScrollController = null;
    _frozenExpandedScrollOffset = 0.0;
  }

  void _resetFlightState() {
    _flightController.reset();
    _disposeCollapsingScrollController();
    _isAnimatingFlight = false;
    _flightOverlayReady = false;
    _activeFlightItems = const [];
    _collapsingSection = null;
    _hiddenCoverBookIds = const {};
    _fadeCoverBookIds = const {};
    _flightSectionId = null;
  }

  void _cancelFlight() => _resetFlightState();

  void _finishFlight() {
    if (!mounted) return;
    _flightController.reset();
    setState(_resetFlightState);
  }

  Rect _fallbackFolderRect(String sectionId) {
    final overflowRect = _bodyLocalRectOf(_folderOverflowKeys[sectionId]);
    if (overflowRect != null) return overflowRect;
    final tileRect = _bodyLocalRectOf(_folderTileKeys[sectionId]);
    if (tileRect != null) {
      return Rect.fromCenter(
        center: tileRect.center,
        width: 72,
        height: 72,
      );
    }
    return const Rect.fromLTWH(160, 200, 72, 72);
  }

  Map<String, _CapturedBookPose> _captureFolderPoses(
    String sectionId,
    LibrarySection section,
    LibraryGroupStyle groupStyle,
  ) {
    final fallback = _fallbackFolderRect(sectionId);
    final isShelf = groupStyle == LibraryGroupStyle.shelf;
    final poses = <String, _CapturedBookPose>{};

    for (var i = 0; i < section.books.length; i++) {
      final book = section.books[i].book;
      final measured =
          _bodyLocalRectOf(_folderItemKeys['$sectionId::${book.id}']);
      if (measured != null) {
        final angle = (!isShelf && i < StackFolderCard.layerAngles.length)
            ? StackFolderCard.layerAngles[i]
            : 0.0;
        final opacity = (!isShelf && i < StackFolderCard.layerOpacities.length)
            ? StackFolderCard.layerOpacities[i]
            : 1.0;
        poses[book.id] = _CapturedBookPose(
          rect: measured,
          angle: angle,
          opacity: opacity,
          spawnedFromAnchor: false,
        );
      } else {
        poses[book.id] = _CapturedBookPose(
          rect: fallback,
          angle: 0.0,
          opacity: 0.0,
          spawnedFromAnchor: true,
        );
      }
    }
    return poses;
  }

  void _startFlight({
    required List<FolderFlightItem> items,
    required bool reverse,
    required bool isShelfMode,
    required double endCornerRadius,
    required bool isGridMode,
    required bool compactGrid,
    required bool showSeriesBadge,
    Set<String>? hiddenCoverBookIds,
    Set<String>? fadeCoverBookIds,
  }) {
    _flightController.duration =
        isShelfMode ? _shelfFlightDuration : _stackFlightDuration;
    setState(() {
      _activeFlightItems = items;
      _flightReverse = reverse;
      _flightIsShelf = isShelfMode;
      _flightEndCornerRadius = endCornerRadius;
      _flightIsGrid = isGridMode;
      _flightCompactGrid = compactGrid;
      _flightShowSeriesBadge = showSeriesBadge;
      if (hiddenCoverBookIds != null) {
        _hiddenCoverBookIds = hiddenCoverBookIds;
      }
      if (fadeCoverBookIds != null) {
        _fadeCoverBookIds = fadeCoverBookIds;
      }
      _flightOverlayReady = true;
    });
    _flightController.forward(from: 0.0);
  }

  /// Resolves cover rects for every book in [books], synthesizing deterministic
  /// fallback positions for rows past the initial sliver cacheExtent so >8-book
  /// shelves animate cleanly without skipping bottom-row items.
  Map<String, Rect> _resolveExpandedRects(
    List<BookWithDetails> books, {
    required String viewMode,
  }) {
    final isGridMode = viewMode != 'list';
    final compact = viewMode == 'grid3';
    final rects = <String, Rect>{};
    final measured = <int, Rect>{};
    for (var i = 0; i < books.length; i++) {
      final r = _bodyLocalRectOf(_expandedCoverKeys[books[i].book.id]);
      if (r != null) {
        rects[books[i].book.id] = r;
        measured[i] = r;
      }
    }
    if (rects.length == books.length || measured.isEmpty) {
      return rects;
    }

    final firstIdx = measured.keys.reduce(math.min);
    final firstRect = measured[firstIdx]!;

    if (!isGridMode) {
      final stepY = measured.length >= 2
          ? (() {
              final nextIdx = measured.keys.where((k) => k > firstIdx).reduce(math.min);
              return (measured[nextIdx]!.top - firstRect.top) / (nextIdx - firstIdx);
            })()
          : (firstRect.height + 24.0);
      for (var i = 0; i < books.length; i++) {
        if (rects.containsKey(books[i].book.id)) continue;
        rects[books[i].book.id] =
            firstRect.shift(Offset(0, (i - firstIdx) * stepY));
      }
      return rects;
    }

    // Infer column count & horizontal pitch from row containing [firstIdx].
    var columns = 1;
    for (final entry in measured.entries) {
      if (entry.key > firstIdx && (entry.value.top - firstRect.top).abs() < 4.0) {
        columns++;
      } else if (entry.key > firstIdx) {
        break;
      }
    }
    final colStepX = columns > 1 && measured.containsKey(firstIdx + 1)
        ? measured[firstIdx + 1]!.left - firstRect.left
        : firstRect.width + (compact ? 12.0 : 16.0);
    final nextRowIdx = firstIdx + columns;
    final rowStepY = measured.containsKey(nextRowIdx)
        ? measured[nextRowIdx]!.top - firstRect.top
        : (firstRect.width / (compact ? 0.62 : 0.68)) + (compact ? 14.0 : 18.0);

    final originX = firstRect.left - (firstIdx % columns) * colStepX;
    final originY = firstRect.top - (firstIdx ~/ columns) * rowStepY;

    for (var i = 0; i < books.length; i++) {
      if (rects.containsKey(books[i].book.id)) continue;
      final col = i % columns;
      final row = i ~/ columns;
      rects[books[i].book.id] = Rect.fromLTWH(
        originX + col * colStepX,
        originY + row * rowStepY,
        firstRect.width,
        firstRect.height,
      );
    }
    return rects;
  }

  void _collapseFolder({
    LibrarySection? currentExpanded,
    required LibraryGroupBy groupBy,
    required LibraryGroupStyle groupStyle,
    required String viewMode,
  }) {
    final expanded = _expandedFolder;
    if (expanded == null) return;
    final capturedScrollOffset = _expandedScrollController.hasClients
        ? _expandedScrollController.offset
        : 0.0;
    _cancelFlight();

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion || currentExpanded == null || currentExpanded.books.isEmpty) {
      setState(() => _expandedFolder = null);
      return;
    }

    final expandedRects = _resolveExpandedRects(
      currentExpanded.books,
      viewMode: viewMode,
    );

    if (expandedRects.isEmpty) {
      setState(() => _expandedFolder = null);
      return;
    }

    final sectionId = _sectionStorageId(groupBy, groupStyle, currentExpanded);

    _flightController.reset();
    setState(() {
      _frozenExpandedScrollOffset = capturedScrollOffset;
      _collapsingScrollController =
          ScrollController(initialScrollOffset: capturedScrollOffset);
      _isAnimatingFlight = true;
      _flightOverlayReady = false;
      _flightReverse = true;
      _flightSectionId = sectionId;
      _collapsingSection = currentExpanded;
      _hiddenCoverBookIds = expandedRects.keys.toSet();
      _fadeCoverBookIds = const {};
      _expandedFolder = null;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isAnimatingFlight || !_flightReverse) return;
      _launchFlightFromPoses(
        section: currentExpanded,
        folderPoses: _captureFolderPoses(
          sectionId,
          currentExpanded,
          groupStyle,
        ),
        expandedRects: expandedRects,
        reverse: true,
        groupBy: groupBy,
        groupStyle: groupStyle,
        viewMode: viewMode,
      );
    });
  }

  void _launchFlightFromPoses({
    required LibrarySection section,
    required Map<String, _CapturedBookPose> folderPoses,
    required Map<String, Rect> expandedRects,
    required bool reverse,
    required LibraryGroupBy groupBy,
    required LibraryGroupStyle groupStyle,
    required String viewMode,
  }) {
    final isShelf = groupStyle == LibraryGroupStyle.shelf;
    final visibleSpineCount =
        folderPoses.values.where((p) => !p.spawnedFromAnchor).length;
    final items = <FolderFlightItem>[];
    final hidden = <String>{};
    final faded = <String>{};

    for (var i = 0; i < section.books.length; i++) {
      final item = section.books[i];
      final expandedRect = expandedRects[item.book.id];
      final pose = folderPoses[item.book.id];
      if (expandedRect == null || pose == null) continue;

      // Only animate books physically displayed on the shelf (never +N).
      if (isShelf && pose.spawnedFromAnchor) {
        faded.add(item.book.id);
        continue;
      }

      hidden.add(item.book.id);
      items.add(
        FolderFlightItem(
          details: item,
          folderRect: pose.rect,
          expandedRect: expandedRect,
          expandedIntermediateRect: isShelf
              ? computeShelfIntermediateRect(
                  spineRect: pose.rect,
                  expandedRect: expandedRect,
                  index: i,
                  visibleSpineCount: visibleSpineCount,
                )
              : null,
          folderAngle: pose.angle,
          folderOpacity: pose.opacity,
          spawnedFromAnchor: pose.spawnedFromAnchor,
          index: i,
          totalCount: section.books.length,
        ),
      );
    }

    if (items.isEmpty) {
      _finishFlight();
      return;
    }

    _startFlight(
      items: items,
      reverse: reverse,
      isShelfMode: isShelf,
      endCornerRadius: bookCoverRadiusForViewMode(viewMode),
      isGridMode: viewMode != 'list',
      compactGrid: viewMode == 'grid3',
      showSeriesBadge: groupBy == LibraryGroupBy.series,
      hiddenCoverBookIds: hidden,
      fadeCoverBookIds: faded,
    );
  }

  void _expandFolder(
    LibraryGroupBy groupBy,
    LibraryGroupStyle groupStyle,
    LibrarySection section,
    String viewMode,
  ) {
    _cancelFlight();
    final sectionId = _sectionStorageId(groupBy, groupStyle, section);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final folderPoses = reduceMotion
        ? const <String, _CapturedBookPose>{}
        : _captureFolderPoses(sectionId, section, groupStyle);
    final hasAnyFolderBox = _bodyLocalRectOf(_folderTileKeys[sectionId]) != null ||
        folderPoses.values.any((p) => !p.spawnedFromAnchor);

    if (reduceMotion || section.books.isEmpty || !hasAnyFolderBox) {
      setState(() {
        _expandedFolder = (
          sectionKey: (section.title ?? '').trim().toLowerCase(),
          isFallback: section.isFallback,
          groupBy: groupBy,
          groupStyle: groupStyle,
        );
      });
      return;
    }

    final isShelf = groupStyle == LibraryGroupStyle.shelf;
    final initialFaded = isShelf
        ? {
            for (final b in section.books)
              if (folderPoses[b.book.id]?.spawnedFromAnchor ?? false) b.book.id,
          }
        : const <String>{};

    _flightController.reset();
    setState(() {
      _isAnimatingFlight = true;
      _flightOverlayReady = false;
      _flightReverse = false;
      _flightSectionId = sectionId;
      _collapsingSection = null;
      _fadeCoverBookIds = initialFaded;
      _hiddenCoverBookIds = {
        for (final b in section.books)
          if (!initialFaded.contains(b.book.id)) b.book.id,
      };
      _expandedFolder = (
        sectionKey: (section.title ?? '').trim().toLowerCase(),
        isFallback: section.isFallback,
        groupBy: groupBy,
        groupStyle: groupStyle,
      );
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isAnimatingFlight || _flightReverse) return;
      _launchFlightFromPoses(
        section: section,
        folderPoses: folderPoses,
        expandedRects: _resolveExpandedRects(
          section.books,
          viewMode: viewMode,
        ),
        reverse: false,
        groupBy: groupBy,
        groupStyle: groupStyle,
        viewMode: viewMode,
      );
    });
  }

  LibrarySection? _resolveExpandedSection({
    required List<LibrarySection> sections,
    required LibraryGroupBy groupBy,
    required LibraryGroupStyle groupStyle,
    required bool showFolderView,
  }) {
    final expanded = _expandedFolder;
    if (expanded == null ||
        !showFolderView ||
        expanded.groupBy != groupBy ||
        expanded.groupStyle != groupStyle) {
      return null;
    }
    for (final section in sections) {
      if (section.isFallback != expanded.isFallback) continue;
      if (expanded.isFallback ||
          (section.title ?? '').trim().toLowerCase() == expanded.sectionKey) {
        return section;
      }
    }
    return null;
  }

  void _setSearchState({bool? active, String? query}) {
    setState(() {
      _cancelFlight();
      if (active != null) {
        _searching = active;
        if (!active) {
          _query = '';
          _searchController.clear();
        }
      }
      if (query != null) {
        _query = query;
      }
      _expandedFolder = null;
    });
  }

  List<BookWithDetails> _filterBooks(List<BookWithDetails> allBooks) {
    if (_query.isEmpty) return allBooks;
    return allBooks.where((b) {
      final hay = [
        b.book.displayTitle,
        b.book.rawAlbum,
        b.book.author ?? '',
        b.book.narrator ?? '',
        b.book.seriesName ?? '',
      ].join(' ').toLowerCase();
      return hay.contains(_query);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final booksAsync = ref.watch(booksProvider);
    final rootsAsync = ref.watch(libraryRootsProvider);
    final scanStatus = ref.watch(scanStatusProvider);
    final settings = ref.watch(settingsProvider).value ?? const AppSettings();
    final viewMode = normalizeLibraryViewMode(settings.libraryViewMode);
    final groupBy = settings.libraryGroupBy;
    final groupStyle = settings.libraryGroupStyle;
    final groupSingleBooks = settings.groupSingleBooks;
    final showFolderView =
        groupBy != LibraryGroupBy.none && groupStyle != LibraryGroupStyle.inline;
    final accent = Theme.of(context).colorScheme.primary;
    final hasMiniPlayer = ref.watch(
      playbackSnapshotProvider.select((s) => s.value?.book != null),
    );
    final listBottomPadding = hasMiniPlayer ? 104.0 : 28.0;
    final allBooksList = booksAsync.value ?? const <BookWithDetails>[];
    final filteredBooks = _filterBooks(allBooksList);
    final allSections = groupLibraryBooks(
      filteredBooks,
      groupBy,
      groupSingleBooks: groupSingleBooks,
    );
    final expandedSection = _resolveExpandedSection(
      sections: allSections,
      groupBy: groupBy,
      groupStyle: groupStyle,
      showFolderView: showFolderView,
    );
    final selectableBooks = expandedSection?.books ?? filteredBooks;
    final selectionScope = (showFolderView && expandedSection == null)
        ? null
        : '$_query|${groupBy.name}|${groupStyle.name}|$groupSingleBooks|${expandedSection?.isFallback}:${expandedSection?.title ?? ''}';
    if (selectionScope != _selectionScope) {
      _selectionScope = selectionScope;
      selectedBookIds.clear();
    } else if (booksAsync.hasValue) {
      final selectableIds = {for (final b in selectableBooks) b.book.id};
      selectedBookIds.removeWhere((id) => !selectableIds.contains(id));
    }
    final selectedCount = selectedBookIds.length;
    final effectiveSelectionMode = isSelectionMode;
    _pruneStaleKeys(
      allBooks: allBooksList,
      sections: allSections,
      groupBy: groupBy,
      groupStyle: groupStyle,
    );
    final allVisibleSelected = selectableBooks.isNotEmpty &&
        selectableBooks.every((item) => selectedBookIds.contains(item.book.id));

    return PopScope(
      canPop: !effectiveSelectionMode && !_searching && expandedSection == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (effectiveSelectionMode) {
          clearSelection();
        } else if (_searching) {
          _setSearchState(active: false);
        } else if (expandedSection != null) {
          _collapseFolder(
            currentExpanded: expandedSection,
            groupBy: groupBy,
            groupStyle: groupStyle,
            viewMode: viewMode,
          );
        }
      },
      child: Scaffold(
        extendBody: true,
        appBar: effectiveSelectionMode
            ? buildSelectionAppBar(
                selectedCount: selectedCount,
                allSelected: allVisibleSelected,
                onClearSelection: clearSelection,
                onToggleSelectAll: () => toggleSelectAllBooks(selectableBooks),
                onEditSelected: () => editSelectedBooks(allBooksList),
              )
            : AppBar(
                title: _searching
                    ? TextField(
                        controller: _searchController,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        style: const TextStyle(color: VellumPalette.textPrimary),
                        decoration: const InputDecoration(
                          hintText: 'Search titles, authors, narrators...',
                          hintStyle: TextStyle(color: VellumPalette.textMuted),
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                        onChanged: (v) =>
                            _setSearchState(query: v.trim().toLowerCase()),
                      )
                    : Text(
                        'Vellum',
                        style: vellumDisplayStyle.copyWith(
                          fontSize: 31,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                actions: [
                  IconButton(
                    tooltip: _searching ? 'Close search' : 'Search library',
                    onPressed: () => _setSearchState(active: !_searching),
                    icon: Icon(
                      _searching ? Icons.close_rounded : Icons.search_rounded,
                    ),
                  ),
                  buildViewModeToggleButton(
                    viewMode: viewMode,
                    onToggle: () {
                      final next = nextLibraryViewMode(viewMode);
                      ref.read(settingsProvider.notifier).updateSettings(
                            settings.copyWith(libraryViewMode: next),
                          );
                    },
                  ),
                  IconButton(
                    tooltip: 'Rescan library',
                    onPressed: scanStatus.isScanning
                        ? null
                        : () => ref.read(libraryControllerProvider).rescanAll(),
                    icon: scanStatus.isScanning
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: accent,
                            ),
                          )
                        : const Icon(Icons.refresh_rounded),
                  ),
                  IconButton(
                    tooltip: 'Settings',
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const SettingsScreen(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.tune_rounded),
                  ),
                ],
              ),
      body: Column(
        children: [
          if (scanStatus.isScanning || scanStatus.error != null)
            _ScanBanner(status: scanStatus),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: effectiveSelectionMode ? clearSelection : null,
              child: KeyedSubtree(
                key: _bodyStackKey,
                child: booksAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('Could not load library: $err'),
                ),
              ),
              data: (allBooks) {
                final roots = rootsAsync.value ?? const [];
                if (allBooks.isEmpty) {
                  return _EmptyLibraryView(
                    hasFolders: roots.isNotEmpty,
                    bottomPadding: listBottomPadding,
                    onPickFolder: () => ref
                        .read(libraryControllerProvider)
                        .pickAndAddLibraryFolder(),
                    onRescan: () =>
                        ref.read(libraryControllerProvider).rescanAll(),
                  );
                }

                if (!_isAnimatingFlight) {
                  return _buildBodyScrollView(
                    context: context,
                    filtered: filteredBooks,
                    sections: allSections,
                    expandedSection: expandedSection,
                    showFolderView: showFolderView,
                    groupBy: groupBy,
                    groupStyle: groupStyle,
                    viewMode: viewMode,
                    listBottomPadding: listBottomPadding,
                    scrollController: expandedSection != null
                        ? _expandedScrollController
                        : null,
                    attachFolderKeys: showFolderView && expandedSection == null,
                    attachExpandedKeys: expandedSection != null,
                  );
                }

                return Stack(
                  clipBehavior: Clip.hardEdge,
                  children: [
                    AnimatedBuilder(
                      animation: _flightController,
                      builder: (context, _) {
                        final t = _flightController.value;
                        final folderLayerOpacity = _flightReverse
                            ? ((t - 0.58) / 0.36).clamp(0.0, 1.0)
                            : (1.0 - t / 0.26).clamp(0.0, 1.0);
                        final expandedChromeOpacity =
                            folderExpandedChromeOpacity(
                          t,
                          reverse: _flightReverse,
                        );

                        if (_flightReverse) {
                          return Stack(
                            clipBehavior: Clip.hardEdge,
                            children: [
                              _buildBodyScrollView(
                                context: context,
                                filtered: filteredBooks,
                                sections: allSections,
                                expandedSection: null,
                                showFolderView: showFolderView,
                                groupBy: groupBy,
                                groupStyle: groupStyle,
                                viewMode: viewMode,
                                listBottomPadding: listBottomPadding,
                                attachFolderKeys: true,
                                attachExpandedKeys: false,
                                hiddenFolderSectionId:
                                    _flightOverlayReady ? _flightSectionId : null,
                                folderItemsOpacity: folderLayerOpacity,
                                toolbarOpacity:
                                    _frozenExpandedScrollOffset > 0.5
                                        ? folderLayerOpacity
                                        : 1.0,
                              ),
                              if (expandedChromeOpacity > 0.01 &&
                                  _collapsingSection != null)
                                IgnorePointer(
                                  child: _buildBodyScrollView(
                                    context: context,
                                    filtered: filteredBooks,
                                    sections: allSections,
                                    expandedSection: _collapsingSection,
                                    showFolderView: showFolderView,
                                    groupBy: groupBy,
                                    groupStyle: groupStyle,
                                    viewMode: viewMode,
                                    listBottomPadding: listBottomPadding,
                                    scrollController:
                                        _collapsingScrollController,
                                    attachFolderKeys: false,
                                    attachExpandedKeys: false,
                                    hiddenCoverBookIds: _flightOverlayReady
                                        ? _hiddenCoverBookIds
                                        : const {},
                                    fadeCoverBookIds: _flightOverlayReady
                                        ? _fadeCoverBookIds
                                        : const {},
                                    expandedChromeOpacity:
                                        expandedChromeOpacity,
                                    toolbarOpacity: 0.0,
                                  ),
                                ),
                            ],
                          );
                        }

                        return Stack(
                          clipBehavior: Clip.hardEdge,
                          children: [
                            _buildBodyScrollView(
                              context: context,
                              filtered: filteredBooks,
                              sections: allSections,
                              expandedSection: expandedSection,
                              showFolderView: showFolderView,
                              groupBy: groupBy,
                              groupStyle: groupStyle,
                              viewMode: viewMode,
                              listBottomPadding: listBottomPadding,
                              scrollController: _expandedScrollController,
                              attachFolderKeys: false,
                              attachExpandedKeys: true,
                              hiddenCoverBookIds: _hiddenCoverBookIds,
                              fadeCoverBookIds: _fadeCoverBookIds,
                              expandedChromeOpacity: expandedChromeOpacity,
                              toolbarOpacity: 1.0,
                            ),
                            if (folderLayerOpacity > 0.01)
                              IgnorePointer(
                                child: _buildBodyScrollView(
                                  context: context,
                                  filtered: filteredBooks,
                                  sections: allSections,
                                  expandedSection: null,
                                  showFolderView: showFolderView,
                                  groupBy: groupBy,
                                  groupStyle: groupStyle,
                                  viewMode: viewMode,
                                  listBottomPadding: listBottomPadding,
                                  attachFolderKeys: false,
                                  attachExpandedKeys: false,
                                  hiddenFolderSectionId: _flightOverlayReady
                                      ? _flightSectionId
                                      : null,
                                  folderItemsOpacity: folderLayerOpacity,
                                  toolbarOpacity: 0.0,
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                    if (_flightOverlayReady && _activeFlightItems.isNotEmpty)
                      Positioned.fill(
                        child: FolderFlightOverlay(
                          progress: _flightController,
                          reverse: _flightReverse,
                          isShelfMode: _flightIsShelf,
                          items: _activeFlightItems,
                          endCornerRadius: _flightEndCornerRadius,
                          isGridMode: _flightIsGrid,
                          compactGrid: _flightCompactGrid,
                          showSeriesBadge: _flightShowSeriesBadge,
                        ),
                      ),
                  ],
                );
              },
            ),
            ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: const MiniPlayerBar(),
      ),
    );
  }

  Widget _buildBodyScrollView({
    required BuildContext context,
    required List<BookWithDetails> filtered,
    required List<LibrarySection> sections,
    required LibrarySection? expandedSection,
    required bool showFolderView,
    required LibraryGroupBy groupBy,
    required LibraryGroupStyle groupStyle,
    required String viewMode,
    required double listBottomPadding,
    required bool attachFolderKeys,
    required bool attachExpandedKeys,
    ScrollController? scrollController,
    String? hiddenFolderSectionId,
    Set<String> hiddenCoverBookIds = const {},
    Set<String> fadeCoverBookIds = const {},
    double expandedChromeOpacity = 1.0,
    double folderItemsOpacity = 1.0,
    double toolbarOpacity = 1.0,
  }) {
    final showFoldersList = expandedSection == null && showFolderView;
    return CustomScrollView(
      key: showFoldersList
          ? const PageStorageKey<String>('library_folders_scroll')
          : null,
      controller: showFoldersList ? null : scrollController,
      scrollCacheExtent:
          expandedSection != null ? const ScrollCacheExtent.pixels(560.0) : null,
      slivers: [
        SliverToBoxAdapter(
          child: Opacity(
            opacity: toolbarOpacity,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _query.isEmpty
                          ? 'LIBRARY (${filtered.length})'
                          : 'RESULTS (${filtered.length})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: vellumDisplayStyle.copyWith(
                        color: VellumPalette.textMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.3,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: 'Sort and display',
                    child: TextButton.icon(
                      onPressed: () => _openSortModal(context),
                      icon: const Icon(Icons.sort_rounded, size: 16),
                      label: Text(
                        groupBy == LibraryGroupBy.none
                            ? 'Sort'
                            : 'Sort · ${groupBy.label}',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (filtered.isEmpty)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(
                'No matching audiobooks.',
                style: TextStyle(color: VellumPalette.textSecondary),
              ),
            ),
          )
        else if (expandedSection != null) ...[
          if (expandedSection.title != null)
            SliverToBoxAdapter(
              child: Opacity(
                opacity: expandedChromeOpacity,
                child: _LibrarySectionHeader(
                  title: expandedSection.title!,
                  count: expandedSection.books.length,
                  onBack: () => _collapseFolder(
                    currentExpanded: expandedSection,
                    groupBy: groupBy,
                    groupStyle: groupStyle,
                    viewMode: viewMode,
                  ),
                ),
              ),
            ),
          buildBookCollectionSliver(
            books: expandedSection.books,
            viewMode: viewMode,
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              listBottomPadding,
            ),
            isSelectionMode: isSelectionMode,
            selectionOrderFor: selectionOrderFor,
            coverKeyFor: attachExpandedKeys ? _expandedCoverKey : null,
            hiddenCoverBookIds: hiddenCoverBookIds,
            fadeCoverBookIds: fadeCoverBookIds,
            chromeOpacity: expandedChromeOpacity,
            showSeriesBadge: groupBy == LibraryGroupBy.series,
            onTapBook: (item) => isSelectionMode
                ? toggleBookSelection(item.book.id)
                : _openBook(context, item),
            onLongPressBook: (item) => toggleBookSelection(item.book.id),
          ),
        ] else if (showFolderView && groupStyle == LibraryGroupStyle.shelf)
          SliverOpacity(
            opacity: folderItemsOpacity,
            sliver: SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, listBottomPadding),
              sliver: SliverList.builder(
                itemCount: sections.length,
                itemBuilder: (context, index) {
                  final sec = sections[index];
                  final sectionId = _sectionStorageId(groupBy, groupStyle, sec);
                  return ShelfFolderTile(
                    key: attachFolderKeys ? _folderTileKey(sectionId) : null,
                    section: sec,
                    hideSpines: hiddenFolderSectionId == sectionId,
                    itemKeyFor: attachFolderKeys
                        ? (bookId) => _folderItemKey(sectionId, bookId)
                        : null,
                    overflowKey:
                        attachFolderKeys ? _folderOverflowKey(sectionId) : null,
                    onTap: () => _expandFolder(
                      groupBy,
                      groupStyle,
                      sec,
                      viewMode,
                    ),
                  );
                },
              ),
            ),
          )
        else if (showFolderView && groupStyle == LibraryGroupStyle.stack)
          SliverOpacity(
            opacity: folderItemsOpacity,
            sliver: SliverPadding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, listBottomPadding),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: viewMode == 'grid3' ? 148 : 200,
                  mainAxisSpacing: viewMode == 'grid3' ? 14 : 16,
                  crossAxisSpacing: viewMode == 'grid3' ? 12 : 14,
                  childAspectRatio: viewMode == 'grid3' ? 0.62 : 0.68,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final sec = sections[index];
                    final sectionId = _sectionStorageId(groupBy, groupStyle, sec);
                    return StackFolderCard(
                      key: attachFolderKeys ? _folderTileKey(sectionId) : null,
                      section: sec,
                      compact: viewMode == 'grid3',
                      hideCovers: hiddenFolderSectionId == sectionId,
                      itemKeyFor: attachFolderKeys
                          ? (bookId) => _folderItemKey(sectionId, bookId)
                          : null,
                      onTap: () => _expandFolder(
                        groupBy,
                        groupStyle,
                        sec,
                        viewMode,
                      ),
                    );
                  },
                  childCount: sections.length,
                ),
              ),
            ),
          )
        else
          for (var sIdx = 0; sIdx < sections.length; sIdx++) ...[
            if (sections[sIdx].title != null)
              SliverToBoxAdapter(
                child: _LibrarySectionHeader(
                  title: sections[sIdx].title!,
                  count: sections[sIdx].books.length,
                ),
              ),
            buildBookCollectionSliver(
              books: sections[sIdx].books,
              viewMode: viewMode,
              padding: EdgeInsets.fromLTRB(
                16,
                0,
                16,
                sIdx == sections.length - 1 ? listBottomPadding : 12,
              ),
              isSelectionMode: isSelectionMode,
              selectionOrderFor: selectionOrderFor,
              showSeriesBadge: groupBy == LibraryGroupBy.series,
              onTapBook: (item) => isSelectionMode
                  ? toggleBookSelection(item.book.id)
                  : _openBook(context, item),
              onLongPressBook: (item) => toggleBookSelection(item.book.id),
            ),
          ],
      ],
    );
  }

  Future<void> _openSortModal(BuildContext context) {
    if (_isAnimatingFlight) {
      setState(_cancelFlight);
    }
    return showDialog<void>(
      context: context,
      builder: (_) => const _LibrarySortDialog(),
    );
  }

  void _openBook(BuildContext context, BookWithDetails details) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BookDetailScreen(bookId: details.book.id),
      ),
    );
  }
}

class _ScanBanner extends StatelessWidget {
  const _ScanBanner({required this.status});

  final ScanStatus status;

  @override
  Widget build(BuildContext context) {
    final isError = status.error != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: isError
          ? const Color(0xFF3A1E1B)
          : VellumPalette.surfaceElevated,
      child: Row(
        children: [
          if (status.isScanning)
            const Padding(
              padding: EdgeInsets.only(right: 10),
              child: SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          Expanded(
            child: Text(
              isError
                  ? status.error!
                  : 'Scanning: ${status.currentLabel} (${status.booksFound} found)',
              maxLines: isError ? 5 : 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: VellumPalette.textSecondary,
                fontSize: 12.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyLibraryView extends StatelessWidget {
  const _EmptyLibraryView({
    required this.hasFolders,
    required this.bottomPadding,
    required this.onPickFolder,
    required this.onRescan,
  });

  final bool hasFolders;
  final double bottomPadding;
  final VoidCallback onPickFolder;
  final VoidCallback onRescan;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: EdgeInsets.only(bottom: bottomPadding),
          sliver: SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 28,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: VellumPalette.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: VellumPalette.hairline),
                ),
                child: Icon(
                  Icons.menu_book_rounded,
                  size: 34,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                hasFolders
                    ? 'No audiobooks found yet'
                    : 'Your shelf is waiting',
                textAlign: TextAlign.center,
                style: vellumDisplayStyle.copyWith(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Point Vellum at a folder containing\nmulti-chapter audio files (.mp3, .m4a, .flac, .ogg, .opus),\n.m4b books, or .cue sheets.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: VellumPalette.textSecondary,
                  fontSize: 12,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 22),
              FilledButton.icon(
                onPressed: onPickFolder,
                icon: const Icon(Icons.folder_open_rounded),
                label: const Text('Choose Audiobook Folder'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 14,
                  ),
                ),
              ),
              if (hasFolders) ...[
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: onRescan,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Rescan Added Folders'),
                ),
              ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _LibrarySectionHeader extends StatelessWidget {
  const _LibrarySectionHeader({
    required this.title,
    required this.count,
    this.onBack,
  });

  final String title;
  final int count;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
      child: Row(
        children: [
          if (onBack != null) ...[
            Icon(Icons.arrow_back_ios_new_rounded, size: 15, color: accent),
            const SizedBox(width: 8),
          ] else ...[
            Container(
              width: 3,
              height: 15,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: vellumSerifStyle.copyWith(
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '• $count',
            style: vellumTabularStyle.copyWith(
              color: VellumPalette.textMuted,
              fontSize: 12.5,
            ),
          ),
        ],
      ),
    );
    if (onBack == null) return content;
    return VellumNoSplashInkWell(
      onTap: onBack,
      borderRadius: BorderRadius.circular(10),
      child: content,
    );
  }
}

class _LibrarySortDialog extends ConsumerStatefulWidget {
  const _LibrarySortDialog();

  @override
  ConsumerState<_LibrarySortDialog> createState() => _LibrarySortDialogState();
}

class _LibrarySortDialogState extends ConsumerState<_LibrarySortDialog> {
  static const _groupItems = <({
    LibraryGroupBy value,
    String label,
    IconData icon,
  })>[
    (value: LibraryGroupBy.none, label: 'All', icon: Icons.apps_rounded),
    (
      value: LibraryGroupBy.series,
      label: 'Series',
      icon: Icons.collections_bookmark_outlined,
    ),
    (
      value: LibraryGroupBy.author,
      label: 'Author',
      icon: Icons.person_outline_rounded,
    ),
    (
      value: LibraryGroupBy.narrator,
      label: 'Narrator',
      icon: Icons.mic_none_rounded,
    ),
  ];

  static const _styleItems = <({
    LibraryGroupStyle value,
    String label,
    IconData icon,
  })>[
    (
      value: LibraryGroupStyle.inline,
      label: 'Inline',
      icon: Icons.view_agenda_outlined,
    ),
    (
      value: LibraryGroupStyle.shelf,
      label: 'Shelf',
      icon: Icons.library_books_outlined,
    ),
    (
      value: LibraryGroupStyle.stack,
      label: 'Stack',
      icon: Icons.layers_outlined,
    ),
  ];

  late LibraryGroupBy _draftGroupBy;
  late LibraryGroupStyle _draftGroupStyle;
  late bool _draftGroupSingleBooks;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(settingsProvider).value ?? const AppSettings();
    _draftGroupBy = settings.libraryGroupBy;
    _draftGroupStyle = settings.libraryGroupStyle;
    _draftGroupSingleBooks = settings.groupSingleBooks;
  }

  void _applyAndClose() {
    final latest = ref.read(settingsProvider).value ?? const AppSettings();
    if (_draftGroupBy != latest.libraryGroupBy ||
        _draftGroupStyle != latest.libraryGroupStyle ||
        _draftGroupSingleBooks != latest.groupSingleBooks) {
      ref.read(settingsProvider.notifier).updateSettings(
            latest.copyWith(
              libraryGroupBy: _draftGroupBy,
              libraryGroupStyle: _draftGroupStyle,
              groupSingleBooks: _draftGroupSingleBooks,
            ),
          );
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final displayEnabled = _draftGroupBy != LibraryGroupBy.none;

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.sort_rounded, size: 19, color: accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Sort & Display',
                      style: vellumDisplayStyle.copyWith(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _ThemedDropdownField<LibraryGroupBy>(
                      label: 'Sort mode',
                      value: _draftGroupBy,
                      items: _groupItems,
                      onChanged: (next) {
                        if (next == null || next == _draftGroupBy) return;
                        setState(() => _draftGroupBy = next);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _ThemedDropdownField<LibraryGroupStyle>(
                      label: 'Display',
                      value: _draftGroupStyle,
                      items: _styleItems,
                      onChanged: displayEnabled
                          ? (next) {
                              if (next == null || next == _draftGroupStyle) {
                                return;
                              }
                              setState(() => _draftGroupStyle = next);
                            }
                          : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: _CompactGroupSinglesToggle(
                        value: _draftGroupSingleBooks,
                        enabled: displayEnabled,
                        onChanged: displayEnabled
                            ? (next) =>
                                setState(() => _draftGroupSingleBooks = next)
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  TextButton(
                    onPressed: _applyAndClose,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactGroupSinglesToggle extends StatelessWidget {
  const _CompactGroupSinglesToggle({
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final bool value;
  final bool enabled;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final muted = VellumPalette.textMuted.withValues(alpha: 0.45);
    final labelColor = enabled ? VellumPalette.textPrimary : muted;
    final active = enabled && value;

    return Semantics(
      toggled: value,
      enabled: enabled,
      label: 'Group Singles',
      child: InkWell(
        onTap: enabled ? () => onChanged?.call(!value) : null,
        borderRadius: BorderRadius.circular(10),
        splashFactory: NoSplash.splashFactory,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        highlightColor: Colors.transparent,
        splashColor: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 34,
                height: 20,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: active
                      ? accent
                      : VellumPalette.surfaceElevated.withValues(
                          alpha: enabled ? 1.0 : 0.45,
                        ),
                  border: Border.all(
                    color: active
                        ? accent
                        : VellumPalette.hairline.withValues(
                            alpha: enabled ? 1.0 : 0.45,
                          ),
                  ),
                ),
                alignment:
                    active ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: active
                        ? VellumPalette.bg
                        : (enabled ? VellumPalette.textSecondary : muted),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Group Singles',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: labelColor,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemedDropdownField<T> extends StatelessWidget {
  const _ThemedDropdownField({
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String label;
  final T value;
  final List<({T value, String label, IconData icon})> items;
  final ValueChanged<T?>? onChanged;

  static const _itemHeight = 44.0;
  static const _menuVerticalPadding = 4.0;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final enabled = onChanged != null;
    final muted = VellumPalette.textMuted.withValues(alpha: 0.45);
    final labelColor = enabled ? VellumPalette.textSecondary : muted;
    final fgColor = enabled ? VellumPalette.textPrimary : muted;
    final selected = items.firstWhere(
      (item) => item.value == value,
      orElse: () => items.first,
    );

    return Semantics(
      button: true,
      enabled: enabled,
      label: '$label: ${selected.label}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: labelColor,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Builder(
            builder: (buttonContext) => DecoratedBox(
              decoration: BoxDecoration(
                color: enabled
                    ? accent.withValues(alpha: 0.12)
                    : VellumPalette.surface.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: enabled
                      ? accent.withValues(alpha: 0.5)
                      : VellumPalette.hairline.withValues(alpha: 0.65),
                ),
              ),
              child: _buildRow(
                icon: selected.icon,
                iconColor: enabled ? accent : muted,
                label: selected.label,
                textColor: fgColor,
                fontWeight: FontWeight.w600,
                trailing: _ChevronCheckIcon(
                  progress: 0,
                  color: enabled ? accent : muted,
                ),
                onTap: enabled ? () => _openMenu(buttonContext) : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow({
    required IconData icon,
    required Color iconColor,
    required String label,
    required Color textColor,
    required FontWeight fontWeight,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    return VellumNoSplashInkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: SizedBox(
        height: _itemHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(icon, size: 15, color: iconColor),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: textColor,
                    fontSize: 13.5,
                    fontWeight: fontWeight,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(width: 19, child: Center(child: trailing)),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openMenu(BuildContext buttonContext) async {
    final renderBox = buttonContext.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;
    final buttonRect = renderBox.localToGlobal(Offset.zero) & renderBox.size;
    final accent = Theme.of(buttonContext).colorScheme.primary;
    final menuBg = Color.alphaBlend(
      accent.withValues(alpha: 0.22),
      VellumPalette.surfaceElevated,
    );
    final closedBg = Color.alphaBlend(
      accent.withValues(alpha: 0.12),
      VellumPalette.surfaceElevated,
    );
    final media = MediaQuery.of(buttonContext);
    final menuWidth = buttonRect.width;
    final menuHeight = _menuVerticalPadding * 2 + items.length * _itemHeight;
    final left = buttonRect.left.clamp(
      8.0,
      (media.size.width - menuWidth - 8.0).clamp(8.0, media.size.width),
    );
    final minTop = media.padding.top + 8.0;
    final maxTop =
        (media.size.height - media.padding.bottom - menuHeight - 8.0)
            .clamp(minTop, media.size.height);

    final openIdx =
        items.indexWhere((i) => i.value == value).clamp(0, items.length - 1);
    final openMenuTop =
        (buttonRect.top - _menuVerticalPadding - openIdx * _itemHeight)
            .clamp(minTop, maxTop);

    var activeValue = value;

    await showGeneralDialog<void>(
      context: buttonContext,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(buttonContext).modalBarrierDismissLabel,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 210),
      transitionBuilder: (_, animation, _, _) {
        final t = animation.status == AnimationStatus.reverse
            ? Curves.easeInCubic.transform(animation.value)
            : Curves.easeOutCubic.transform(animation.value);
        final activeIdx = items
            .indexWhere((i) => i.value == activeValue)
            .clamp(0, items.length - 1);
        final currentTop = lerpDouble(buttonRect.top, openMenuTop, t)!;
        final currentHeight = lerpDouble(buttonRect.height, menuHeight, t)!;
        final listOffset = lerpDouble(
          -(_menuVerticalPadding + activeIdx * _itemHeight),
          0,
          t,
        )!;
        final selectedTextColor = Color.lerp(
          VellumPalette.textPrimary,
          accent,
          t,
        )!;
        final borderColor = Color.lerp(
          accent.withValues(alpha: 0.50),
          accent.withValues(alpha: 0.45),
          t,
        )!;
        final cardColor = Color.lerp(closedBg, menuBg, t)!;

        return Stack(
          children: [
            Positioned(
              left: left,
              top: currentTop,
              width: menuWidth,
              height: currentHeight,
              child: Material(
                color: cardColor,
                elevation: 0,
                borderRadius: BorderRadius.circular(14 + 2 * t),
                clipBehavior: Clip.antiAlias,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14 + 2 * t),
                    border: Border.all(color: borderColor),
                  ),
                  child: ClipRect(
                    child: Stack(
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          top: listOffset,
                          height: menuHeight,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: _menuVerticalPadding,
                            ),
                            child: Builder(
                              builder: (menuContext) => Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (final item in items)
                                    _buildRow(
                                      icon: item.icon,
                                      iconColor: item.value == activeValue
                                          ? accent
                                          : VellumPalette.textSecondary,
                                      label: item.label,
                                      textColor: item.value == activeValue
                                          ? selectedTextColor
                                          : VellumPalette.textPrimary,
                                      fontWeight: item.value == activeValue
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                      onTap: () {
                                        activeValue = item.value;
                                        onChanged?.call(item.value);
                                        Navigator.of(menuContext).pop();
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 12,
                          top: buttonRect.top - currentTop,
                          width: 19,
                          height: _itemHeight,
                          child: IgnorePointer(
                            child: Center(
                              child: _ChevronCheckIcon(
                                progress: t,
                                color: accent,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
      pageBuilder: (_, _, _) => const SizedBox.shrink(),
    );
  }
}

class _ChevronCheckIcon extends StatelessWidget {
  const _ChevronCheckIcon({
    required this.progress,
    required this.color,
  });

  final double progress;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size.square(18),
      painter: _ChevronCheckPainter(progress: progress, color: color),
    );
  }
}

class _ChevronCheckPainter extends CustomPainter {
  const _ChevronCheckPainter({
    required this.progress,
    required this.color,
  });

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.clamp(0.0, 1.0);
    final w = size.width;
    final h = size.height;

    final p0 = Offset.lerp(
      Offset(w * 0.24, h * 0.39),
      Offset(w * 0.22, h * 0.52),
      t,
    )!;
    final p1 = Offset.lerp(
      Offset(w * 0.50, h * 0.65),
      Offset(w * 0.42, h * 0.72),
      t,
    )!;
    final p2 = Offset.lerp(
      Offset(w * 0.76, h * 0.39),
      Offset(w * 0.80, h * 0.30),
      t,
    )!;

    final path = Path()
      ..moveTo(p0.dx, p0.dy)
      ..lineTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy);

    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.9
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _ChevronCheckPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}
