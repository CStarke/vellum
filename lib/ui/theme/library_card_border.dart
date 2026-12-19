import 'package:material_ui/material_ui.dart';

/// A single ruled line to write on, as on a library card. The focus highlight
/// is a second line just above the resting one, so a text field stays the same
/// size whether or not it is selected.
class LibraryCardBorder extends OutlineInputBorder {
  const LibraryCardBorder({
    super.borderSide,
    super.borderRadius,
    super.gapPadding,
    this.highlight = BorderSide.none,
  });

  final BorderSide highlight;

  @override
  LibraryCardBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
    BorderSide? highlight,
  }) {
    return LibraryCardBorder(
      borderSide: borderSide ?? this.borderSide,
      borderRadius: borderRadius ?? this.borderRadius,
      gapPadding: gapPadding ?? this.gapPadding,
      highlight: highlight ?? this.highlight,
    );
  }

  @override
  LibraryCardBorder scale(double t) => LibraryCardBorder(
        borderSide: borderSide.scale(t),
        borderRadius: borderRadius * t,
        gapPadding: gapPadding * t,
        highlight: highlight.scale(t),
      );

  static LibraryCardBorder _lerp(
    LibraryCardBorder a,
    LibraryCardBorder b,
    double t,
  ) {
    return LibraryCardBorder(
      borderSide: BorderSide.lerp(a.borderSide, b.borderSide, t),
      borderRadius: BorderRadius.lerp(a.borderRadius, b.borderRadius, t)!,
      gapPadding: b.gapPadding,
      highlight: BorderSide.lerp(a.highlight, b.highlight, t),
    );
  }

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) =>
      a is LibraryCardBorder ? _lerp(a, this, t) : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is LibraryCardBorder ? _lerp(this, b, t) : super.lerpTo(b, t);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0.0,
    double gapPercentage = 0.0,
    TextDirection? textDirection,
  }) {
    void rule(BorderSide side, double bottom) {
      if (side.style == BorderStyle.none || side.width == 0) return;
      canvas.drawRect(
        Rect.fromLTRB(rect.left, bottom - side.width, rect.right, bottom),
        Paint()..color = side.color,
      );
    }

    rule(borderSide, rect.bottom);
    rule(highlight, rect.bottom - borderSide.width);
  }

  @override
  bool operator ==(Object other) =>
      super == other &&
      other is LibraryCardBorder &&
      other.highlight == highlight;

  @override
  int get hashCode => Object.hash(super.hashCode, highlight);
}
