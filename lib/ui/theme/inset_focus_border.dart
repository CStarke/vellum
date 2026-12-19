import 'package:material_ui/material_ui.dart';

/// An outline whose focus highlight is a second line just inside the resting
/// one, so a text field looks the same size whether or not it is selected.
class InsetFocusBorder extends OutlineInputBorder {
  const InsetFocusBorder({
    super.borderSide,
    super.borderRadius,
    super.gapPadding,
    this.highlight = BorderSide.none,
  });

  final BorderSide highlight;

  @override
  InsetFocusBorder copyWith({
    BorderSide? borderSide,
    BorderRadius? borderRadius,
    double? gapPadding,
    BorderSide? highlight,
  }) {
    return InsetFocusBorder(
      borderSide: borderSide ?? this.borderSide,
      borderRadius: borderRadius ?? this.borderRadius,
      gapPadding: gapPadding ?? this.gapPadding,
      highlight: highlight ?? this.highlight,
    );
  }

  @override
  InsetFocusBorder scale(double t) => InsetFocusBorder(
        borderSide: borderSide.scale(t),
        borderRadius: borderRadius * t,
        gapPadding: gapPadding * t,
        highlight: highlight.scale(t),
      );

  static InsetFocusBorder _lerp(
    InsetFocusBorder a,
    InsetFocusBorder b,
    double t,
  ) {
    return InsetFocusBorder(
      borderSide: BorderSide.lerp(a.borderSide, b.borderSide, t),
      borderRadius: BorderRadius.lerp(a.borderRadius, b.borderRadius, t)!,
      gapPadding: b.gapPadding,
      highlight: BorderSide.lerp(a.highlight, b.highlight, t),
    );
  }

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) =>
      a is InsetFocusBorder ? _lerp(a, this, t) : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) =>
      b is InsetFocusBorder ? _lerp(this, b, t) : super.lerpTo(b, t);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0.0,
    double gapPercentage = 0.0,
    TextDirection? textDirection,
  }) {
    super.paint(
      canvas,
      rect,
      gapStart: gapStart,
      gapExtent: gapExtent,
      gapPercentage: gapPercentage,
      textDirection: textDirection,
    );
    if (highlight.style == BorderStyle.none || highlight.width == 0) return;
    final inset = borderSide.width;
    OutlineInputBorder(
      borderSide: highlight,
      borderRadius: borderRadius - BorderRadius.circular(inset),
      gapPadding: gapPadding,
    ).paint(
      canvas,
      rect.deflate(inset),
      gapStart: gapStart,
      gapExtent: gapExtent,
      gapPercentage: gapPercentage,
      textDirection: textDirection,
    );
  }

  @override
  bool operator ==(Object other) =>
      super == other &&
      other is InsetFocusBorder &&
      other.highlight == highlight;

  @override
  int get hashCode => Object.hash(super.hashCode, highlight);
}
