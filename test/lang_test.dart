import 'package:flutter_test/flutter_test.dart';
import 'package:mountain_roads/lang.dart';
import 'package:mountain_roads/road.dart';
import 'package:mountain_roads/tracker.dart';

void main() {
  tearDown(() => language.value = Lang.en);

  test('English by default, Chilean Spanish when chosen', () {
    expect(tr('Your Speed', 'Tu velocidad'), 'Your Speed');
    language.value = Lang.es;
    expect(tr('Your Speed', 'Tu velocidad'), 'Tu velocidad');
  });

  test('distances and alarm levels follow the language', () {
    const s = TrackerState(distanceM: 3240);
    expect(distanceText(s), 'Mountain road 3.2 km away');
    expect(const Thresholds(10, 30).description, '10% / 30% over');
    language.value = Lang.es;
    expect(distanceText(s), 'Camino del cerro a 3,2 km');
    expect(const Thresholds(10, 30).description, '10% / 30% sobre el límite');
  });
}
