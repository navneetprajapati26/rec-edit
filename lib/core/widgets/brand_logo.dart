import 'package:flutter/widgets.dart';

/// Services that RECedit publishes to. Their logos belong to Google and Meta.
enum Brand { youTube, instagram }

/// A service's logo in its own colors, or in the color of the icons around it with [plain], for
/// example on a filled button. The name always stands next to it, so it has no label of its own.
class BrandLogo extends StatelessWidget {
  const BrandLogo(this.brand, {this.size, this.plain = false, super.key});
  final Brand brand;
  final double? size;
  final bool plain;

  @override
  Widget build(BuildContext context) {
    final icons = IconTheme.of(context);
    return SizedBox.square(
      dimension: size ?? icons.size ?? 24,
      child: CustomPaint(
        painter: _LogoPainter(brand, plain ? icons.color : null),
      ),
    );
  }
}

/// A heading with the logo of the service it is about.
class BrandTitle extends StatelessWidget {
  const BrandTitle(this.brand, this.text, {this.style, super.key});
  final Brand brand;
  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      BrandLogo(brand, size: 22),
      const SizedBox(width: 10),
      Expanded(child: Text(text, style: style)),
    ],
  );
}

/// Draws in a 24 × 24 box, scaled to the widget.
class _LogoPainter extends CustomPainter {
  const _LogoPainter(this.brand, this.color);
  final Brand brand;
  final Color? color;

  static const _corner = Radius.circular(3.016);
  static final _screen = Path()
    ..moveTo(23.498, 6.186)
    ..relativeArcToPoint(
      const Offset(-2.122, -2.136),
      radius: _corner,
      clockwise: false,
    )
    ..cubicTo(19.505, 3.545, 12, 3.545, 12, 3.545)
    ..cubicTo(12, 3.545, 4.495, 3.545, 2.623, 4.05)
    ..arcToPoint(const Offset(.502, 6.186), radius: _corner, clockwise: false)
    ..cubicTo(0, 8.07, 0, 12, 0, 12)
    ..cubicTo(0, 12, 0, 15.93, .502, 17.814)
    ..relativeArcToPoint(
      const Offset(2.122, 2.136),
      radius: _corner,
      clockwise: false,
    )
    ..cubicTo(4.495, 20.455, 12, 20.455, 12, 20.455)
    ..cubicTo(12, 20.455, 19.505, 20.455, 21.377, 19.95)
    ..relativeArcToPoint(
      const Offset(2.122, -2.136),
      radius: _corner,
      clockwise: false,
    )
    ..cubicTo(24, 15.93, 24, 12, 24, 12)
    ..cubicTo(24, 12, 24, 8.07, 23.498, 6.186)
    ..close();
  static final _play = Path()
    ..moveTo(9.545, 15.568)
    ..lineTo(9.545, 8.432)
    ..lineTo(15.818, 12)
    ..close();

  static const _gradient = RadialGradient(
    center: Alignment(-.45, 1.05),
    radius: 1.25,
    colors: [
      Color(0xFFFFD600),
      Color(0xFFFF7A00),
      Color(0xFFFF0169),
      Color(0xFFD300C5),
      Color(0xFF7638FA),
    ],
    stops: [0, .25, .5, .75, 1],
  );

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final paint = Paint()..isAntiAlias = true;
    if (color case final color?) paint.color = color;
    switch (brand) {
      case Brand.youTube:
        if (color == null) paint.color = const Color(0xFFFF0033);
        canvas.drawPath(
          Path.combine(PathOperation.difference, _screen, _play),
          paint,
        );
        if (color == null) {
          canvas.drawPath(_play, Paint()..color = const Color(0xFFFFFFFF));
        }
      case Brand.instagram:
        if (color == null) {
          paint.shader = _gradient.createShader(
            const Rect.fromLTWH(0, 0, 24, 24),
          );
        }
        canvas.drawCircle(const Offset(18.406, 5.594), 1.44, paint);
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.16;
        canvas
          ..drawRRect(
            RRect.fromLTRBR(1.08, 1.08, 22.92, 22.92, const Radius.circular(6)),
            paint,
          )
          ..drawCircle(const Offset(12, 12), 5.08, paint);
    }
  }

  @override
  bool shouldRepaint(_LogoPainter old) =>
      old.brand != brand || old.color != color;
}
