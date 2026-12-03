import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/vellum_theme.dart';

/// Symmetric double-bezier pulse returning `0 -> 1 -> 0` over [t] in `0..1`.
double doubleBezierPulse(double t, {double peakAt = 0.45}) {
  final clamped = t.clamp(0.0, 1.0);
  final phase = clamped <= peakAt
      ? clamped / peakAt
      : (1.0 - clamped) / (1.0 - peakAt);
  return Curves.easeInOutCubic.transform(phase.clamp(0.0, 1.0));
}

/// Crisp, symmetric circular skip arrow with [seconds] centered inside the ring.
class SkipArrowIcon extends StatelessWidget {
  const SkipArrowIcon({
    super.key,
    required this.seconds,
    required this.isForward,
    this.arrowTurns = 0,
    this.spinDuration = const Duration(milliseconds: 500),
    this.size = 46,
    this.fontSize = 13,
    this.color = VellumPalette.textPrimary,
  });

  final int seconds;
  final bool isForward;
  final double arrowTurns;
  final Duration spinDuration;
  final double size;
  final double fontSize;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween<double>(end: arrowTurns),
            duration: spinDuration,
            curve: Curves.easeInOutCubic,
            builder: (context, turns, child) => Transform.rotate(
              angle: turns * 2 * math.pi,
              child: child,
            ),
            child: CustomPaint(
              size: Size.square(size),
              painter: _SkipArrowPainter(
                isForward: isForward,
                color: color,
              ),
            ),
          ),
          Text(
            '$seconds',
            style: vellumTabularStyle.copyWith(
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              color: color,
              height: 1,
            ),
          ),
        ],
      ),
    );
  }
}

/// Returns a transparent-overlay [ButtonStyle] for icon buttons that use
/// custom motion instead of Material splash/highlight rings.
ButtonStyle noOverlayIconButtonStyle({MaterialTapTargetSize? tapTargetSize}) =>
    IconButton.styleFrom(
      tapTargetSize: tapTargetSize,
      overlayColor: Colors.transparent,
      splashFactory: NoSplash.splashFactory,
    );

/// Interactive skip-seconds [IconButton] that spins only the arrow and pulses
/// the button scale on tap.
class SkipArrowButton extends StatefulWidget {
  const SkipArrowButton({
    super.key,
    required this.seconds,
    required this.isForward,
    required this.onTap,
    this.size = 46,
    this.fontSize = 13.5,
    this.color = VellumPalette.textPrimary,
    this.padding,
    this.constraints,
    this.tapTargetSize,
  });

  final int seconds;
  final bool isForward;
  final VoidCallback onTap;
  final double size;
  final double fontSize;
  final Color color;
  final EdgeInsetsGeometry? padding;
  final BoxConstraints? constraints;
  final MaterialTapTargetSize? tapTargetSize;

  @override
  State<SkipArrowButton> createState() => _SkipArrowButtonState();
}

class _SkipArrowButtonState extends State<SkipArrowButton>
    with SingleTickerProviderStateMixin {
  static const _spinDuration = Duration(milliseconds: 500);

  AnimationController? _pulseController;
  AnimationController get _pulse => _pulseController ??= AnimationController(
        vsync: this,
        duration: _spinDuration,
      );
  double _turns = 0;

  @override
  void dispose() {
    _pulseController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pulse = _pulse;
    return IconButton(
      tooltip: '${widget.isForward ? 'Forward' : 'Back'} ${widget.seconds}s',
      onPressed: () {
        setState(() => _turns += widget.isForward ? 1.0 : -1.0);
        pulse.forward(from: 0);
        widget.onTap();
      },
      padding: widget.padding,
      constraints: widget.constraints,
      style: noOverlayIconButtonStyle(tapTargetSize: widget.tapTargetSize),
      icon: AnimatedBuilder(
        animation: pulse,
        builder: (context, child) {
          final scale = 1.0 + 0.14 * doubleBezierPulse(pulse.value);
          return Transform.scale(scale: scale, child: child);
        },
        child: SkipArrowIcon(
          seconds: widget.seconds,
          isForward: widget.isForward,
          arrowTurns: _turns,
          spinDuration: _spinDuration,
          size: widget.size,
          fontSize: widget.fontSize,
          color: widget.color,
        ),
      ),
    );
  }
}

class _SkipArrowPainter extends CustomPainter {
  const _SkipArrowPainter({
    required this.isForward,
    required this.color,
  });

  final bool isForward;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = s * 0.38;
    final strokeWidth = (s * 0.068).clamp(1.6, 3.4);

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    const topAngle = -math.pi / 2;
    const sweepMagnitude = math.pi * 1.62; // ~292 deg arc leaving clean top gap
    final sweep = isForward ? sweepMagnitude : -sweepMagnitude;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      topAngle,
      sweep,
      false,
      paint,
    );

    // Arrowhead at the top of the circle pointing in the skip direction.
    final tip = Offset(center.dx, center.dy - radius);
    final wing = radius * 0.34;
    final dx = isForward ? -wing : wing;
    final arrowPath = Path()
      ..moveTo(tip.dx + dx, tip.dy - wing * 0.85)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(tip.dx + dx, tip.dy + wing * 0.85);
    canvas.drawPath(arrowPath, paint);
  }

  @override
  bool shouldRepaint(covariant _SkipArrowPainter oldDelegate) {
    return oldDelegate.isForward != isForward || oldDelegate.color != color;
  }
}
