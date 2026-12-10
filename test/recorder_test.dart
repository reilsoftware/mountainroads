import 'package:flutter_test/flutter_test.dart';

import 'dart:io';

import 'package:mountain_roads/mountain_map.dart';
import 'package:mountain_roads/recorder.dart';

void main() {
  final t0 = DateTime(2026, 12, 10, 20);
  // About 0.00045 deg latitude = 50 m.
  Fix fix(int s, double lat, double kmh) => Fix(t0.add(Duration(seconds: s)), lat, -70.8, 1000, 90, kmh);

  test('easyLimit rounds to 10', () {
    expect(easyLimit(44), 40);
    expect(easyLimit(45), 50);
    expect(easyLimit(57.4), 60);
  });

  test('mountainFileName', () {
    expect(mountainFileName('Los Condes'), 'Los_Condes');
    expect(mountainFileName('  '), 'NOIRLab');
    expect(mountainFileName('noirlab2'), 'noirlab2');
  });

  test('row round trip', () {
    final r = MountainRow(t0, -30.1234567, -70.7654321, 1234.5, 270, 42.3, 40, 60, 'track');
    final p = MountainRow.parse(r.toCsv())!;
    expect(p.lat, closeTo(r.lat, 1e-7));
    expect(p.lon, closeTo(r.lon, 1e-7));
    expect(p.limit, 40);
    expect(p.appLimit, 60);
    expect(p.event, 'track');
    expect(MountainRow.parse(recordingHeader), isNull);
    final blank = MountainRow.parse(MountainRow(t0, 0, 0, 0, 0, 0, null, null, 'start').toCsv())!;
    expect(blank.limit, isNull);
  });

  test('easy mode starts moving, rows by distance or time, idle stop', () {
    final lines = <String>[];
    var stopped = 0;
    final r = Recorder(write: lines.add, onStopped: () => stopped++)..easy = true;
    r.onFix(fix(0, -30, 2));
    expect(r.recording, isFalse);
    r.onFix(fix(1, -30, 44));
    expect(r.recording, isTrue);
    r.onFix(fix(2, -30.0001, 44)); // 11 m, 1 s: no row
    r.onFix(fix(3, -30.0005, 44)); // 55 m: row
    r.onFix(fix(7, -30.0006, 44)); // 4 s later: row
    final rows = parseRecording(lines.join('\n'));
    expect(rows.map((e) => e.event), ['start', 'track', 'track']);
    expect(rows.every((e) => e.limit == 40), isTrue);
    r.onFix(fix(10, -30.0006, 0));
    r.onFix(fix(10 + 14 * 60, -30.0006, 0));
    expect(r.recording, isTrue);
    r.onFix(fix(10 + 15 * 60, -30.0006, 0));
    expect(r.recording, isFalse);
    expect(stopped, 1);
    expect(parseRecording(lines.join('\n')).last.event, 'stop');
  });

  test('normal mode starts at first sign, Stop prevents restart', () {
    final lines = <String>[];
    final r = Recorder(write: lines.add, onStopped: () {});
    r.onFix(fix(0, -30, 50));
    expect(r.recording, isFalse);
    r.sign(fix(1, -30, 50), 60, down: false, appLimit: 50);
    expect(r.recording, isTrue);
    r.onFix(fix(2, -30.001, 55));
    final rows = parseRecording(lines.join('\n'));
    expect(rows.map((e) => e.event), ['start', 'sign_up', 'track']);
    expect(rows.last.limit, 60);
    expect(rows.first.appLimit, 50);
    r.stop(fix(3, -30.001, 55));
    expect(r.recording, isFalse);
    r
      ..easy = true
      ..onFix(fix(4, -30.002, 55));
    expect(r.recording, isFalse);
  });

  testWidgets('map PNG from a recording', (tester) async {
    final rows = [
      for (var i = 0; i < 200; i++)
        MountainRow(
          t0.add(Duration(seconds: 4 * i)),
          -30.2 + i * 0.0004,
          -70.8 + 0.002 * (i % 40 < 20 ? i % 20 : 20 - i % 20),
          1000 + i * 5.0,
          0,
          40,
          i < 100 ? 40 : 60,
          50,
          i == 100 ? 'sign_up' : 'track',
        ),
    ];
    final png = await tester.runAsync(() => renderMountainMap('test', rows, size: 800));
    expect(png, isNotNull);
    expect(png!.sublist(1, 4), 'PNG'.codeUnits);
    final out = Platform.environment['MAP_OUT'];
    if (out != null) File(out).writeAsBytesSync(png);
  });

  List<MountainRow> track(List<(int, double)> runs) {
    // (seconds, limit) runs, a row every 3 s.
    final rows = <MountainRow>[];
    var t = 0;
    for (final (secs, limit) in runs) {
      for (var i = 0; i < secs; i += 3) {
        rows.add(MountainRow(t0.add(Duration(seconds: t)), -30, -70, 0, 0, limit, limit, null, 'track'));
        t += 3;
      }
    }
    return rows;
  }

  List<double?> limits(List<MountainRow> rows) => [for (final r in rows) r.limit];

  test('smoothing drops a 10 s blip in a long run', () {
    final s = smoothLimits(track([(600, 40), (9, 50), (600, 40)]));
    expect(limits(s).toSet(), {40});
  });

  test('smoothing keeps real changes, short run joins the longer side', () {
    final s = smoothLimits(track([(300, 40), (120, 60), (30, 50), (300, 30)]));
    final l = limits(s);
    expect(l.first, 40);
    expect(l.last, 30);
    expect(l.contains(60), isTrue);
    expect(l.contains(50), isFalse);
    expect(l.where((x) => x == 30).length, 100 + 10);
  });

  test('signs are left alone', () {
    final rows = track([(300, 40), (6, 50), (300, 40)]);
    rows.insert(101, MountainRow(rows[101].time, -30, -70, 0, 0, 50, 50, null, 'sign_up'));
    final s = smoothLimits(rows);
    expect(s[101].limit, 50);
    expect(s.where((r) => r.event == 'track').every((r) => r.limit == 40), isTrue);
  });

  test('taps only writes just the signs', () {
    final lines = <String>[];
    final r = Recorder(write: lines.add, onStopped: () {})
      ..easy = true
      ..tapsOnly = true;
    r.onFix(fix(0, -30, 50));
    r.sign(fix(1, -30, 50), 40, down: false);
    r.onFix(fix(5, -30.001, 50));
    r.start(fix(6, -30.001, 50));
    expect(parseRecording(lines.join('\n')).map((e) => e.event), ['sign_up']);
    expect(r.recording, isFalse);
  });
}
