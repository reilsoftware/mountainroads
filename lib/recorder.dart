import 'dart:io';
import 'dart:math' as math;

import 'config.dart';

/// Debug mode recording: everything for one mountain goes in NAME.txt in the
/// settings folder (NOIRLab.txt by default), one CSV row per line:
///   time,lat,lon,elevation_m,heading_deg,speed_kmh,limit_kmh,app_limit_kmh,event
/// event: track (every [rowEveryM] or [rowEvery]), sign_up / sign_down (a
/// tapped speed sign), start, stop.
const recordingHeader = 'time,lat,lon,elevation_m,heading_deg,speed_kmh,limit_kmh,app_limit_kmh,event';

/// A track row every 50 m, or every 3.6 s (50 m at 50 km/h), whichever first.
const rowEveryM = 50.0;
const rowEvery = Duration(milliseconds: 3600);

/// Recording stops by itself after this long standing still.
const idleStop = Duration(minutes: 15);

/// Below this the car counts as standing still.
const stillKmh = 1.0;

/// Easy mode starts recording once moving at least this fast.
const easyStartKmh = 5.0;

/// The default mountain (the AURA roads the app knows).
const defaultMountain = 'NOIRLab';

/// "Los Condes" -> "Los_Condes": safe as a file name.
String mountainFileName(String name) {
  final clean = name.trim().replaceAll(RegExp(r'\s+'), '_').replaceAll(RegExp(r'[^A-Za-z0-9_\-áéíóúñÁÉÍÓÚÑ]'), '');
  return clean.isEmpty ? defaultMountain : clean;
}

String mountainPath(String name) => '$configDir/${mountainFileName(name)}.txt';

/// Easy mode: the driver is taken to be at the limit, rounded to 10 km/h.
double easyLimit(double speedKmh) => (speedKmh / 10).round() * 10.0;

class Fix {
  final DateTime time;
  final double lat, lon, elevation, heading, speedKmh;

  const Fix(this.time, this.lat, this.lon, this.elevation, this.heading, this.speedKmh);
}

class MountainRow {
  final DateTime time;
  final double lat, lon, elevation, heading, speedKmh;
  final double? limit, appLimit;
  final String event;

  const MountainRow(
    this.time,
    this.lat,
    this.lon,
    this.elevation,
    this.heading,
    this.speedKmh,
    this.limit,
    this.appLimit,
    this.event,
  );

  String toCsv() => [
    time.toIso8601String(),
    lat.toStringAsFixed(7),
    lon.toStringAsFixed(7),
    elevation.toStringAsFixed(1),
    heading.toStringAsFixed(0),
    speedKmh.toStringAsFixed(1),
    limit?.toStringAsFixed(0) ?? '',
    appLimit?.toStringAsFixed(0) ?? '',
    event,
  ].join(',');

  static MountainRow? parse(String line) {
    final f = line.trim().split(',');
    if (f.length < 9 || line.startsWith('#') || f[0] == 'time') return null;
    final time = DateTime.tryParse(f[0]);
    final n = [for (final s in f.sublist(1, 6)) double.tryParse(s)];
    if (time == null || n.contains(null)) return null;
    return MountainRow(time, n[0]!, n[1]!, n[2]!, n[3]!, n[4]!, double.tryParse(f[6]), double.tryParse(f[7]), f[8]);
  }

  bool get isSign => event == 'sign_up' || event == 'sign_down';
}

List<MountainRow> parseRecording(String contents) => [for (final l in contents.split('\n')) ?MountainRow.parse(l)];

double distanceM(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371000.0;
  final p1 = lat1 * math.pi / 180, p2 = lat2 * math.pi / 180;
  final dp = p2 - p1, dl = (lon2 - lon1) * math.pi / 180;
  final a = math.sin(dp / 2) * math.sin(dp / 2) + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) * math.sin(dl / 2);
  return 2 * r * math.asin(math.sqrt(a));
}

/// Decides what to write and when; [write] appends one line to the file.
/// Normal mode (assumes driving up): starts at the first tapped sign, rows
/// carry the last tapped limit. Easy mode: starts once moving, rows carry
/// the speed rounded to 10 km/h. Stops with [stop] or after [idleStop]
/// standing still; [onStopped] then builds the map.
class Recorder {
  final void Function(String line) write;
  final void Function() onStopped;

  bool easy = false;
  bool tapsOnly = false; // only sign rows, no track
  bool recording = false;
  bool _userStopped = false; // Stop pressed: no automatic restart
  double? _signLimit; // normal mode: last tapped limit
  Fix? _lastRow;
  DateTime? _stillSince;
  int rows = 0;

  Recorder({required this.write, required this.onStopped});

  void _row(Fix f, double? limit, double? appLimit, String event) {
    write(MountainRow(f.time, f.lat, f.lon, f.elevation, f.heading, f.speedKmh, limit, appLimit, event).toCsv());
    rows++;
  }

  double? _limit(Fix f) => easy ? easyLimit(f.speedKmh) : _signLimit;

  void _start(Fix f, double? appLimit) {
    recording = true;
    _userStopped = false;
    _stillSince = null;
    _row(f, _limit(f), appLimit, 'start');
    _lastRow = f;
  }

  /// A GPS fix while debug mode is on.
  void onFix(Fix f, {double? appLimit}) {
    if (tapsOnly) return;
    if (!recording) {
      if (easy && !_userStopped && f.speedKmh >= easyStartKmh) _start(f, appLimit);
      return;
    }
    if (f.speedKmh < stillKmh) {
      _stillSince ??= f.time;
      if (f.time.difference(_stillSince!) >= idleStop) _stop(f, appLimit, byUser: false);
      return;
    }
    _stillSince = null;
    final last = _lastRow;
    if (last == null ||
        distanceM(last.lat, last.lon, f.lat, f.lon) >= rowEveryM ||
        f.time.difference(last.time) >= rowEvery) {
      _row(f, _limit(f), appLimit, 'track');
      _lastRow = f;
    }
  }

  /// A tapped speed sign (both modes). In normal mode this starts recording.
  void sign(Fix f, double limit, {required bool down, double? appLimit}) {
    _signLimit = limit;
    if (tapsOnly) {
      _row(f, limit, appLimit, down ? 'sign_down' : 'sign_up');
      return;
    }
    if (!recording) _start(f, appLimit);
    _row(f, limit, appLimit, down ? 'sign_down' : 'sign_up');
  }

  /// The Start button: record now (normal mode: limit blank until a tap).
  void start(Fix? f, {double? appLimit}) {
    if (recording || tapsOnly) return;
    _userStopped = false;
    if (f != null) _start(f, appLimit);
    // Without a fix yet: easy mode starts on the first moving fix.
  }

  /// The Stop button.
  void stop(Fix? f, {double? appLimit}) => _stop(f, appLimit, byUser: true);

  void _stop(Fix? f, double? appLimit, {required bool byUser}) {
    _userStopped = _userStopped || byUser;
    if (!recording) return;
    recording = false;
    if (f != null) _row(f, _limit(f), appLimit, 'stop');
    _lastRow = null;
    _stillSince = null;
    onStopped();
  }

  /// A new mountain or mode: start over (the old session is closed).
  void reset() {
    recording = false;
    _userStopped = false;
    _signLimit = null;
    _lastRow = null;
    _stillSince = null;
    rows = 0;
  }
}

/// Appends [line] to NAME.txt, creating it with the header first.
void appendRecording(String mountain, String line) {
  final f = File(mountainPath(mountain));
  if (!f.existsSync()) f.writeAsStringSync('$recordingHeader\n');
  f.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
}

/// Post-processing: a run of the same limit shorter than this is a blip
/// (40 for ten minutes, 50 for ten seconds: the 50 goes).
const smoothMinRun = Duration(seconds: 60);

/// Gaps between rows count at most this much (idle stops and separate
/// drives don't make a run look long).
const _maxRowGap = Duration(seconds: 10);

/// Limits with blips removed. Tapped signs are kept as they are and don't
/// count; a short run takes the limit of its neighbours when they agree,
/// else of the longer neighbour. Shortest runs go first.
List<MountainRow> smoothLimits(List<MountainRow> rows, {Duration minRun = smoothMinRun}) {
  final idx = [
    for (var i = 0; i < rows.length; i++)
      if (!rows[i].isSign && rows[i].limit != null) i,
  ];
  if (idx.isEmpty) return rows;
  final limits = [for (final i in idx) rows[i].limit!];
  final weight = <Duration>[
    for (var k = 0; k < idx.length; k++)
      if (k + 1 < idx.length)
        () {
          final d = rows[idx[k + 1]].time.difference(rows[idx[k]].time);
          return d.isNegative ? Duration.zero : (d > _maxRowGap ? _maxRowGap : d);
        }()
      else
        Duration.zero,
  ];
  while (true) {
    // Runs as (start, end exclusive, length).
    final runs = <(int, int, Duration)>[];
    for (var k = 0; k < limits.length;) {
      var e = k;
      var len = Duration.zero;
      while (e < limits.length && limits[e] == limits[k]) {
        len += weight[e];
        e++;
      }
      runs.add((k, e, len));
      k = e;
    }
    if (runs.length < 2) break;
    var s = -1;
    for (var r = 0; r < runs.length; r++) {
      if (runs[r].$3 < minRun && (s < 0 || runs[r].$3 < runs[s].$3)) s = r;
    }
    if (s < 0) break;
    final prev = s > 0 ? runs[s - 1] : null, next = s + 1 < runs.length ? runs[s + 1] : null;
    final double to;
    if (prev == null) {
      to = limits[next!.$1];
    } else if (next == null) {
      to = limits[prev.$1];
    } else if (limits[prev.$1] == limits[next.$1] || prev.$3 >= next.$3) {
      to = limits[prev.$1];
    } else {
      to = limits[next.$1];
    }
    for (var k = runs[s].$1; k < runs[s].$2; k++) {
      limits[k] = to;
    }
  }
  final out = List.of(rows);
  for (var k = 0; k < idx.length; k++) {
    final r = rows[idx[k]];
    if (r.limit != limits[k]) {
      out[idx[k]] = MountainRow(
        r.time,
        r.lat,
        r.lon,
        r.elevation,
        r.heading,
        r.speedKmh,
        limits[k],
        r.appLimit,
        r.event,
      );
    }
  }
  return out;
}

String backupPath(String name) => '$configDir/${mountainFileName(name)}.backup.txt';

/// Smooths NAME.txt in place after copying it to NAME.backup.txt. Returns
/// the number of rows changed, or null when there is no file.
int? postProcessMountain(String mountain) {
  final f = File(mountainPath(mountain));
  if (!f.existsSync()) return null;
  final text = f.readAsStringSync();
  final rows = parseRecording(text);
  final smooth = smoothLimits(rows);
  var changed = 0;
  for (var i = 0; i < rows.length; i++) {
    if (!identical(rows[i], smooth[i])) changed++;
  }
  File(backupPath(mountain)).writeAsStringSync(text, flush: true);
  f.writeAsStringSync('$recordingHeader\n${[for (final r in smooth) '${r.toCsv()}\n'].join()}', flush: true);
  return changed;
}

bool hasBackup(String mountain) => File(backupPath(mountain)).existsSync();

/// Puts NAME.backup.txt back as NAME.txt (undoes the last post-process).
bool undoPostProcess(String mountain) {
  final b = File(backupPath(mountain));
  if (!b.existsSync()) return false;
  File(mountainPath(mountain)).writeAsStringSync(b.readAsStringSync(), flush: true);
  b.deleteSync();
  return true;
}
