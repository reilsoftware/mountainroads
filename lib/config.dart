import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'lang.dart';
import 'recorder.dart';
import 'road.dart';

/// User-editable settings folder on Android (needs "All files access").
const configDir = '/sdcard/MountainRoads';

/// Okabe–Ito colours (Wong, Nature Methods 2011), distinguishable with the
/// common forms of colour blindness: blue, yellow, vermillion.
const colorBlindDefaults = '#0072B2,#F0E442,#D55E00';

const _soundExts = ['mp3', 'wav', 'm4a', 'ogg'];

/// Sizes of the default alarm 1 in earlier builds (too quiet, then too
/// loud). A 1.mp3 of one of these sizes that differs from the current
/// default is an old default and is replaced.
const _oldDefaultLowMp3Bytes = {5850, 10866};

/// Sounds the "Random alarm" setting mixes in with alarm 1 (yellow) and
/// alarm 2 (red).
const randomLowAlarmSounds = ['sounds/random/mein-leben.mp3', 'sounds/random/fallout-sirene.mp3'];
const randomLoudAlarmSounds = [
  'sounds/random/r2d2_scream_converted.mp3',
  'sounds/random/red-siren-alert.mp3',
  'sounds/random/firebat-slow-down.mp3',
];

/// Built-in voice alarm for 50% or more over the limit: one picked at random.
const voiceAlarmSounds = [
  'sounds/voice/kevin_50_percent.mp3',
  'sounds/voice/kevin_killing_me.mp3',
  'sounds/voice/kevin_slow_down.mp3',
];

const _randomAlarmKey = 'randomAlarm';
const _debugModeKey = 'debugMode';

/// Debug mode (Settings): the speed limit panel becomes buttons that record
/// signs to files like 60_up.txt in the settings folder.
Future<bool> loadDebugMode() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return prefs.getBool(_debugModeKey) ?? false;
}

Future<void> saveDebugMode(bool on) async => (await SharedPreferences.getInstance()).setBool(_debugModeKey, on);

/// Debug mode: the mountain being recorded (NAME.txt), the known mountains,
/// and easy mode (speed rounded to 10 km/h taken as the limit).
const _mountainKey = 'debugMountain', _mountainsKey = 'debugMountains', _easyKey = 'debugEasy';
const _tapsOnlyKey = 'debugTapsOnly';

Future<(String, List<String>, bool, bool)> loadDebugRecording() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final list = prefs.getStringList(_mountainsKey) ?? const [defaultMountain];
  final current = prefs.getString(_mountainKey) ?? defaultMountain;
  return (
    current,
    list.contains(current) ? list : [...list, current],
    prefs.getBool(_easyKey) ?? false,
    prefs.getBool(_tapsOnlyKey) ?? false,
  );
}

Future<void> saveMountain(String name) async {
  final prefs = await SharedPreferences.getInstance();
  final list = prefs.getStringList(_mountainsKey) ?? [defaultMountain];
  if (!list.contains(name)) await prefs.setStringList(_mountainsKey, [...list, name]);
  await prefs.setString(_mountainKey, name);
}

Future<void> saveEasyMode(bool on) async => (await SharedPreferences.getInstance()).setBool(_easyKey, on);

/// Debug mode: write only the tapped signs (no continuous track).
Future<void> saveTapsOnly(bool on) async => (await SharedPreferences.getInstance()).setBool(_tapsOnlyKey, on);

final _signFile = RegExp(r'^(\d{2,3})_(up|down)\.txt$', caseSensitive: false);

/// Signs from 60_up.txt, 40_down.txt, ...: each line "lat,lon".
List<Sign> parseSigns(String fileName, String contents) {
  final m = _signFile.firstMatch(fileName);
  if (m == null) return const [];
  final limit = double.parse(m[1]!), down = m[2]!.toLowerCase() == 'down';
  return [
    for (final line in contents.split('\n'))
      if (line.split(',') case [final a, final b, ...])
        if ((double.tryParse(a.trim()), double.tryParse(b.trim())) case (final double lat, final double lon))
          Sign(limit, down, lat, lon),
  ];
}

/// The "Random alarm" switch in Settings (kept in the app, not the folder).
Future<bool> loadRandomAlarm() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload(); // may have been changed by the other isolate
  return prefs.getBool(_randomAlarmKey) ?? false;
}

Future<void> saveRandomAlarm(bool on) async => (await SharedPreferences.getInstance()).setBool(_randomAlarmKey, on);

/// On/off switches in Settings (kept in the app only).
const ruta41Toggle = 'ruta41';
const recintoToggle = 'recinto';
const _toggleDefaults = {ruta41Toggle: false, recintoToggle: true};

Future<bool> loadToggle(String name) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return prefs.getBool(name) ?? _toggleDefaults[name]!;
}

Future<void> saveToggle(String name, bool on) async => (await SharedPreferences.getInstance()).setBool(name, on);

/// Settings -> Alarms: escalating (default) or normal alarm.
const _escalatingKey = 'escalatingAlarm';

Future<bool> loadEscalating() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return prefs.getBool(_escalatingKey) ?? true;
}

Future<void> saveEscalating(bool on) async => (await SharedPreferences.getInstance()).setBool(_escalatingKey, on);

/// Settings -> Alarms: when the yellow and red alarms start (default 10% / 30%).
const _thresholdsKey = 'alarmThresholds';

Future<Thresholds> loadThresholds() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return Thresholds.fromKey(prefs.getString(_thresholdsKey) ?? '') ?? Thresholds.standard;
}

Future<void> saveThresholds(Thresholds t) async =>
    (await SharedPreferences.getInstance()).setString(_thresholdsKey, t.key);

/// Settings -> Alarms: alarm levels in 20 and 30 km/h zones (default 10 / 20 km/h over).
const _slowThresholdsKey = 'slowZoneThresholds';

Future<Thresholds> loadSlowThresholds() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  return Thresholds.fromKey(prefs.getString(_slowThresholdsKey) ?? '') ?? Thresholds.slowStandard;
}

Future<void> saveSlowThresholds(Thresholds t) async =>
    (await SharedPreferences.getInstance()).setString(_slowThresholdsKey, t.key);

/// The ReadMe shown in Settings and written to the folder. Settings always
/// shows this built-in copy, never the file on the SD card.
/// The ReadMe in the current language (the file on the SD card too).
String get readMeText => tr(_readMeEn, _readMeEs);

const _readMeEn =
    '''Mountain Roads settings folder
===============================

The app reads these files when it starts (and when you tap "Reload" in
Settings). Delete a file to go back to the default.

1.mp3   Sound for the yellow alarm (more than 10% over the limit by
        default). Replace it with your own sound. 1.wav, 1.m4a or 1.ogg
        also work.
2.mp3   Sound for the red alarm (more than 30% over by default). Same
        rules as 1.mp3.

0SecondsWarning.txt   Beep as soon as you are over the limit.
        Rename it to 10SecondsWarning.txt or 20SecondsWarning.txt to beep
        only after you have been over the limit for 10 or 20 seconds.
        When the limit goes down, you always get 5 seconds to slow down
        first, then this delay on top (0 s: 5 s, 10 s: 15 s, 20 s: 25 s).
        The screen still changes straight away.

SpeedZones.png         Map of the speed limits from Control Puerta.
SpeedZones_Ruta41.png  Map including Ruta 41 from La Serena airport.
SpeedZones_Recinto.png Map of the AURA recinto in La Serena (20 / 30 km/h).
        (All three are rewritten by the app; changes to them are not kept.)

ColorBlind.txt   If this file exists, its first line sets the three screen
        colours as hex codes: normal,over-10%,over-20%
        For example: $colorBlindDefaults
        An empty file is filled with colour-blind-friendly defaults.

NOIRLab.txt, Paranal.txt, ...   Debug mode recordings (Settings -> Debug
        mode), one file per mountain. CSV rows: time, lat, lon, elevation
        (m), heading (deg), speed, recorded limit, the app's limit, event
        (track every 50 m or 3.6 s, sign_up / sign_down for a tapped sign,
        start, stop). Signs tapped in NOIRLab.txt replace the built-in
        limit on the AURA roads from that sign on, the same both ways.
        NAME.png is the map built from NAME.txt when recording stops.
        Post-process smooths the limits and keeps the old file as
        NAME.backup.txt (Undo restores it).
        Older 60_up.txt / 40_down.txt sign files are still read.

Settings -> Alarms (kept in the app, not in this folder):
        Escalating (default) or normal alarm. Escalating: between the
        yellow and red levels the yellow beep starts at 20% volume every
        10 s and rises steadily to full volume every 5 s; past the red
        level the red alarm (or, with Random sounds, any of the sounds).
        When the alarms start: 0% / 15%, 10% / 20% or 10% / 30% over the
        limit (default 10% / 30%). In 20 and 30 km/h zones: 10 / 20 km/h
        over (default) or the same % choices, and no voice alarm. Voice
        alarm at 50% over elsewhere: always on (built into the app).

Switches in Settings -> Toggles (kept in the app, not in this folder):
        Language (English / Spanish, Chile), Random sounds, Ruta 41 alarms (from La Serena airport) and
        Recinto alarms (the AURA recinto in La Serena, Av. Juan Cisternas
        1500: 20 km/h, 30 on the main roads; on by default).

Privacy
-------
This application is developed solely to assist the driver in maintaining
proper speed. This application will never send data to the internet and
never record, transmit or share any information with anyone.
(The Android app does not even have permission to use the internet. Your
position and speed are only kept in memory while it runs.)

The required permissions are used so your phone can stay in your pocket
and still alarm you if you are going too fast. When you are not on the
Mountain Roads the app is in a sleep-like mode (GPS off, rough position
checked every 20 seconds).
''';

const _readMeEs =
    '''Carpeta de ajustes de Mountain Roads
=====================================

La app lee estos archivos al partir (y cuando tocas "Recargar" en
Ajustes). Borra un archivo para volver al valor por defecto.

1.mp3   Sonido de la alarma amarilla (más de 10% sobre el límite por
        defecto). Cámbialo por tu propio sonido. También sirven 1.wav,
        1.m4a o 1.ogg.
2.mp3   Sonido de la alarma roja (más de 30% sobre el límite por
        defecto). Mismas reglas que 1.mp3.

0SecondsWarning.txt   Suena apenas pasas el límite.
        Renómbralo a 10SecondsWarning.txt o 20SecondsWarning.txt para
        que suene solo después de 10 o 20 segundos sobre el límite.
        Cuando el límite baja, siempre tienes 5 segundos para frenar
        primero, y luego este retraso encima (0 s: 5 s, 10 s: 15 s,
        20 s: 25 s). La pantalla igual cambia altiro.

SpeedZones.png         Mapa de los límites desde Control Puerta.
SpeedZones_Ruta41.png  Mapa con la Ruta 41 desde el aeropuerto de La Serena.
SpeedZones_Recinto.png Mapa del recinto AURA en La Serena (20 / 30 km/h).
        (La app reescribe los tres; los cambios que les hagas no se guardan.)

ColorBlind.txt   Si existe, su primera línea fija los tres colores de la
        pantalla en hexadecimal: normal,amarillo,rojo
        Por ejemplo: $colorBlindDefaults
        Un archivo vacío se llena con colores aptos para daltónicos.

NOIRLab.txt, Paranal.txt, ...   Grabaciones del modo depuración (Ajustes ->
        Modo depuración), un archivo por cerro. Filas CSV: hora, lat, lon,
        altura (m), rumbo (grados), velocidad, límite grabado, límite de la
        app, evento (track cada 50 m o 3,6 s, sign_up / sign_down por señal
        tocada, start, stop). Las señales tocadas en NOIRLab.txt reemplazan
        el límite de la app en los caminos AURA desde esa señal, igual en
        ambos sentidos. NAME.png es el mapa armado desde NAME.txt al
        detener la grabación. Post-procesar suaviza los límites y guarda
        el archivo anterior como NAME.backup.txt (Deshacer lo restaura).
        Se siguen leyendo los archivos antiguos
        60_up.txt / 40_down.txt.

Ajustes -> Alarmas (guardado en la app, no en esta carpeta):
        Alarma progresiva (por defecto) o normal. Progresiva: entre los
        niveles amarillo y rojo, el pitido amarillo parte al 20% del
        volumen cada 10 s y sube de a poco hasta volumen máximo cada 5 s;
        pasado el nivel rojo, la alarma roja (o, con Sonidos al azar,
        cualquiera de los sonidos).
        Cuándo parten las alarmas: 0% / 15%, 10% / 20% o 10% / 30% sobre
        el límite (por defecto 10% / 30%). En zonas de 20 y 30 km/h: 10 /
        20 km/h sobre el límite (por defecto) o las mismas opciones en %,
        y sin alarma de voz. Alarma de voz al 50% sobre el límite en el
        resto: siempre activa (viene en la app).

Opciones en Ajustes -> Opciones (guardadas en la app, no en esta carpeta):
        Idioma (English / Español de Chile), Sonidos al azar, alarmas en la
        Ruta 41 (desde el aeropuerto de La Serena) y alarmas en el Recinto
        (recinto AURA en La Serena, Av. Juan Cisternas 1500: 20 km/h, 30 en
        las calles principales; activadas por defecto).

Privacidad
----------
Esta aplicación se desarrolló solo para ayudar al conductor a mantener
una velocidad adecuada. Nunca envía datos a internet y nunca graba,
transmite ni comparte información con nadie.
(La app de Android ni siquiera tiene permiso para usar internet. Tu
posición y velocidad solo se guardan en memoria mientras funciona.)

Los permisos requeridos sirven para que el teléfono pueda ir en tu
bolsillo y aun así avisarte si vas muy rápido. Cuando no estás en los
caminos del cerro, la app queda en un modo de reposo (GPS apagado,
posición aproximada cada 20 segundos).
''';

class AppConfig {
  final String? lowSoundPath;
  final String? loudSoundPath;
  final int alarmDelaySeconds;
  final bool ruta41;
  final bool recinto; // alarms in the AURA recinto in La Serena
  final Thresholds thresholds;
  final Thresholds slowThresholds; // 20 and 30 km/h zones

  /// The alarm levels that apply at [limitKmh].
  Thresholds thresholdsFor(double limitKmh) => isSlowZone(limitKmh) ? slowThresholds : thresholds;
  final bool escalating; // Settings -> Alarms: escalating (default) or normal
  final bool randomAlarm;
  final bool debugMode;
  final String mountain; // debug mode: recording to NAME.txt
  final List<String> mountains;
  final bool easyMode;
  final bool tapsOnly; // debug mode: write only tapped signs
  final List<Sign> signs;

  /// Normal, warn and danger colours from ColorBlind.txt, if present.
  final List<Color>? colors;
  final bool folderAvailable;

  const AppConfig({
    this.lowSoundPath,
    this.loudSoundPath,
    this.alarmDelaySeconds = 0,
    this.ruta41 = false,
    this.recinto = true,
    this.thresholds = Thresholds.standard,
    this.slowThresholds = Thresholds.slowStandard,
    this.escalating = true,
    this.randomAlarm = false,
    this.debugMode = false,
    this.mountain = defaultMountain,
    this.mountains = const [defaultMountain],
    this.easyMode = false,
    this.tapsOnly = false,
    this.signs = const [],
    this.colors,
    this.folderAvailable = false,
  });

  /// Reads the settings folder, creating the default files first. Without
  /// storage access (or off Android) this returns the built-in defaults.
  static Future<AppConfig> load() async {
    final random = await loadRandomAlarm().catchError((_) => false);
    final debug = await loadDebugMode().catchError((_) => false);
    var ruta41 = await loadToggle(ruta41Toggle).catchError((_) => false);
    var recinto = await loadToggle(recintoToggle).catchError((_) => true);
    language.value = await loadLanguage().catchError((_) => Lang.en);
    final escalating = await loadEscalating().catchError((_) => true);
    var thresholds = await loadThresholds().catchError((_) => Thresholds.standard);
    final slowThresholds = await loadSlowThresholds().catchError((_) => Thresholds.slowStandard);
    final (mountain, mountains, easy, tapsOnly) = await loadDebugRecording().catchError(
      (_) => (defaultMountain, const [defaultMountain], false, false),
    );
    final fallback = AppConfig(
      mountain: mountain,
      mountains: mountains,
      easyMode: easy,
      tapsOnly: tapsOnly,
      randomAlarm: random,
      debugMode: debug,
      ruta41: ruta41,
      recinto: recinto,
      escalating: escalating,
      thresholds: thresholds,
      slowThresholds: slowThresholds,
    );
    if (defaultTargetPlatform != TargetPlatform.android) return fallback;
    try {
      final dir = Directory(configDir);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      await _writeDefaults();
      // Older versions used files for these switches: take their setting
      // once, then remove them (Settings -> Toggles now).
      final prefs = await SharedPreferences.getInstance();
      for (final (name, onFiles, offFile) in [
        (ruta41Toggle, ['ruta41.txt', 'ruta41_on.txt'], 'ruta41_off.txt'),
        (recintoToggle, ['recinto_on.txt'], 'recinto_off.txt'),
      ]) {
        final files = [...onFiles, offFile].map((f) => File('$configDir/$f')).where((f) => f.existsSync()).toList();
        if (files.isEmpty) continue;
        final on = onFiles.any(_exists);
        await prefs.setBool(name, on);
        if (name == ruta41Toggle) ruta41 = on;
        if (name == recintoToggle) recinto = on;
        for (final f in files) {
          f.deleteSync();
        }
      }
      // Older versions set the alarm levels with a file like 1530percent.txt:
      // take a non-default one once (if not chosen in Settings yet), then
      // remove them all (Settings -> Alarms now).
      final levelFiles = Directory(configDir)
          .listSync()
          .whereType<File>()
          .where((f) => Thresholds.fromKey(f.uri.pathSegments.last) != null)
          .toList();
      if (levelFiles.isNotEmpty) {
        final old = levelFiles.map((f) => Thresholds.fromKey(f.uri.pathSegments.last)!).toList();
        final picked = old.where((t) => t.key != '1020percent').firstOrNull;
        if (picked != null && !prefs.containsKey(_thresholdsKey)) {
          await saveThresholds(picked);
          thresholds = picked;
        }
        for (final f in levelFiles) {
          f.deleteSync();
        }
      }
      return AppConfig(
        lowSoundPath: _find('1'),
        loudSoundPath: _find('2'),
        alarmDelaySeconds: _exists('20SecondsWarning.txt')
            ? 20
            : _exists('10SecondsWarning.txt')
            ? 10
            : 0,
        ruta41: ruta41,
        recinto: recinto,
        thresholds: thresholds,
        slowThresholds: slowThresholds,
        escalating: escalating,
        randomAlarm: random,
        debugMode: debug,
        mountain: mountain,
        mountains: mountains,
        easyMode: easy,
        tapsOnly: tapsOnly,
        signs: _readSigns(),
        colors: _readColors(),
        folderAvailable: true,
      );
    } on FileSystemException {
      return fallback;
    }
  }

  /// Signs from the older 60_up.txt-style files, and the signs tapped into
  /// NOIRLab.txt (the AURA roads; other mountains have no built-in road).
  static List<Sign> _readSigns() {
    final noirlab = File(mountainPath(defaultMountain));
    return [
      for (final f in Directory(configDir).listSync().whereType<File>())
        if (_signFile.hasMatch(f.uri.pathSegments.last)) ...parseSigns(f.uri.pathSegments.last, f.readAsStringSync()),
      if (noirlab.existsSync())
        for (final r in parseRecording(noirlab.readAsStringSync()))
          if (r.isSign && r.limit != null) Sign(r.limit!, r.event == 'sign_down', r.lat, r.lon),
    ];
  }

  static bool _exists(String name) => File('$configDir/$name').existsSync();

  static String? _find(String base) {
    for (final ext in _soundExts) {
      if (_exists('$base.$ext')) return '$configDir/$base.$ext';
    }
    return null;
  }

  static Future<void> _writeDefaults() async {
    File('$configDir/ReadMe.txt').writeAsStringSync(readMeText);
    // App-owned files: refreshed every start so they match this version.
    for (final (asset, name) in [
      ('docs/speed_zones.png', 'SpeedZones.png'),
      ('docs/speed_zones_ruta41.png', 'SpeedZones_Ruta41.png'),
      ('docs/speed_zones_recinto.png', 'SpeedZones_Recinto.png'),
    ]) {
      final bytes = await rootBundle.load(asset);
      File('$configDir/$name').writeAsBytesSync(bytes.buffer.asUint8List());
    }
    final oldLow = File('$configDir/1.mp3');
    if (oldLow.existsSync() && _oldDefaultLowMp3Bytes.contains(oldLow.lengthSync())) {
      final current = (await rootBundle.load('assets/sounds/beep_low.mp3')).buffer.asUint8List();
      if (!listEquals(oldLow.readAsBytesSync(), current)) oldLow.deleteSync();
    }
    for (final (base, asset) in [('1', 'beep_low'), ('2', 'beep_loud')]) {
      if (_find(base) == null) {
        final bytes = await rootBundle.load('assets/sounds/$asset.mp3');
        File('$configDir/$base.mp3').writeAsBytesSync(bytes.buffer.asUint8List());
      }
    }
    if (!['0', '10', '20'].any((n) => _exists('${n}SecondsWarning.txt'))) {
      File('$configDir/0SecondsWarning.txt').writeAsStringSync('');
    }
    final cb = File('$configDir/ColorBlind.txt');
    if (cb.existsSync() && cb.readAsStringSync().trim().isEmpty) {
      cb.writeAsStringSync('$colorBlindDefaults\n');
    }
  }

  static List<Color>? _readColors() {
    final f = File('$configDir/ColorBlind.txt');
    if (!f.existsSync()) return null;
    final line = f.readAsLinesSync().map((l) => l.trim()).firstWhere((l) => l.contains(','), orElse: () => '');
    final colors = parseColors(line);
    return colors ?? parseColors(colorBlindDefaults);
  }
}

/// "#0072B2,#F0E442,#D55E00" -> three colours, or null if malformed.
List<Color>? parseColors(String line) {
  final parts = line.split(',').map((p) => p.trim().replaceFirst('#', '')).toList();
  if (parts.length < 3) return null;
  final out = <Color>[];
  for (final p in parts.take(3)) {
    final v = int.tryParse(p.length == 6 ? 'FF$p' : p, radix: 16);
    if (v == null || (p.length != 6 && p.length != 8)) return null;
    out.add(Color(v));
  }
  return out;
}
