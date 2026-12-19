import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../theme/rustic.dart';

/// Play/Pause button with a rounded triangle-to-bars morph and
/// circle-to-rounded-square shape transition.
class PlayPauseButton extends StatefulWidget {
  const PlayPauseButton({
    super.key,
    required this.isPlaying,
    required this.onTap,
    this.isLoading = false,
    this.size = 76,
    this.iconSize = 42,
  });

  final bool isPlaying;
  final VoidCallback onTap;
  final bool isLoading;
  final double size;
  final double iconSize;

  @override
  State<PlayPauseButton> createState() => _PlayPauseButtonState();
}

class _PlayPauseButtonState extends State<PlayPauseButton>
    with SingleTickerProviderStateMixin {
  static const Duration _morphDuration = Duration(milliseconds: 260);

  AnimationController? _controller;
  CurvedAnimation? _curved;

  AnimationController _ensureController() {
    return _controller ??= AnimationController(
      vsync: this,
      duration: _morphDuration,
      value: widget.isPlaying ? 1.0 : 0.0,
    );
  }

  CurvedAnimation _ensureCurved() {
    return _curved ??= CurvedAnimation(
      parent: _ensureController(),
      curve: Curves.easeInOutCubic,
    );
  }

  bool _shouldAnimate(BuildContext context) {
    return (ModalRoute.of(context)?.isCurrent ?? true) &&
        TickerMode.valuesOf(context).enabled;
  }

  void _syncTarget({required bool animate}) {
    final controller = _ensureController();
    final target = widget.isPlaying ? 1.0 : 0.0;
    if (animate) {
      controller.animateTo(target);
    } else if (controller.value != target) {
      controller.value = target;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_shouldAnimate(context) || !(_controller?.isAnimating ?? false)) {
      _syncTarget(animate: false);
    }
  }

  @override
  void didUpdateWidget(covariant PlayPauseButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying != oldWidget.isPlaying) {
      _syncTarget(animate: _shouldAnimate(context));
    }
  }

  @override
  void dispose() {
    _curved?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final accent = colorScheme.primary;
    final onAccent = colorScheme.onPrimary;
    final curved = _ensureCurved();
    final hitSize = widget.size < 48 ? 48.0 : widget.size;

    return Semantics(
      button: true,
      enabled: !widget.isLoading,
      label: widget.isPlaying ? 'Pause' : 'Play',
      child: Tooltip(
        message: widget.isPlaying ? 'Pause' : 'Play',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.isLoading ? null : widget.onTap,
          child: SizedBox(
            width: hitSize,
            height: hitSize,
            child: Center(
              child: AnimatedBuilder(
                animation: curved,
                builder: (context, _) {
                  final progress = curved.value;
                  final radius = lerpDouble(
                    widget.size / 2,
                    widget.size * 0.28,
                    progress,
                  )!;
                  return Container(
                    width: widget.size,
                    height: widget.size,
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(radius),
                      border: Border.all(
                        color: brassRim(accent),
                        width: widget.size * 0.02,
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x80000000),
                          blurRadius: 6,
                          offset: Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Center(
                      child: widget.isLoading
                          ? SizedBox(
                              width: widget.iconSize * 0.66,
                              height: widget.iconSize * 0.66,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: onAccent,
                              ),
                            )
                          : CustomPaint(
                              size: Size.square(widget.iconSize),
                              painter: _RoundedPlayPausePainter(
                                progress: progress,
                                color: onAccent,
                              ),
                            ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RoundedPlayPausePainter extends CustomPainter {
  const _RoundedPlayPausePainter({
    required this.progress,
    required this.color,
  });

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final corner = (s * 0.055).clamp(1.2, 3.0);

    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = corner * 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Triangle (t = 0) split into left & right halves so both morph smoothly
    // into the two vertical pause bars (t = 1).
    final triLeft = s * 0.28;
    final triRight = s * 0.78;
    final triMid = (triLeft + triRight) / 2;
    final triTop = s * 0.22;
    final triBottom = s * 0.78;
    final cy = s * 0.50;

    final barTop = s * 0.24;
    final barBottom = s * 0.76;
    final bar1Left = s * 0.27;
    final bar1Right = s * 0.37;
    final bar2Left = s * 0.63;
    final bar2Right = s * 0.73;

    final t = progress.clamp(0.0, 1.0);

    void drawMorphedQuad(List<Offset> from, List<Offset> to) {
      final path = Path();
      for (var i = 0; i < 4; i++) {
        final p = Offset(
          lerpDouble(from[i].dx, to[i].dx, t)!,
          lerpDouble(from[i].dy, to[i].dy, t)!,
        );
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      path.close();
      canvas.drawPath(path, fillPaint);
      canvas.drawPath(path, strokePaint);
    }

    // Left half -> Left pause bar
    drawMorphedQuad(
      [
        Offset(triLeft, triTop),
        Offset(triMid, (triTop + cy) / 2),
        Offset(triMid, (triBottom + cy) / 2),
        Offset(triLeft, triBottom),
      ],
      [
        Offset(bar1Left, barTop),
        Offset(bar1Right, barTop),
        Offset(bar1Right, barBottom),
        Offset(bar1Left, barBottom),
      ],
    );

    // Right half -> Right pause bar
    drawMorphedQuad(
      [
        Offset(triMid, (triTop + cy) / 2),
        Offset(triRight, cy),
        Offset(triRight, cy),
        Offset(triMid, (triBottom + cy) / 2),
      ],
      [
        Offset(bar2Left, barTop),
        Offset(bar2Right, barTop),
        Offset(bar2Right, barBottom),
        Offset(bar2Left, barBottom),
      ],
    );
  }

  @override
  bool shouldRepaint(covariant _RoundedPlayPausePainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}
