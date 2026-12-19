import 'dart:math' as math;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart';

import '../theme/vellum_theme.dart';

/// A small wooden shelf of worn old books. Each new one drops into place with
/// a puff of dust, and a gilt line along the plank shows progress.
class ScanShelf extends StatefulWidget {
  const ScanShelf({
    super.key,
    required this.books,
    this.progress,
    this.done = false,
  });

  /// How many books have been set down so far.
  final int books;

  /// 0 to 1, or null when there is no telling how long the scan will take.
  final double? progress;
  final bool done;

  static const fallDuration = Duration(milliseconds: 420);

  @override
  State<ScanShelf> createState() => _ScanShelfState();
}

class _ScanShelfState extends State<ScanShelf>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);

  /// Seconds of animation so far. Keeps counting across ticker restarts.
  final _time = ValueNotifier<double>(0);
  double _tickerBase = 0;

  /// When each book started falling.
  final _droppedAt = <int, double>{};

  /// First visible slot; glides along once the shelf is full.
  double _scroll = 0;
  double? _doneAt;
  bool _still = false;

  double get _scrollTarget =>
      math.max(0, widget.books - _ShelfPainter.slots).toDouble();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = MediaQuery.disableAnimationsOf(context);
    _update(0);
  }

  @override
  void didUpdateWidget(ScanShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    _update(oldWidget.books);
  }

  void _update(int previousBooks) {
    if (widget.books < previousBooks) {
      _droppedAt.clear();
      _scroll = 0;
      previousBooks = 0;
    }
    for (var i = previousBooks; i < widget.books; i++) {
      _droppedAt.putIfAbsent(i, () => _time.value);
    }
    _doneAt = widget.done ? (_doneAt ?? _time.value) : null;
    if (_still) {
      _ticker.stop();
      _scroll = _scrollTarget;
    } else if (!_ticker.isActive) {
      _tickerBase = _time.value;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    final now = _tickerBase + elapsed.inMicroseconds / 1e6;
    final dt = now - _time.value;
    _scroll += (_scrollTarget - _scroll) * (1 - math.exp(-dt * 10));
    _time.value = now;
    final doneAt = _doneAt;
    if (doneAt != null && now - doneAt > 1.6) {
      _scroll = _scrollTarget;
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: const Size(80, 38),
        painter: _ShelfPainter(
          state: this,
          books: widget.books,
          progress: widget.done ? 1 : widget.progress,
          still: _still,
          gilt: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}

class _ShelfPainter extends CustomPainter {
  _ShelfPainter({
    required this.state,
    required this.books,
    required this.progress,
    required this.still,
    required this.gilt,
  }) : super(repaint: state._time);

  final _ScanShelfState state;
  final int books;
  final double? progress;
  final bool still;
  final Color gilt;

  static const slots = 7;
  static const _slotWidth = 10.6;
  static const _plankHeight = 5.0;
  static const _headroom = 14.0;
  static const _heights = [25.0, 21.0, 27.0, 23.0, 26.0, 20.0, 24.0, 22.0];
  static const _widths = [9.0, 10.0, 8.0, 10.0, 9.0];

  /// Leather and cloth: walnut, tan, oxblood, umber, bottle green, saddle.
  static const _bindings = [
    Color(0xFF5E4331),
    Color(0xFF8F6C45),
    Color(0xFF653A30),
    Color(0xFF44362B),
    Color(0xFF474C3B),
    Color(0xFF77553A),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final now = state._time.value;
    final floor = size.height - _plankHeight;
    final scroll = state._scroll;

    canvas.save();
    canvas.clipRect(Rect.fromLTRB(2.6, -_headroom, size.width, size.height));
    for (var i = math.max(0, scroll.floor()); i < books; i++) {
      final x = 3 + (i - scroll) * _slotWidth;
      _paintBook(canvas, i, x, floor, now);
    }
    canvas.restore();
    _paintPlank(canvas, size, floor, now);
  }

  void _paintBook(Canvas canvas, int i, double x, double floor, double now) {
    const fall = 0.42;
    final age = still ? 100.0 : now - (state._droppedAt[i] ?? -100);
    final width = _widths[i % _widths.length];
    final height = _heights[i % _heights.length];

    var lift = 0.0;
    var lean = 0.0;
    final landed = age - fall;
    if (landed < 0) {
      final t = age / fall;
      lift = (floor + _headroom) * (1 - t * t);
      lean = 0.07 * (1 - t);
    } else {
      // Rocks as it settles, then shifts its weight now and then.
      lean = 0.1 * math.exp(-7 * landed) * math.sin(20 * landed).abs();
      if (i == books - 1 && state._doneAt == null && landed > 0.9) {
        lean += 0.09 * math.max(0, math.sin(2.4 * (landed - 0.9)));
      }
      _paintDust(canvas, i, x + width / 2, floor, landed);
    }

    canvas.save();
    canvas.translate(x + width, floor - lift);
    canvas.rotate(lean);
    final spine = Rect.fromLTWH(-width, -height, width, height);
    final binding = _bindings[(i * 5 + i ~/ 6 * 2) % _bindings.length];
    final shape = RRect.fromRectAndCorners(
      spine,
      topLeft: const Radius.circular(1.5),
      topRight: const Radius.circular(1.5),
    );
    // Darker at the edges, so the spine looks rounded and worn.
    canvas.drawRRect(
      shape,
      Paint()
        ..shader = LinearGradient(
          colors: [
            Color.lerp(binding, Colors.black, 0.4)!,
            Color.lerp(binding, VellumPalette.textPrimary, 0.12)!,
            Color.lerp(binding, Colors.black, 0.45)!,
          ],
          stops: const [0, 0.4, 1],
        ).createShader(spine),
    );
    final gold = Paint()..color = gilt.withValues(alpha: 0.6);
    for (final y in [-height + 3.5, -height + 5.5, -4.5]) {
      canvas.drawRect(Rect.fromLTWH(-width + 1, y, width - 2, 0.8), gold);
    }
    if (i.isEven) {
      // A title label.
      canvas.drawRect(
        Rect.fromLTWH(-width + 2, -height + 9, width - 4, 5),
        Paint()..color = VellumPalette.textPrimary.withValues(alpha: 0.28),
      );
    }
    // Lamplight passes over the spines when the job is done.
    final doneAt = state._doneAt;
    if (doneAt != null && !still) {
      final distance = (x - ((now - doneAt) * 130 - 25)) / 9;
      final glow = 0.35 * math.exp(-distance * distance);
      if (glow > 0.01) {
        canvas.drawRRect(
          shape,
          Paint()..color = const Color(0xFFFFE2B0).withValues(alpha: glow),
        );
      }
    }
    canvas.restore();
  }

  void _paintDust(Canvas canvas, int i, double x, double floor, double age) {
    const life = 0.6;
    if (age > life) return;
    final t = age / life;
    final dust = Paint()
      ..color = const Color(0xFFCDB898).withValues(alpha: 0.55 * (1 - t));
    for (var k = 0; k < 6; k++) {
      final side = k.isEven ? 1 : -1;
      final reach = 5.0 + (i * 3 + k * 5) % 7;
      final spread = 1 - (1 - t) * (1 - t);
      canvas.drawCircle(
        Offset(
          x + side * (3 + reach * spread),
          floor - 1 - (1.5 + k * 1.1) * spread,
        ),
        0.7 + 0.8 * t,
        dust,
      );
    }
  }

  void _paintPlank(Canvas canvas, Size size, double top, double now) {
    final plank = Rect.fromLTRB(0, top, size.width, size.height);
    canvas.drawRRect(
      RRect.fromRectAndRadius(plank, const Radius.circular(1)),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF7A5A3E), Color(0xFF3F2D20)],
        ).createShader(plank),
    );
    void inlay(double left, double right) => canvas.drawRect(
          Rect.fromLTRB(left, top + 1.9, right, top + 3.3),
          Paint()..color = gilt,
        );
    canvas.drawRect(
      Rect.fromLTRB(2, top + 1.9, size.width - 2, top + 3.3),
      Paint()..color = const Color(0x66000000),
    );
    final length = size.width - 4;
    final filled = progress;
    if (filled != null) {
      if (filled > 0) inlay(2, 2 + length * filled);
    } else if (!still) {
      final segment = length * 0.3;
      final left = (length + segment) * (now / 2.2 % 1) - segment;
      inlay(
        2 + math.max(0, left),
        2 + math.min(length, left + segment),
      );
    }
  }

  @override
  bool shouldRepaint(_ShelfPainter old) => true;
}
