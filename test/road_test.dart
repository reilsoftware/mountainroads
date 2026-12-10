import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mountain_roads/config.dart';
import 'package:mountain_roads/road.dart';

void main() {
  final road = Road.fromJson(File('assets/road.json').readAsStringSync());

  test('AURA recinto in La Serena: main road from the gate is 30 km/h', () {
    final m = road.match(-29.916735, -71.243321);
    expect(m.onRoad, isTrue);
    expect(m.inRecinto, isTrue);
    expect(m.limitKmh, 30);
  });

  test('Alberto Arenas Carvajal: 30 up from Casa Verde, 20 below the Gemini offices', () {
    expect(road.match(-29.917063, -71.240479).limitKmh, 30);
    final m = road.match(-29.916575, -71.241446);
    expect(m.inRecinto, isTrue);
    expect(m.limitKmh, 20);
  });

  test('Av. Juan Cisternas beside the recinto gate is not the recinto', () {
    final m = road.match(-29.916471, -71.244454);
    expect(m.onRoad, isFalse);
    expect(m.inRecinto, isTrue); // nearest of our roads, for the distance shown
  });

  test('gate is on the road', () {
    expect(road.match(-30.0462381, -70.8193721).onRoad, isTrue);
  });

  test('observatory buildings are near the road end', () {
    // Map pins are on the buildings, not the road.
    for (final (lat, lon) in [(-30.1696927, -70.8064637), (-30.2446535, -70.7493386)]) {
      expect(road.match(lat, lon).distanceM, lessThan(200));
    }
  });

  test('upper branches are matched to the right summit', () {
    expect(road.match(-30.1696927, -70.8064637).branch, 'Tololo');
    expect(road.match(-30.2446535, -70.7493386).branch, 'Rubin');
    expect(road.match(-30.2407, -70.7366).branch, 'Gemini');
  });

  test('limits from the 2020 zone report', () {
    final gemini =
        (jsonDecode(File('assets/road.json').readAsStringSync())['branches'] as List).firstWhere(
              (b) => b['name'] == 'Gemini',
            )['points']
            as List;
    // Limit at road points whose distance from the gate falls in [fromKm, toKm].
    Set<double> limitsBetween(double fromKm, double toKm) => {
      for (final p in gemini)
        if (road.match(p[0], p[1]) case final m when m.alongM >= fromKm * 1000 && m.alongM <= toKm * 1000) m.limitKmh,
    };
    expect(road.match(-30.0462381, -70.8193721).limitKmh, 50); // zone 1 at the gate
    expect(limitsBetween(2.0, 2.5), {70}); // zone 2
    expect(limitsBetween(27.0, 27.3), {30}); // zone 14 just past El Quisco
    // El Quisco to Tololo is 40 (zone 27).
    expect(road.match(-30.1696927, -70.8064637).limitKmh, 40);
    // Rubin spur from the Gemini/SOAR split is 20.
    expect(road.match(-30.2446535, -70.7493386).limitKmh, 20);
    // Zone 26 at Gemini South is 40.
    expect(road.match(-30.2407, -70.7366).limitKmh, 40);
  });

  test('Gemini and SOAR drivers never get the Rubin 20 limit', () {
    final gemini =
        (jsonDecode(File('assets/road.json').readAsStringSync())['branches'] as List).firstWhere(
              (b) => b['name'] == 'Gemini',
            )['points']
            as List;
    // Every point from zone 26 to SOAR, including the stretch shared with
    // the Rubin road before the turn-off.
    final limits = {
      for (final p in gemini)
        if (road.match(p[0], p[1]) case final m when m.alongM >= 40700) m.limitKmh,
    };
    expect(limits, {40});
    expect(road.match(-30.2380723, -70.7337158).limitKmh, 40); // SOAR
  });

  test('Vicuña is off the mountain, about 14 km from the gate', () {
    final m = road.match(-30.0319, -70.7081);
    expect(m.onRoad, isFalse);
    expect(m.distanceM, inInclusiveRange(9000, 15000));
  });

  test('speed thresholds (default 10% / 30%, voice at 50%)', () {
    expect(classify(40, 40), SpeedStatus.ok);
    expect(classify(44, 40), SpeedStatus.ok);
    expect(classify(44.5, 40), SpeedStatus.warn);
    expect(classify(52, 40), SpeedStatus.warn);
    expect(classify(52.5, 40), SpeedStatus.danger);
    expect(classify(59.5, 40), SpeedStatus.danger);
    expect(classify(60, 40), SpeedStatus.extreme);
  });

  test('alarm choices', () {
    const p0015 = Thresholds(0, 15);
    expect(classify(40, 40, p0015), SpeedStatus.ok);
    expect(classify(40.5, 40, p0015), SpeedStatus.warn);
    expect(classify(46.5, 40, p0015), SpeedStatus.danger);
    const p1020 = Thresholds(10, 20);
    expect(classify(48, 40, p1020), SpeedStatus.warn);
    expect(classify(48.5, 40, p1020), SpeedStatus.danger);
    expect(classify(60, 40, p1020), SpeedStatus.extreme);
    // Secret: 10 / 20 km/h over, so 30 and 40 in a 20 zone.
    const kmh = Thresholds(10, 20, percent: false);
    expect(classify(30, 20, kmh), SpeedStatus.ok);
    expect(classify(31, 20, kmh), SpeedStatus.warn);
    expect(classify(39, 20, kmh), SpeedStatus.warn);
    // The voice never comes before the red level: in a 20 zone both start at 40.
    expect(kmh.extremeKmh(20), 40);
    expect(classify(41, 20, kmh), SpeedStatus.danger);
    expect(classify(71, 50, kmh), SpeedStatus.danger);
    expect(classify(76, 50, kmh), SpeedStatus.extreme);
    expect(Thresholds.secretChoices, contains(const Thresholds(15, 30)));
  });

  test('20 and 30 zones: own levels, never the voice alarm', () {
    const c = AppConfig();
    expect(c.thresholdsFor(20), Thresholds.slowStandard);
    expect(c.thresholdsFor(30), Thresholds.slowStandard);
    expect(c.thresholdsFor(40), Thresholds.standard);
    // 10 / 20 km/h over in a 30 zone: yellow past 40, red past 50, no voice at 45 or 100.
    expect(classify(40, 30, c.thresholdsFor(30)), SpeedStatus.ok);
    expect(classify(41, 30, c.thresholdsFor(30)), SpeedStatus.warn);
    expect(classify(51, 30, c.thresholdsFor(30)), SpeedStatus.danger);
    expect(classify(100, 30, c.thresholdsFor(30)), SpeedStatus.danger);
    expect(classify(100, 20, Thresholds.standard), SpeedStatus.danger);
    expect(classify(60, 40, c.thresholdsFor(40)), SpeedStatus.extreme);
    expect(Thresholds.slowChoices.skip(1), Thresholds.choices);
    expect(Thresholds.fromKey(const Thresholds(20, 40).key), const Thresholds(20, 40));
  });

  test('escalating level runs 0 to 1 across the yellow range', () {
    const t = Thresholds.standard; // 10% / 30%: 44 to 52 in a 40 zone
    expect(t.warnLevel(40, 40), 0);
    expect(t.warnLevel(44, 40), 0);
    expect(t.warnLevel(48, 40), closeTo(0.5, 1e-9));
    expect(t.warnLevel(60, 40), 1);
  });

  test('alarm level keys (Settings, and old SD files)', () {
    for (final t in [...Thresholds.choices, ...Thresholds.secretChoices]) {
      expect(Thresholds.fromKey(t.key), t);
    }
    expect(Thresholds.fromKey('1530percent.txt'), const Thresholds(15, 30));
    expect(Thresholds.fromKey('1020.txt'), const Thresholds(10, 20, percent: false));
    for (final bad in ['2010.txt', '1020percent.mp3', 'ColorBlind.txt', '0000.txt', '102.txt']) {
      expect(Thresholds.fromKey(bad), isNull, reason: bad);
    }
  });

  test('Ruta 41 only counts when ruta41.txt switches it on', () {
    final json = File('assets/road.json').readAsStringSync();
    final withRuta41 = Road.fromJson(json, optional: {'ruta41'});
    final ruta41 = (jsonDecode(json)['branches'] as List).firstWhere((b) => b['name'] == 'Ruta41')['points'] as List;
    // A point on Ruta 41 about 7 km from the airport (70 from the Nov 2026 signs).
    final p = ruta41.firstWhere((p) => withRuta41.match(p[0], p[1]).alongM > 7000) as List;
    final (lat, lon) = ((p[0] as num).toDouble(), (p[1] as num).toDouble());
    expect(road.match(lat, lon).onRoad, isFalse);
    final m = withRuta41.match(lat, lon);
    expect(m.branch, 'Ruta41');
    expect(m.onRoad, isTrue);
    expect(m.limitKmh, 70);
    // The mountain roads are unchanged.
    expect(withRuta41.match(-30.2446535, -70.7493386).limitKmh, 20);
  });

  test('recorded signs override limits in their direction only', () {
    final json = File('assets/road.json').readAsStringSync();
    final pts = (jsonDecode(json)['branches'] as List).firstWhere((b) => b['name'] == 'Gemini')['points'] as List;
    final r = Road.fromJson(json);
    // First road point at least [km] from the gate.
    (double, double) at(double km) {
      final p = pts.firstWhere((p) => r.match(p[0], p[1]).alongM >= km * 1000) as List;
      return ((p[0] as num).toDouble(), (p[1] as num).toDouble());
    }

    double limit((double, double) p) => r.match(p.$1, p.$2).limitKmh;
    // Zone 4 (70) to 6.67 km, zone 5 (40) to 14.32 km, then zone 6 (70).
    final (k6, k9, k10, k12, k15) = (at(6), at(9), at(10), at(12), at(15));
    expect([limit(k9), limit(k12)], [40, 40]);
    r.applySigns(
      parseSigns('60_up.txt', '${k10.$1},${k10.$2}\n') + parseSigns('30_down.txt', '${k10.$1},${k10.$2}\nnot a line\n'),
    );
    // Same limits both ways: the up sign sets the stretch above it, the down
    // sign the stretch below it.
    expect(limit(k12), 60); // above the up sign
    expect(limit(k15), 70); // next zone change above ends it
    expect(limit(k9), 30); // below the down sign
    expect(limit(k6), 70); // zone 4 below ends it
    expect(parseSigns('ColorBlind.txt', '1,2'), isEmpty);
  });

  test('ColorBlind.txt colours', () {
    expect(parseColors('#0072B2,#F0E442,#D55E00')!.map((c) => c.toARGB32()).toList(), [
      0xFF0072B2,
      0xFFF0E442,
      0xFFD55E00,
    ]);
    expect(parseColors('0072B2, F0E442 ,D55E00'), isNotNull);
    expect(parseColors('red,green,blue'), isNull);
    expect(parseColors('#0072B2,#F0E442'), isNull);
  });
}
