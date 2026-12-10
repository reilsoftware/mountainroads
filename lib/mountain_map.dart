import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'config.dart';
import 'recorder.dart';

/// Same colours as the speed zone maps (docs/speed_zones*.png).
const _limitColors = {
  10: Color(0xFF6A3D9A),
  20: Color(0xFF7B2CBF),
  30: Color(0xFFD7191C),
  40: Color(0xFFF28E00),
  50: Color(0xFFF2D300),
  60: Color(0xFF8FD14F),
  70: Color(0xFF1A7A2E),
  80: Color(0xFF17A5C8),
  90: Color(0xFF2B7BD6),
  100: Color(0xFF1F4FBF),
};

Color _colorFor(double? limit) {
  if (limit == null) return const Color(0xFF9E9E9E);
  final k = ((limit / 10).round() * 10).clamp(10, 120);
  return _limitColors[k] ?? const Color(0xFF0D2B73);
}

/// Draws NAME.png from the rows of NAME.txt: the track coloured by the
/// recorded limit, tapped signs, start, legend, scale and elevation range.
Future<Uint8List?> renderMountainMap(String name, List<MountainRow> rows, {int size = 2000}) async {
  final pts = rows.where((r) => r.event != 'stop').toList();
  if (pts.length < 2) return null;
  final lat0 = pts.map((r) => r.lat).reduce((a, b) => a + b) / pts.length;
  final kx = math.cos(lat0 * math.pi / 180);
  final xs = [for (final r in pts) r.lon * kx], ys = [for (final r in pts) r.lat];
  var minX = xs.reduce(math.min), maxX = xs.reduce(math.max);
  var minY = ys.reduce(math.min), maxY = ys.reduce(math.max);
  final span = math.max(math.max(maxX - minX, maxY - minY), 0.002);
  final cx = (minX + maxX) / 2, cy = (minY + maxY) / 2;
  minX = cx - span / 2;
  maxX = cx + span / 2;
  minY = cy - span / 2;
  maxY = cy + span / 2;
  const top = 170.0, side = 90.0, bottom = 120.0;
  final w = size.toDouble(), h = size + top + bottom;
  final plot = w - 2 * side;
  Offset at(MountainRow r) =>
      Offset(side + (r.lon * kx - minX) / (maxX - minX) * plot, top + (maxY - r.lat) / (maxY - minY) * plot);

  final rec = ui.PictureRecorder();
  final c = Canvas(rec, Rect.fromLTWH(0, 0, w, h));
  c.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFFF4F1EA));

  // Track: dark casing, then each piece in its limit's colour. A gap of more
  // than 500 m (GPS lost, or a new session) is not joined.
  final casing = Paint()
    ..color = const Color(0xFF222222)
    ..strokeWidth = 22
    ..strokeCap = StrokeCap.round;
  final pieces = <(Offset, Offset, double?)>[];
  for (var i = 1; i < pts.length; i++) {
    final a = pts[i - 1], b = pts[i];
    if (b.event == 'start' || distanceM(a.lat, a.lon, b.lat, b.lon) > 500) continue;
    pieces.add((at(a), at(b), b.limit ?? a.limit));
  }
  for (final (a, b, _) in pieces) {
    c.drawLine(a, b, casing);
  }
  for (final (a, b, l) in pieces) {
    c.drawLine(
      a,
      b,
      Paint()
        ..color = _colorFor(l)
        ..strokeWidth = 14
        ..strokeCap = StrokeCap.round,
    );
  }

  void text(
    String s,
    Offset p, {
    double size = 30,
    Color color = const Color(0xFF111111),
    bool bold = false,
    bool box = false,
  }) {
    final pb =
        ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: size, fontWeight: bold ? FontWeight.bold : FontWeight.normal))
          ..pushStyle(ui.TextStyle(color: color))
          ..addText(s);
    final para = pb.build()..layout(const ui.ParagraphConstraints(width: 1900));
    final tw = para.longestLine;
    if (box) {
      c.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(p.dx - 6, p.dy - 4, tw + 12, para.height + 8), const Radius.circular(6)),
        Paint()..color = const Color(0xEEFFFFFF),
      );
    }
    c.drawParagraph(para, p);
  }

  // Tapped signs.
  for (final r in pts.where((r) => r.isSign)) {
    final p = at(r);
    c.drawCircle(p, 20, Paint()..color = const Color(0xFFFFFFFF));
    c.drawCircle(
      p,
      20,
      Paint()
        ..color = const Color(0xFFC62828)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6,
    );
    text(
      '${r.limit?.round() ?? '?'}${r.event == 'sign_down' ? '↓' : '↑'}',
      p + const Offset(26, -18),
      size: 26,
      bold: true,
      box: true,
    );
  }
  // Start.
  final s0 = at(pts.first);
  c.drawCircle(s0, 16, Paint()..color = const Color(0xFF000000));
  text('start', s0 + const Offset(24, -16), size: 26, box: true);

  // Title and facts.
  final first = pts.first.time, last = pts.last.time;
  final km = _trackKm(pts);
  final elev = pts.map((r) => r.elevation).toList();
  text(name, const Offset(side, 30), size: 56, bold: true);
  text(
    '${_d(first)} – ${_d(last)} · ${km.toStringAsFixed(1)} km · elevation ${elev.reduce(math.min).round()}–'
    '${elev.reduce(math.max).round()} m · ${pts.length} points',
    const Offset(side, 105),
    size: 28,
    color: const Color(0xFF444444),
  );

  // Legend.
  final present = {
    for (final r in pts)
      if (r.limit != null) ((r.limit! / 10).round() * 10),
  }.toList()..sort();
  var lx = side;
  final ly = h - bottom + 30;
  for (final l in present) {
    c.drawRect(Rect.fromLTWH(lx, ly + 8, 46, 22), Paint()..color = _colorFor(l.toDouble()));
    text('$l', Offset(lx + 54, ly), size: 30);
    lx += 140;
  }
  // Scale bar: a round number of km near a fifth of the width.
  final mPerPx = span / plot * 111320;
  final target = plot / 5 * mPerPx;
  final nice = [100, 200, 500, 1000, 2000, 5000, 10000].lastWhere((m) => m <= target, orElse: () => 100);
  final bar = nice / mPerPx;
  final bx = w - side - bar, by = h - bottom + 50;
  c.drawRect(Rect.fromLTWH(bx, by, bar, 8), Paint()..color = const Color(0xFF111111));
  text(nice >= 1000 ? '${nice ~/ 1000} km' : '$nice m', Offset(bx, by - 42), size: 28);
  text('N ↑', Offset(w - side - 60, top - 50), size: 34, bold: true);

  final img = await rec.endRecording().toImage(w.round(), h.round());
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  return png?.buffer.asUint8List();
}

double _trackKm(List<MountainRow> pts) {
  var m = 0.0;
  for (var i = 1; i < pts.length; i++) {
    final d = distanceM(pts[i - 1].lat, pts[i - 1].lon, pts[i].lat, pts[i].lon);
    if (d < 500) m += d;
  }
  return m / 1000;
}

String _d(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}';
String _two(int n) => n.toString().padLeft(2, '0');

/// Reads NAME.txt and writes NAME.png next to it. Returns the PNG's path,
/// or null when there is not enough data yet.
Future<String?> buildMountainMap(String mountain) async {
  final f = File(mountainPath(mountain));
  if (!f.existsSync()) return null;
  final png = await renderMountainMap(mountainFileName(mountain), parseRecording(f.readAsStringSync()));
  if (png == null) return null;
  final out = File('$configDir/${mountainFileName(mountain)}.png')..writeAsBytesSync(png);
  return out.path;
}
