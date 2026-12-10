import 'dart:convert';
import 'dart:math' as math;

import 'lang.dart';

/// Within this distance of the road centreline you count as "on the mountain".
const double onRoadThresholdM = 40;

/// Branch names of the AURA recinto roads in La Serena start with this.
const recintoPrefix = 'Recinto';

const double _refLat = -30.15 * math.pi / 180;
const double _mPerDeg = 111320;

/// Equirectangular projection around the observatories; accurate to well
/// under a metre over the ~40 km of road.
({double x, double y}) _toXY(double lat, double lon) => (x: lon * _mPerDeg * math.cos(_refLat), y: lat * _mPerDeg);

class RoadMatch {
  final double distanceM;
  final double alongM;
  final String branch;
  final double limitKmh;

  /// A road that is not ours (e.g. Av. Juan Cisternas beside the recinto)
  /// is nearer than [branch]: the driver is on that road instead.
  final bool elsewhere;

  const RoadMatch(this.distanceM, this.alongM, this.branch, this.limitKmh, {this.elsewhere = false});

  bool get onRoad => distanceM <= onRoadThresholdM && !elsewhere;

  /// In the AURA recinto in La Serena (20 km/h, main roads 30), not on the mountain roads.
  bool get inRecinto => branch.startsWith(recintoPrefix);
}

/// A speed sign recorded in debug mode (files like 60_up.txt): from this
/// point on, driving up (or down) the mountain, the limit is [limitKmh]
/// until the next zone change or sign. The limits are the same in both
/// directions: an up sign sets the stretch above it, a down sign the
/// stretch below it.
class Sign {
  final double limitKmh;
  final bool down;
  final double lat, lon;

  const Sign(this.limitKmh, this.down, this.lat, this.lon);
}

class _Branch {
  final String name;
  final List<double> xs, ys, cum;

  /// A road near the recinto that is not ours (no limit of its own).
  final bool other;

  /// (startAlongM, limitKmh), sorted; the last start at or before the
  /// position applies. The same going up and down.
  List<(double, double)> zones;

  _Branch(this.name, this.xs, this.ys, this.cum, this.zones, {this.other = false});

  double limitAt(double along) {
    var limit = zones.first.$2;
    for (final z in zones) {
      if (z.$1 > along) break;
      limit = z.$2;
    }
    return limit;
  }

  /// Sets [limit] from [from] to [to]; beyond [to] the limit stays as it was.
  void _setRange(double from, double to, double limit) {
    final after = limitAt(to);
    zones = [
      for (final z in zones)
        if (z.$1 < from || z.$1 >= to) z,
      (from, limit),
      if (to.isFinite && !zones.any((z) => z.$1 == to)) (to, after),
    ]..sort((a, c) => a.$1.compareTo(c.$1));
  }

  /// A sign at [along]: going up it covers the stretch to the next change
  /// above; going down, the stretch to the previous change below.
  void applySign(double along, double limit, {required bool down}) {
    if (down) {
      final below = zones.lastWhere((z) => z.$1 < along, orElse: () => zones.first).$1;
      _setRange(below < along ? below : 0, along, limit);
    } else {
      final above = zones.firstWhere((z) => z.$1 > along, orElse: () => (double.infinity, 0)).$1;
      _setRange(along, above, limit);
    }
  }

  /// (squared distance, along) of the nearest point on this branch.
  (double, double) project(({double x, double y}) p) {
    var bestD = double.infinity;
    var bestAlong = 0.0;
    for (var i = 0; i < xs.length - 1; i++) {
      final ax = xs[i], ay = ys[i];
      final dx = xs[i + 1] - ax, dy = ys[i + 1] - ay;
      final len2 = dx * dx + dy * dy;
      final t = len2 == 0 ? 0.0 : (((p.x - ax) * dx + (p.y - ay) * dy) / len2).clamp(0.0, 1.0);
      final ex = p.x - (ax + t * dx), ey = p.y - (ay + t * dy);
      final d2 = ex * ex + ey * ey;
      if (d2 < bestD) {
        bestD = d2;
        bestAlong = cum[i] + t * (cum[i + 1] - cum[i]);
      }
    }
    return (bestD, bestAlong);
  }
}

class Road {
  final List<_Branch> _branches;
  final bool placeholderLimits;

  Road._(this._branches, this.placeholderLimits);

  /// Branches marked "optional" (e.g. ruta41) are only loaded when named in
  /// [optional].
  factory Road.fromJson(String source, {Set<String> optional = const {}}) {
    final data = jsonDecode(source) as Map<String, dynamic>;
    final branches = <_Branch>[];
    for (final b in data['branches'] as List) {
      final opt = b['optional'] as String?;
      if (opt != null && !optional.contains(opt)) continue;
      final xs = <double>[], ys = <double>[], cum = <double>[];
      for (final p in b['points'] as List) {
        final xy = _toXY((p[0] as num).toDouble(), (p[1] as num).toDouble());
        cum.add(xs.isEmpty ? 0 : cum.last + math.sqrt(math.pow(xy.x - xs.last, 2) + math.pow(xy.y - ys.last, 2)));
        xs.add(xy.x);
        ys.add(xy.y);
      }
      final zones = [for (final z in b['zones'] as List) ((z[0] as num).toDouble(), (z[1] as num).toDouble())];
      branches.add(_Branch(b['name'] as String, xs, ys, cum, zones, other: b['kind'] == 'other'));
    }
    return Road._(branches, data['placeholder_limits'] == true);
  }

  /// Nearest point on any branch of the road. The limits are the same
  /// driving up and down.
  RoadMatch match(double lat, double lon) {
    final p = _toXY(lat, lon);
    var bestD = double.infinity;
    var bestAlong = 0.0;
    late _Branch bestBranch;
    var otherD = double.infinity;
    for (final b in _branches) {
      final (d2, along) = b.project(p);
      if (b.other) {
        if (d2 < otherD) otherD = d2;
      } else if (d2 < bestD) {
        bestD = d2;
        bestAlong = along;
        bestBranch = b;
      }
    }
    return RoadMatch(
      math.sqrt(bestD),
      bestAlong,
      bestBranch.name,
      bestBranch.limitAt(bestAlong),
      elsewhere: otherD <= bestD, // a tie (a junction) is the other road
    );
  }

  /// Recorded signs override the zone limits from where they stand to the
  /// next zone change or sign in their direction, and the same stretch then
  /// has that limit both ways. A sign counts for every branch it is on (the
  /// branches share the lower road).
  void applySigns(Iterable<Sign> signs) {
    for (final s in signs) {
      final p = _toXY(s.lat, s.lon);
      for (final b in _branches) {
        if (b.other) continue;
        final (d2, along) = b.project(p);
        if (d2 > onRoadThresholdM * onRoadThresholdM) continue;
        b.applySign(along, s.limitKmh, down: s.down);
      }
    }
  }
}

/// ok, warn (yellow), danger (red), and extreme: 50% or more over the limit
/// (red screen, the built-in voice alarm).
enum SpeedStatus { ok, warn, danger, extreme }

/// How far over the limit the two alarms start: a percentage of the limit
/// or km/h. Picked in Settings -> Alarms.
class Thresholds {
  final int warn;
  final int danger;
  final bool percent;

  const Thresholds(this.warn, this.danger, {this.percent = true});

  /// Always on: the voice alarm from this far over the limit (and past the red one).
  static const extremePercent = 50;

  static const standard = Thresholds(10, 30);

  /// Settings -> Alarms.
  static const choices = [Thresholds(0, 15), Thresholds(10, 20), Thresholds(10, 30)];

  /// Settings -> Alarms, 20 and 30 km/h zones: the same choices, plus 10 / 20
  /// km/h over (the default there).
  static const slowStandard = Thresholds(10, 20, percent: false);
  static const slowChoices = [slowStandard, ...choices];

  /// Settings -> Alarms -> Secret.
  static const secretChoices = [Thresholds(10, 20, percent: false), Thresholds(15, 30)];

  /// "1530percent" -> 15 / 30 %, "1020" -> 10 / 20 km/h (".txt" allowed), else null.
  static Thresholds? fromKey(String name) {
    final m = RegExp(r'^(\d\d)(\d\d)(percent)?(\.txt)?$', caseSensitive: false).firstMatch(name);
    if (m == null) return null;
    final warn = int.parse(m[1]!), danger = int.parse(m[2]!);
    if (warn < 0 || danger <= warn) return null;
    return Thresholds(warn, danger, percent: m[3] != null);
  }

  String get key => '${_two(warn)}${_two(danger)}${percent ? 'percent' : ''}';

  String get description => tr(
    percent ? '$warn% / $danger% over' : '$warn / $danger km/h over',
    percent ? '$warn% / $danger% sobre el límite' : '$warn / $danger km/h sobre el límite',
  );

  /// Short label for the menus, e.g. "10% / 30%" or "10 / 20 km/h".
  String get label => percent ? '$warn% / $danger%' : '$warn / $danger km/h';

  @override
  bool operator ==(Object other) =>
      other is Thresholds && other.warn == warn && other.danger == danger && other.percent == percent;

  @override
  int get hashCode => Object.hash(warn, danger, percent);

  static String _two(int n) => n.toString().padLeft(2, '0');

  double _over(double limitKmh, int by) => percent ? limitKmh * (1 + by / 100) : limitKmh + by;

  /// Speeds where the yellow, red and voice alarms start.
  double warnKmh(double limitKmh) => _over(limitKmh, warn);
  double dangerKmh(double limitKmh) => _over(limitKmh, danger);
  double extremeKmh(double limitKmh) => math.max(dangerKmh(limitKmh), limitKmh * (1 + extremePercent / 100));

  /// 0 at the yellow alarm's start, 1 at the red one's (for the escalating alarm).
  double warnLevel(double speedKmh, double limitKmh) {
    final lo = warnKmh(limitKmh), hi = dangerKmh(limitKmh);
    return ((speedKmh - lo) / (hi - lo)).clamp(0.0, 1.0);
  }
}

/// 20 and 30 km/h zones have their own alarm levels and no voice alarm.
const slowZoneMaxKmh = 30.0;
bool isSlowZone(double limitKmh) => limitKmh <= slowZoneMaxKmh;

/// ok: up to the first threshold over the limit (default 10%), warn: more
/// than that, danger: more than the second threshold (default 30%),
/// extreme: 50% or more over (and past the second threshold), never in a
/// 20 or 30 km/h zone.
SpeedStatus classify(double speedKmh, double limitKmh, [Thresholds t = Thresholds.standard]) {
  if (!isSlowZone(limitKmh) && speedKmh >= t.extremeKmh(limitKmh)) return SpeedStatus.extreme;
  if (speedKmh > t.dangerKmh(limitKmh)) return SpeedStatus.danger;
  if (speedKmh > t.warnKmh(limitKmh)) return SpeedStatus.warn;
  return SpeedStatus.ok;
}
