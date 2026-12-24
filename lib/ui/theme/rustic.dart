import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'vellum_theme.dart';

// The old-library look: wood, worn leather, brass and gilt.

/// Corner radius of cards, covers and small boxes.
const double vellumCornerRadius = 4;

/// Leather and cloth bindings: walnut, tan, oxblood, umber, bottle green,
/// saddle.
const List<Color> vellumLeathers = [
  Color(0xFF5E4331),
  Color(0xFF8F6C45),
  Color(0xFF653A30),
  Color(0xFF44362B),
  Color(0xFF474C3B),
  Color(0xFF77553A),
];

/// The same number for the same text on every run.
int stableSeed(String value) {
  var hash = 0x811c9dc5;
  for (var i = 0; i < value.length; i++) {
    hash ^= value.codeUnitAt(i);
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  return hash;
}

/// A book keeps its binding wherever it is drawn.
Color leatherFor(String bookId) =>
    vellumLeathers[stableSeed(bookId) % vellumLeathers.length];

/// Gold leaf for stamped titles and frames, tinted by the accent.
Color giltFor(Color accent) =>
    Color.lerp(const Color(0xFFD6B57A), accent, 0.35)!;

/// The darker edge around brass buttons and knobs.
Color brassRim(Color accent) =>
    Color.lerp(accent, const Color(0xFF1C0F06), 0.55)!;

/// An old bookplate's frame: a plain edge with a thin gilt rule just inside.
class BookplateBorder extends OutlinedBorder {
  const BookplateBorder({
    super.side = const BorderSide(color: VellumPalette.hairline),
    required this.gilt,
    this.radius = 5,
    this.isSheet = false,
  });

  final Color gilt;
  final double radius;

  /// Sheets rise from the bottom of the screen, so their frame runs off it.
  final bool isSheet;

  static const double _inset = 4;

  RRect _shape(Rect rect, double radius) => RRect.fromRectAndCorners(
    rect,
    topLeft: Radius.circular(radius),
    topRight: Radius.circular(radius),
    bottomLeft: Radius.circular(isSheet ? 0 : radius),
    bottomRight: Radius.circular(isSheet ? 0 : radius),
  );

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_shape(rect, radius));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRRect(_shape(rect.deflate(side.width), radius - side.width));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    var frame = rect;
    if (isSheet) {
      frame = Rect.fromLTRB(rect.left, rect.top, rect.right, rect.bottom + 12);
      canvas.save();
      canvas.clipRect(rect);
    }
    canvas.drawRRect(
      _shape(frame.deflate(side.width / 2), radius),
      side.toPaint(),
    );
    canvas.drawRRect(
      _shape(frame.deflate(_inset + 0.5), math.max(0, radius - 3)),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = gilt.withValues(alpha: 0.32),
    );
    if (isSheet) canvas.restore();
  }

  @override
  BookplateBorder copyWith({BorderSide? side}) => BookplateBorder(
    side: side ?? this.side,
    gilt: gilt,
    radius: radius,
    isSheet: isSheet,
  );

  @override
  ShapeBorder scale(double t) => BookplateBorder(
    side: side.scale(t),
    gilt: gilt,
    radius: radius * t,
    isSheet: isSheet,
  );

  @override
  bool operator ==(Object other) =>
      other is BookplateBorder &&
      other.side == side &&
      other.gilt == gilt &&
      other.radius == radius &&
      other.isSheet == isSheet;

  @override
  int get hashCode => Object.hash(side, gilt, radius, isSheet);
}

/// How wide [text] will be drawn in [context], so a row can keep exactly
/// enough room for it.
double _textWidth(BuildContext context, String text, TextStyle style) {
  if (text.isEmpty) return 0;
  final painter = TextPainter(
    text: TextSpan(text: text, style: DefaultTextStyle.of(context).style.merge(style)),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width.ceilToDouble() + 1;
  painter.dispose();
  return width;
}

/// Small gilt capitals with a rule running on to the edge.
class GiltHeading extends StatelessWidget {
  const GiltHeading(this.title, {super.key, this.leading, this.note});

  final String title;
  final Widget? leading;
  final String? note;

  /// The rule always shows at least this much.
  static const double _minRule = 24;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final noteStyle = vellumTabularStyle.copyWith(
      color: VellumPalette.textSecondary,
      fontSize: 12,
    );
    return Row(
      children: [
        if (leading != null) ...[leading!, const SizedBox(width: 8)],
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final noteText = note;
              final noteRoom = noteText == null
                  ? 0.0
                  : 8 + _textWidth(context, noteText, noteStyle);
              final titleRoom = math.max(
                0.0,
                constraints.maxWidth - noteRoom - 12 - _minRule,
              );
              return Row(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: titleRoom),
                    child: Text(
                      title.toUpperCase(),
                      semanticsLabel: title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: vellumDisplayStyle.copyWith(
                        color: accent,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.6,
                      ),
                    ),
                  ),
                  if (noteText != null) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(0.0, constraints.maxWidth - 12),
                      ),
                      child: Text(
                        noteText,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.clip,
                        style: noteStyle,
                      ),
                    ),
                  ],
                  const SizedBox(width: 12),
                  Expanded(
                    child: Container(
                      height: 1,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            accent.withValues(alpha: 0.45),
                            accent.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// A gilt line laid into a dark groove, showing how far along a book is.
class GiltProgressBar extends StatelessWidget {
  const GiltProgressBar({super.key, required this.value, this.height = 3});

  final double value;
  final double height;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final fraction = value.clamp(0.0, 1.0);
    return Semantics(
      value: '${(fraction * 100).round()}%',
      child: Container(
        height: height,
        width: double.infinity,
        color: const Color(0xB3000000),
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: fraction,
          heightFactor: 1,
          child: ColoredBox(color: accent),
        ),
      ),
    );
  }
}

/// The dotted line between a chapter and its time in a table of contents.
class DotLeader extends StatelessWidget {
  const DotLeader({super.key});

  @override
  Widget build(BuildContext context) => const CustomPaint(
    size: Size(double.infinity, 3),
    painter: _DotLeaderPainter(),
  );
}

class _DotLeaderPainter extends CustomPainter {
  const _DotLeaderPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = VellumPalette.textMuted;
    // Counted from the right, so the dots line up from row to row.
    for (var x = size.width - 2; x > 2; x -= 6) {
      canvas.drawCircle(Offset(x, size.height / 2), 0.75, paint);
    }
  }

  @override
  bool shouldRepaint(_DotLeaderPainter oldDelegate) => false;
}

/// A chapter title, dots, then its length.
class ContentsLine extends StatelessWidget {
  const ContentsLine({
    super.key,
    required this.title,
    required this.time,
    required this.isCurrent,
  });

  final String title;
  final String time;
  final bool isCurrent;

  /// The dots always show at least this much, with a little space each side.
  static const double _minLeader = 18 + 12;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final timeStyle = vellumTabularStyle.copyWith(
      color: isCurrent ? accent : VellumPalette.textSecondary,
      fontSize: 12.5,
      height: 1.6,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final timeRoom = math.min(width, _textWidth(context, time, timeStyle));
        final timeText = Text(
          time,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.clip,
          style: timeStyle,
        );
        final titleStyle = TextStyle(
          color: isCurrent ? accent : VellumPalette.textPrimary,
          fontWeight: isCurrent ? FontWeight.w600 : FontWeight.normal,
        );
        final titleText = Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: titleStyle,
        );
        // With big text on a small phone, the time drops under the title
        // rather than squeezing it into a sliver.
        final besideRoom = width - timeRoom - _minLeader;
        final timeIsLarge = timeRoom > width * 0.25;
        if (time.isNotEmpty &&
            (besideRoom < width * 0.5 ||
                (timeIsLarge &&
                    _textWidth(context, title, titleStyle) > besideRoom))) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              titleText,
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Expanded(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(0, 0, 6, 5),
                      child: DotLeader(),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: timeRoom),
                    child: timeText,
                  ),
                ],
              ),
            ],
          );
        }
        // On a very tight row the dots give way before the time does.
        final leader = math.min(_minLeader, width - timeRoom);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: math.max(0.0, width - timeRoom - leader),
              ),
              child: titleText,
            ),
            const Expanded(
              child: Padding(
                padding: EdgeInsets.fromLTRB(6, 0, 6, 5),
                child: DotLeader(),
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: timeRoom),
              child: timeText,
            ),
          ],
        );
      },
    );
  }
}

/// A dark groove with the played part filled in gilt.
class GrooveSliderTrackShape extends SliderTrackShape
    with BaseSliderTrackShape {
  const GrooveSliderTrackShape();

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
  }) {
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    if (rect.isEmpty) return;
    final canvas = context.canvas;
    final groove = RRect.fromRectAndRadius(rect, const Radius.circular(2));
    // Light catches the lower lip of the groove.
    canvas.drawRRect(
      groove.shift(const Offset(0, 1)),
      Paint()..color = const Color(0xFF5A4232),
    );
    canvas.drawRRect(groove, Paint()..color = const Color(0xFF0C0805));
    final line = rect.deflate(1.4);
    final rtl = textDirection == TextDirection.rtl;
    canvas.drawRect(
      Rect.fromLTRB(
        rtl ? thumbCenter.dx : line.left,
        line.top,
        rtl ? line.right : thumbCenter.dx,
        line.bottom,
      ),
      Paint()..color = sliderTheme.activeTrackColor!,
    );
  }
}

/// A small turned brass knob.
class BrassKnobShape extends SliderComponentShape {
  const BrassKnobShape({this.radius = 8});

  final double radius;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size.fromRadius(radius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    final brass = sliderTheme.thumbColor!;
    canvas.drawCircle(
      center + const Offset(0, 1.5),
      radius + 0.5,
      Paint()..color = const Color(0x80000000),
    );
    canvas.drawCircle(center, radius, Paint()..color = brass);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = brassRim(brass);
    canvas.drawCircle(center, radius - 0.5, ring);
    canvas.drawCircle(
      center,
      radius * 0.45,
      ring..color = brassRim(brass).withValues(alpha: 0.5),
    );
  }
}

/// Walnut board with grain and a knot, different for every [seed].
class WoodPlankPainter extends CustomPainter {
  const WoodPlankPainter({required this.seed, this.grainLines = 12});

  final int seed;
  final int grainLines;

  @override
  void paint(Canvas canvas, Size size) {
    final faceRect = Offset.zero & size;

    // Solid walnut wood plank face.
    final facePaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color(0xFF5A4232),
          Color(0xFF3E2C21),
          Color(0xFF2F2017),
          Color(0xFF1E140E),
        ],
        stops: [0.0, 0.16, 0.74, 1.0],
      ).createShader(faceRect);
    canvas.drawRect(faceRect, facePaint);

    // Procedural organic wood-grain fibers & subtle knot across the plank face.
    canvas.save();
    canvas.clipRect(faceRect);

    final rng = math.Random(seed);
    final phase = rng.nextDouble() * math.pi * 2;
    final grainStepY = (faceRect.height - 4.0) / grainLines;

    for (var i = 0; i < grainLines; i++) {
      final isLight = i % 3 == 0;
      final baseY = 2.5 + (i * grainStepY);
      final amp = 0.75 + rng.nextDouble() * 1.25;
      final freq = 0.015 + rng.nextDouble() * 0.014;
      final pOffset = phase + i * 0.9;

      final path = Path()..moveTo(0, baseY);
      const step = 18.0;
      for (var x = step; x <= size.width + step; x += step) {
        final y =
            baseY +
            math.sin(x * freq + pOffset) * amp +
            math.cos(x * freq * 0.45 + pOffset * 1.3) * (amp * 0.45);
        path.lineTo(x, y);
      }

      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7 + (i % 2) * 0.55
          ..color = isLight
              ? const Color(0xFF6B4F3D).withValues(alpha: 0.24)
              : const Color(0xFF19100B).withValues(alpha: 0.36),
      );
    }

    // Subtle wood knot ring.
    final knotX = size.width * (0.16 + rng.nextDouble() * 0.68);
    final knotY = faceRect.height * (0.35 + rng.nextDouble() * 0.32);
    for (var ring = 0; ring < 3; ring++) {
      final rx = 9.0 + ring * 5.5;
      final ry = 2.4 + ring * 1.5;
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(knotX, knotY),
          width: rx * 2,
          height: ry * 2,
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.85
          ..color = const Color(0xFF1A110B)
              .withValues(alpha: 0.34 - ring * 0.08),
      );
    }

    canvas.restore();

    // Subtle top edge highlight where spines sit flush.
    canvas.drawLine(
      const Offset(0, 0.5),
      Offset(size.width, 0.5),
      Paint()
        ..color = const Color(0xFF6E5340).withValues(alpha: 0.5)
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant WoodPlankPainter oldDelegate) =>
      oldDelegate.seed != seed || oldDelegate.grainLines != grainLines;
}
