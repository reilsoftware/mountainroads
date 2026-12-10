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
    if (!recording) _start(f, appLimit);
    _row(f, limit, appLimit, down ? 'sign_down' : 'sign_up');
  }

  /// The Start button: record now (normal mode: limit blank until a tap).
  void start(Fix? f, {double? appLimit}) {
    if (recording) return;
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
