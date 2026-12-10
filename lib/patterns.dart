import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'road.dart';

/// Default screen colours: normal (solid), yellow level (yield), red level and above (stop).
const defaultColors = [Color(0xFF0B3D1E), Color(0xFFF2C200), Color(0xFFC8102E)];

/// Full-screen background for the speed status: solid colour when fine;
/// solid yellow with tiled yield-triangle outlines at the yellow level;
/// solid red with tiled stop-octagon outlines at the red level and above.
/// Shapes as well as colour, so it reads without colour. Sizes were picked
/// in tools/sign_creator.html.
class AlertBackground extends StatelessWidget {
  final SpeedStatus status;
  final List<Color> colors;
  final Widget child;

  const AlertBackground({super.key, required this.status, required this.colors, required this.child});

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _PatternPainter(status, colors), child: child);
}

class _PatternPainter extends CustomPainter {
  final SpeedStatus status;
  final List<Color> colors;

  _PatternPainter(this.status, this.colors);

  static const _size = 50.0; // sign width, dp
  static const _spacing = 130.0; // centre to centre, dp
  static const _line = 5.5; // outline width, dp
  static const _opacity = 0.55;
  static const _yieldCorner = 0.18; // corner radius as a share of the sign width
  static const _octagonCorner = 0.0;

  @override
  void paint(Canvas canvas, Size size) {
    final i = switch (status) {
      SpeedStatus.ok => 0,
      SpeedStatus.warn => 1,
      _ => 2,
    };
    canvas.drawRect(Offset.zero & size, Paint()..color = colors[i]);
    if (status == SpeedStatus.ok) return;
    canvas.clipRect(Offset.zero & size);
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _line
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true
      ..color = Colors.black.withValues(alpha: _opacity);
    final warn = status == SpeedStatus.warn;
    // Rows 0.866 x spacing apart, every other row shifted by half: an even triangular grid.
    const dy = _spacing * 0.866;
    for (var row = -1; row * dy < size.height + dy; row++) {
      final y = row * dy;
      final shift = row.isOdd ? _spacing / 2 : 0.0;
      for (var x = -_spacing + shift; x < size.width + _spacing; x += _spacing) {
        final c = Offset(x, y);
        canvas.drawPath(_rounded(warn ? _yield(c) : _octagon(c), _size * (warn ? _yieldCorner : _octagonCorner)), rim);
      }
    }
  }

  /// Downward-pointing equilateral triangle, flat top, _size wide.
  List<Offset> _yield(Offset c) {
    final h = _size * math.sqrt(3) / 2;
    return [c + Offset(-_size / 2, -h / 3), c + Offset(_size / 2, -h / 3), c + Offset(0, 2 * h / 3)];
  }

  /// Regular octagon, flat top and bottom, _size across the flats.
  List<Offset> _octagon(Offset c) {
    final r = _size / 2 / math.cos(math.pi / 8);
    return [
      for (var i = 0; i < 8; i++)
        c + Offset(r * math.cos(math.pi / 8 + i * math.pi / 4), r * math.sin(math.pi / 8 + i * math.pi / 4)),
    ];
  }

  /// Closed polygon with corners rounded to radius [radius], like a sign.
  Path _rounded(List<Offset> pts, double radius) {
    final p = Path();
    final n = pts.length;
    for (var i = 0; i < n; i++) {
      final p0 = pts[(i - 1 + n) % n], p1 = pts[i], p2 = pts[(i + 1) % n];
      final v1 = p0 - p1, v2 = p2 - p1;
      final l1 = v1.distance, l2 = v2.distance;
      final ang = math.acos((v1.dx * v2.dx + v1.dy * v2.dy) / (l1 * l2));
      final t = math.min(radius / math.tan(ang / 2), math.min(l1, l2) / 2);
      final a = p1 + v1 / l1 * t, b = p1 + v2 / l2 * t;
      i == 0 ? p.moveTo(a.dx, a.dy) : p.lineTo(a.dx, a.dy);
      p.quadraticBezierTo(p1.dx, p1.dy, b.dx, b.dy);
    }
    return p..close();
  }

  @override
  bool shouldRepaint(_PatternPainter old) => old.status != status || old.colors != colors;
}
