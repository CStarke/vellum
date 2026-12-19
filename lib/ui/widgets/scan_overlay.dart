import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../state/vellum_providers.dart';
import '../theme/vellum_theme.dart';
import 'scan_shelf.dart';

/// Floats over the library while it is scanned: a bookplate with a shelf that
/// fills up, then a short result. Problems stay in a card until dismissed.
///
/// Books often turn up in bursts, so they are set on the shelf one at a time,
/// catching up briefly after the scan if needed. Nothing waits on this.
class ScanOverlay extends StatefulWidget {
  const ScanOverlay({
    super.key,
    required this.status,
    required this.onDismissError,
    required this.onRetry,
    required this.onOpenSettings,
  });

  final ScanStatus status;
  final VoidCallback onDismissError;
  final VoidCallback onRetry;
  final VoidCallback onOpenSettings;

  static const resultDuration = Duration(milliseconds: 3200);

  /// Time between books landing on the shelf.
  static const _bookInterval = Duration(milliseconds: 210);

  /// Most books still to set down, however far behind the shelf is.
  static const _maxCatchUp = 7;

  @override
  State<ScanOverlay> createState() => _ScanOverlayState();
}

class _ScanOverlayState extends State<ScanOverlay> {
  Timer? _bookTimer;
  Timer? _endTimer;
  bool _visible = false;
  bool _finished = false;

  /// Books found as far as the shelf shows, and how many it has set down.
  int _count = 0;
  int _books = 0;
  String? _title;

  /// Books left to set down once the scan is over.
  int? _catchUp;

  @override
  void initState() {
    super.initState();
    if (widget.status.isScanning) {
      _begin();
      _nextBook();
    }
  }

  @override
  void didUpdateWidget(ScanOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasScanning = oldWidget.status.isScanning;
    final status = widget.status;
    if (status.isScanning && !wasScanning) {
      _begin();
    } else if (!status.isScanning && wasScanning) {
      if (status.result == null) {
        _stop();
        _visible = false;
        return;
      }
      _catchUp = math.min(_backlog, ScanOverlay._maxCatchUp);
    }
    if (_visible && !_finished && _bookTimer == null) _nextBook();
  }

  int get _backlog => math.max(0, widget.status.booksFound - _count);

  void _stop() {
    _bookTimer?.cancel();
    _bookTimer = null;
    _endTimer?.cancel();
    _endTimer = null;
  }

  void _begin() {
    _stop();
    _visible = true;
    _finished = false;
    _count = 0;
    _books = 0;
    _title = null;
    _catchUp = null;
  }

  /// Sets down the next book, then comes back for another. Called with the
  /// widget already due to rebuild.
  void _nextBook() {
    _bookTimer = null;
    final backlog = _backlog;
    final catchUp = _catchUp;
    if (backlog == 0) {
      if (catchUp != null) _finishSoon();
      return;
    }
    // When far behind, each book on the shelf stands for several found.
    final stepsLeft = catchUp ?? math.min(backlog, ScanOverlay._maxCatchUp);
    _count += (backlog / math.max(1, stepsLeft)).ceil();
    _books++;
    if (catchUp != null) _catchUp = catchUp - 1;
    final recent = widget.status.recentBooks;
    if (recent.isNotEmpty) {
      _title = recent[math.max(0, recent.length - stepsLeft)];
    }
    _bookTimer = Timer(ScanOverlay._bookInterval, () => setState(_nextBook));
  }

  void _finishSoon() {
    _endTimer ??= Timer(_books == 0 ? Duration.zero : ScanShelf.fallDuration,
        () {
      setState(() => _finished = true);
      _endTimer = Timer(ScanOverlay.resultDuration, () {
        setState(() => _visible = false);
      });
    });
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final Widget child;
    if (status.error != null) {
      child = _ErrorCard(
        key: const ValueKey('error'),
        message: status.error!,
        action: status.errorAction,
        onDismiss: widget.onDismissError,
        onRetry: widget.onRetry,
        onOpenSettings: widget.onOpenSettings,
      );
    } else if (_visible) {
      child = IgnorePointer(
        key: const ValueKey('plate'),
        child: _Bookplate(
          status: status,
          count: _count,
          books: _books,
          title: _title,
          finished: _finished,
        ),
      );
    } else {
      child = const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 320),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          children: [...previous, ?current],
        ),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween(
              begin: const Offset(0, -0.4),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        child: child,
      ),
    );
  }
}

/// Shared raised look of the bookplate and the error card.
class _Floating extends StatelessWidget {
  const _Floating({
    required this.radius,
    required this.maxWidth,
    required this.borderColor,
    required this.child,
  });

  final double radius;
  final double maxWidth;
  final Color borderColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Material(
        color: VellumPalette.surfaceElevated,
        elevation: 8,
        shadowColor: Colors.black,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: borderColor),
        ),
        child: child,
      ),
    );
  }
}

class _Bookplate extends StatelessWidget {
  const _Bookplate({
    required this.status,
    required this.count,
    required this.books,
    required this.title,
    required this.finished,
  });

  final ScanStatus status;
  final int count;
  final int books;
  final String? title;
  final bool finished;

  static String _resultText(ScanResult result) {
    final ScanResult(:added, :removed, :total) = result;
    if (added > 0) {
      final news = '$added new ${added == 1 ? 'book' : 'books'}';
      return removed > 0 ? '$news, $removed removed' : '$news on the shelf';
    }
    if (removed > 0) return '$removed ${removed == 1 ? 'book' : 'books'} removed';
    return total == 0 ? 'No audiobooks found' : "Everything's in its place";
  }

  @override
  Widget build(BuildContext context) {
    final gilt = Theme.of(context).colorScheme.primary;
    final result = finished ? status.result : null;
    final expected = status.expectedBooks;
    final total = result?.total;
    final heading = total != null
        ? '$total ${total == 1 ? 'BOOK' : 'BOOKS'} IN ALL'
        : count == 0
            ? 'CATALOGING'
            : 'CATALOGING  ·  $count';
    return Semantics(
      liveRegion: result != null,
      child: _Floating(
        radius: 5,
        maxWidth: 350,
        borderColor: VellumPalette.hairline,
        child: Padding(
          padding: const EdgeInsets.all(4),
          // The thin inner rule of an old bookplate.
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: gilt.withValues(alpha: 0.35)),
              borderRadius: BorderRadius.circular(2),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Row(
                children: [
                  ExcludeSemantics(
                    child: ScanShelf(
                      books: books,
                      // Not quite full until it is really over: books may have
                      // been added since last time.
                      progress: expected == null
                          ? null
                          : math.min(0.96, count / expected),
                      done: finished,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          heading,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: vellumTabularStyle.copyWith(
                            fontSize: 10.5,
                            letterSpacing: 1.4,
                            fontWeight: FontWeight.w600,
                            color: gilt,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          result != null
                              ? _resultText(result)
                              : title ?? 'Browsing ${status.folder}…',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: vellumDisplayStyle.copyWith(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: VellumPalette.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({
    super.key,
    required this.message,
    required this.action,
    required this.onDismiss,
    required this.onRetry,
    required this.onOpenSettings,
  });

  final String message;
  final ScanErrorAction action;
  final VoidCallback onDismiss;
  final VoidCallback onRetry;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    return Semantics(
      liveRegion: true,
      child: _Floating(
        radius: 8,
        maxWidth: 460,
        borderColor: error.withValues(alpha: 0.5),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.error_outline_rounded, size: 20, color: error),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ConstrainedBox(
                      // Several folders can each report a problem.
                      constraints: const BoxConstraints(maxHeight: 180),
                      child: SingleChildScrollView(
                        child: Text(
                          message,
                          style: const TextStyle(
                            fontSize: 13.5,
                            height: 1.4,
                            color: VellumPalette.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: onDismiss,
                    style: TextButton.styleFrom(
                      foregroundColor: VellumPalette.textSecondary,
                    ),
                    child: const Text('Dismiss'),
                  ),
                  if (action == ScanErrorAction.retry)
                    TextButton(
                      onPressed: onRetry,
                      child: const Text('Try again'),
                    ),
                  if (action == ScanErrorAction.openSettings)
                    TextButton(
                      onPressed: onOpenSettings,
                      child: const Text('Open settings'),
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
