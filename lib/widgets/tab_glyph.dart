import 'package:flutter/material.dart';

/// Filled, single-colour section glyphs for the bottom tab bar, drawn on a
/// 24 x 24 grid so every tab shares the same optical weight. Each glyph is an
/// original shape for one of Athena's sections:
///
///  * `home`     - a solid house with a doorway cut out
///  * `library`  - three books standing on a shelf
///  * `web`      - a solid globe with an equator gap and meridian ring
///  * `atsu`     - a chat bubble holding a four-point sparkle
///  * `settings` - three slider tracks with round knobs
class TabGlyph extends StatelessWidget {
  final String id;
  final Color color;
  final double size;

  const TabGlyph({super.key, required this.id, required this.color, this.size = 24});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _TabGlyphPainter(id: id, color: color)),
    );
  }
}

class _TabGlyphPainter extends CustomPainter {
  final String id;
  final Color color;
  const _TabGlyphPainter({required this.id, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 24.0;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.save();
    canvas.scale(scale);
    canvas.drawPath(_glyphPath(id), paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TabGlyphPainter oldDelegate) => oldDelegate.id != id || oldDelegate.color != color;
}

Path _glyphPath(String id) {
  switch (id) {
    case 'home':
      return _home;
    case 'library':
      return _library;
    case 'web':
      return _web;
    case 'atsu':
      return _atsu;
    default:
      return _settings;
  }
}

/// Solid house: pitched roof, squared body, doorway cut through the bottom edge.
final Path _home = () {
  final body = Path()
    ..moveTo(12, 2.5)
    ..lineTo(20.7, 9.9)
    ..lineTo(20.7, 18.5)
    ..quadraticBezierTo(20.7, 20.9, 18.3, 20.9)
    ..lineTo(5.7, 20.9)
    ..quadraticBezierTo(3.3, 20.9, 3.3, 18.5)
    ..lineTo(3.3, 9.9)
    ..close();
  final door = Path()
    ..addRRect(RRect.fromRectAndCorners(
      const Rect.fromLTRB(9.4, 13.0, 14.6, 22.4),
      topLeft: const Radius.circular(1.8),
      topRight: const Radius.circular(1.8),
    ));
  return Path.combine(PathOperation.difference, body, door);
}();

/// Three upright books of different heights resting on a shelf.
final Path _library = () {
  final p = Path()
    ..addRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(3.6, 6.2, 6.8, 16.6), const Radius.circular(1.0)))
    ..addRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(8.0, 3.4, 11.2, 16.6), const Radius.circular(1.0)))
    ..addRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(12.4, 7.8, 15.6, 16.6), const Radius.circular(1.0)));
  // A fourth book leans against the others, resting on the shelf.
  final lean = Path()..addRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(0, 0, 2.7, 11.0), const Radius.circular(0.85)));
  final matrix = Matrix4.translationValues(19.2, 18.2, 0) *
      Matrix4.rotationZ(-0.2) *
      Matrix4.translationValues(-1.35, -11.0, 0);
  final placed = lean.transform(matrix.storage);
  final shelf = Path()..addRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(2.8, 18.1, 21.2, 20.9), const Radius.circular(1.4)));
  return Path.combine(PathOperation.union, Path.combine(PathOperation.union, p, placed), shelf);
}();

/// Solid globe: a disc with an equator band removed and a meridian ring cut out.
final Path _web = () {
  final disc = Path()..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 9.2));
  final equator = Path()..addRect(const Rect.fromLTRB(1.8, 10.82, 22.2, 13.18));
  final outerRing = Path()..addOval(const Rect.fromLTRB(7.4, 2.8, 16.6, 21.2));
  final innerRing = Path()..addOval(const Rect.fromLTRB(9.15, 4.3, 14.85, 19.7));
  final meridian = Path.combine(PathOperation.difference, outerRing, innerRing);
  final withEquator = Path.combine(PathOperation.difference, disc, equator);
  return Path.combine(PathOperation.difference, withEquator, meridian);
}();

/// Speech bubble with a tail at the lower left and a sparkle cut through it.
final Path _atsu = () {
  final bubble = Path()
    ..addRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(3.0, 3.8, 21.0, 17.2), const Radius.circular(4.8)));
  final tail = Path()
    ..moveTo(6.2, 15.6)
    ..lineTo(4.4, 21.4)
    ..quadraticBezierTo(4.3, 21.9, 4.9, 21.8)
    ..lineTo(10.6, 17.0)
    ..close();
  final shape = Path.combine(PathOperation.union, bubble, tail);
  // Four-point sparkle: tips pulled out to the compass points, sides pinched in.
  const cx = 12.0;
  const cy = 10.4;
  const reach = 4.0;
  const waist = 0.95;
  final sparkle = Path()
    ..moveTo(cx, cy - reach)
    ..quadraticBezierTo(cx + waist, cy - waist, cx + reach, cy)
    ..quadraticBezierTo(cx + waist, cy + waist, cx, cy + reach)
    ..quadraticBezierTo(cx - waist, cy + waist, cx - reach, cy)
    ..quadraticBezierTo(cx - waist, cy - waist, cx, cy - reach)
    ..close();
  return Path.combine(PathOperation.difference, shape, sparkle);
}();

/// Three slider tracks; each track breaks around a round knob.
final Path _settings = () {
  final p = Path();
  void track(double y, double knobX) {
    const gap = 3.55;
    if (knobX - gap > 3.4) {
      p.addRRect(RRect.fromRectAndRadius(Rect.fromLTRB(3.4, y - 1.15, knobX - gap, y + 1.15), const Radius.circular(1.15)));
    }
    if (knobX + gap < 20.6) {
      p.addRRect(RRect.fromRectAndRadius(Rect.fromLTRB(knobX + gap, y - 1.15, 20.6, y + 1.15), const Radius.circular(1.15)));
    }
    p.addOval(Rect.fromCircle(center: Offset(knobX, y), radius: 2.5));
  }

  track(6.4, 15.2);
  track(12.0, 8.4);
  track(17.6, 13.4);
  return p;
}();
