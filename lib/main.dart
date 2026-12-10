import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'config.dart';
import 'patterns.dart';
import 'recorder.dart';
import 'road.dart';
import 'service.dart';
import 'settings.dart';
import 'tracker.dart';
import 'lang.dart';

bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;

void main() => runApp(const MountainRoadsApp());

class MountainRoadsApp extends StatefulWidget {
  const MountainRoadsApp({super.key});

  @override
  State<MountainRoadsApp> createState() => _MountainRoadsAppState();
}

class _MountainRoadsAppState extends State<MountainRoadsApp> {
  @override
  void initState() {
    super.initState();
    language.addListener(_languageChanged);
    loadLanguage().then((l) => language.value = l).ignore();
  }

  @override
  void dispose() {
    language.removeListener(_languageChanged);
    super.dispose();
  }

  // Every screen, including the ones under Settings, shows the new language.
  void _languageChanged() {
    if (mounted) rebuildAll(context);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Mountain Roads',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
    home: const SpeedScreen(),
  );
}

class SpeedScreen extends StatefulWidget {
  const SpeedScreen({super.key});

  @override
  State<SpeedScreen> createState() => _SpeedScreenState();
}

class _SpeedScreenState extends State<SpeedScreen> with WidgetsBindingObserver {
  TrackerState _state = const TrackerState();
  StreamSubscription<Map<String, dynamic>?>? _serviceSub;
  Tracker? _localTracker; // iOS: tracking runs inside the app
  AppConfig _config = const AppConfig();
  String? _permissionProblem;
  bool _needsAlways = false;
  bool _signDown = false; // debug mode: direction of the signs being recorded

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable();
    _setup();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _serviceSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // Coming back from Settings may have changed permissions.
    if (s == AppLifecycleState.resumed) _setup();
    if (s == AppLifecycleState.paused || s == AppLifecycleState.hidden) _setVisible(false);
  }

  /// Tells the tracker whether the speed is on screen (full GPS) or not.
  void _setVisible(bool on) =>
      _isAndroid ? FlutterBackgroundService().invoke('visible', {'on': on}) : _localTracker?.setVisible(on);

  Future<void> _setup() async {
    await Permission.notification.request();
    if (!await Permission.locationWhenInUse.request().isGranted) {
      return setState(
        () => _permissionProblem = tr(
          'Location permission is needed to show your speed.',
          'Se necesita el permiso de ubicación para mostrar tu velocidad.',
        ),
      );
    }
    // "Allow all the time" lets tracking restart after a reboot.
    final always = await Permission.locationAlways.request().isGranted;
    if (_isAndroid) await Permission.ignoreBatteryOptimizations.request();
    _config = await AppConfig.load();
    setState(() {
      _permissionProblem = null;
      _needsAlways = !always;
    });

    if (_isAndroid) {
      await startTrackingService(startOnBoot: always);
      final service = FlutterBackgroundService();
      _serviceSub ??= service.on('state').listen((m) {
        if (m == null || !mounted) return;
        final s = TrackerState.fromMap(m);
        // The service may have started (or restarted) after we said the
        // app is on screen.
        if (s.sleeping && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) _setVisible(true);
        setState(() => _state = s);
      });
      service.invoke('getState');
    } else if (_localTracker == null) {
      _localTracker = Tracker((s) {
        if (mounted) setState(() => _state = s);
      });
      await _localTracker!.start();
    }
    _setVisible(true);
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
    // Files or SD card access may have changed.
    final config = await AppConfig.load();
    _isAndroid ? FlutterBackgroundService().invoke('reload') : await _localTracker?.reload();
    if (mounted) {
      setState(() {
        if (config.debugMode && !_config.debugMode) _signDown = false; // up by default
        _config = config;
      });
    }
  }

  /// Debug mode: record a sign at the current position in NAME.txt (on the
  /// AURA roads its limit is used at once).
  void _recordSign(int limit) {
    final s = _state, messenger = ScaffoldMessenger.of(context);
    void say(String text) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
    if (s.lat == null || s.lon == null) return say(tr('No GPS position yet', 'Todavía no hay posición GPS'));
    if (!_config.folderAvailable) {
      return say(
        tr(
          'Could not save: allow SD card access in Settings',
          'No se pudo guardar: permite el acceso a la tarjeta SD en Ajustes',
        ),
      );
    }
    if (_isAndroid) {
      FlutterBackgroundService().invoke('sign', {'limit': limit, 'down': _signDown});
    } else {
      _localTracker?.sign(limit, down: _signDown);
    }
    say('$limit ${_signDown ? '↓' : '↑'} → ${mountainFileName(_config.mountain)}.txt');
  }

  void _setRecording(bool on) {
    if (_isAndroid) {
      FlutterBackgroundService().invoke(on ? 'recStart' : 'recStop');
    } else {
      on ? _localTracker?.startRecording() : _localTracker?.stopRecording();
    }
  }

  void _testSound() => _isAndroid ? FlutterBackgroundService().invoke('testSound') : _localTracker?.testSound();

  @override
  Widget build(BuildContext context) {
    final s = _state;
    final speed = _Panel(
      title: tr('Your Speed', 'Tu velocidad'),
      unit: 'km/h',
      child: Text(
        s.speedKmh == null ? '--' : s.speedKmh!.round().toString(),
        style: const TextStyle(fontSize: 200, fontWeight: FontWeight.bold, color: Colors.white, height: 1),
      ),
    );
    final limit = _config.debugMode
        ? _SignPad(
            limit: s.hasFix && s.onRoad ? s.limitKmh!.round().toString() : (s.hasFix ? 'X' : '--'),
            down: _signDown,
            onDirection: (down) => setState(() => _signDown = down),
            onSign: _recordSign,
            status: _recordingStatus(s),
            recording: s.recording,
            onRecording: _config.tapsOnly ? null : _setRecording,
          )
        : _Panel(
            title: tr('Speed Limit', 'Límite de velocidad'),
            unit: s.onRoad ? 'km/h' : '',
            child: !s.hasFix
                ? const Text('--', style: TextStyle(fontSize: 200, color: Colors.white70, height: 1))
                : s.onRoad
                ? _LimitSign(limit: s.limitKmh!)
                // Not on the mountain roads: no limit to show.
                : const Text(
                    'X',
                    style: TextStyle(fontSize: 200, fontWeight: FontWeight.bold, color: Colors.white70, height: 1),
                  ),
          );
    final portrait = MediaQuery.orientationOf(context) == Orientation.portrait;

    final panels = portrait
        ? Column(
            children: [
              Expanded(child: speed),
              const SizedBox(height: 24),
              Expanded(child: limit),
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: speed),
              const SizedBox(width: 24),
              Expanded(child: limit),
            ],
          );

    return Scaffold(
      floatingActionButton: FloatingActionButton.small(
        tooltip: tr('Settings', 'Ajustes'),
        onPressed: _openSettings,
        backgroundColor: Colors.black54,
        foregroundColor: Colors.white,
        child: const Icon(Icons.settings),
      ),
      body: AlertBackground(
        status: s.status,
        colors: _config.colors ?? defaultColors,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                Row(
                  children: [
                    const Text('Mountain Roads', style: TextStyle(fontSize: 18, color: Colors.white70)),
                    const Spacer(),
                    IconButton(
                      tooltip: tr('Test sounds', 'Probar sonidos'),
                      icon: const Icon(Icons.volume_up, color: Colors.white70),
                      onPressed: _testSound,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Expanded(
                  // Dark backing keeps the numbers readable over the patterns.
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: s.status == SpeedStatus.ok ? Colors.transparent : Colors.black.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: panels,
                  ),
                ),
                const SizedBox(height: 16),
                _statusLine(s),
                if (_permissionProblem != null || _needsAlways) ...[
                  const SizedBox(height: 12),
                  Text(
                    _permissionProblem ??
                        tr(
                          'Set Location to "Allow all the time" so speed is watched after a restart.',
                          'Pon la ubicación en "Permitir todo el tiempo" para vigilar la velocidad después de reiniciar.',
                        ),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 16, color: Colors.white),
                  ),
                  TextButton(onPressed: openAppSettings, child: Text(tr('Open settings', 'Abrir ajustes'))),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// "● REC noirlab2 · Easy · 123 rows" for the debug pad.
  String _recordingStatus(TrackerState s) {
    final name = mountainFileName(_config.mountain);
    if (_config.tapsOnly) return '$name · ${tr('signs only', 'solo señales')} · ${s.recRows}';
    final mode = _config.easyMode ? tr('Easy', 'Fácil') : tr('Normal', 'Normal');
    if (s.recording) return '● REC $name · $mode · ${s.recRows}';
    if (_config.easyMode) return '$name · $mode · ${tr('starts when moving', 'parte al moverte')}';
    return '$name · $mode · ${tr('starts at the first sign', 'parte con la primera señal')}';
  }

  Widget _statusLine(TrackerState s) {
    const style = TextStyle(fontSize: 22, color: Colors.white);
    if (s.error != null) return Text(s.error!, textAlign: TextAlign.center, style: style);
    if (!s.hasFix) {
      return Text(
        tr('Waiting for GPS…', 'Esperando GPS…'),
        style: const TextStyle(fontSize: 22, color: Colors.white70),
      );
    }
    if (s.onRoad) return const SizedBox.shrink();
    return Column(
      children: [Text(distanceText(s), textAlign: TextAlign.center, style: style)],
    );
  }
}

/// Debug mode: a 3x4 grid in place of the speed limit. Top row: the current
/// limit and the up / down direction; below, one button per sign limit.
class _SignPad extends StatelessWidget {
  final String limit;
  final bool down;
  final ValueChanged<bool> onDirection;
  final ValueChanged<int> onSign;

  final String status;
  final bool recording;
  final ValueChanged<bool>? onRecording;

  const _SignPad({
    required this.limit,
    required this.down,
    required this.onDirection,
    required this.onSign,
    required this.status,
    required this.recording,
    required this.onRecording,
  });

  static const _limits = [20, 30, 40, 50, 60, 70, 80, 90, 100];

  Widget _cell(Widget child, {VoidCallback? onTap, bool selected = false}) => Expanded(
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: Material(
        color: selected ? Colors.white : Colors.black54,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: FittedBox(
                child: DefaultTextStyle(
                  style: TextStyle(
                    fontSize: 48,
                    fontWeight: FontWeight.bold,
                    color: selected ? Colors.black : Colors.white,
                  ),
                  child: IconTheme(
                    data: IconThemeData(size: 56, color: selected ? Colors.black : Colors.white),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Column(
    children: [
      // Recording: what, where to, and Start / Stop.
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        child: Row(
          children: [
            Expanded(
              child: Text(
                status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 16, color: recording ? Colors.redAccent : Colors.white70),
              ),
            ),
            if (onRecording != null)
              FilledButton.tonalIcon(
                onPressed: () => onRecording!(!recording),
                icon: Icon(recording ? Icons.stop : Icons.fiber_manual_record),
                label: Text(recording ? tr('Stop', 'Detener') : tr('Start', 'Iniciar')),
              ),
          ],
        ),
      ),
      Expanded(
        child: Row(
          children: [
            _cell(
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(tr('limit', 'límite'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.normal)),
                  Text(limit),
                ],
              ),
            ),
            _cell(const Icon(Icons.arrow_upward), selected: !down, onTap: () => onDirection(false)),
            _cell(const Icon(Icons.arrow_downward), selected: down, onTap: () => onDirection(true)),
          ],
        ),
      ),
      for (var r = 0; r < 3; r++)
        Expanded(
          child: Row(
            children: [for (final l in _limits.skip(r * 3).take(3)) _cell(Text('$l'), onTap: () => onSign(l))],
          ),
        ),
    ],
  );
}

/// A titled panel whose main value scales to fill the space.
class _Panel extends StatelessWidget {
  final String title;
  final String unit;
  final Widget child;

  const _Panel({required this.title, required this.unit, required this.child});

  @override
  Widget build(BuildContext context) => Column(
    children: [
      FittedBox(
        child: Text(
          title,
          style: const TextStyle(fontSize: 34, color: Colors.white, fontWeight: FontWeight.w500),
        ),
      ),
      const SizedBox(height: 12),
      Expanded(child: FittedBox(child: child)),
      const SizedBox(height: 8),
      // Keep the unit row even when empty so both panels line up.
      Text(unit.isEmpty ? ' ' : unit, style: const TextStyle(fontSize: 28, color: Colors.white70)),
    ],
  );
}

class _LimitSign extends StatelessWidget {
  final double limit;

  const _LimitSign({required this.limit});

  @override
  Widget build(BuildContext context) => Container(
    width: 220,
    height: 220,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: Colors.white,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.red.shade700, width: 24),
    ),
    child: Text(
      limit.round().toString(),
      style: const TextStyle(fontSize: 96, fontWeight: FontWeight.bold, color: Colors.black),
    ),
  );
}
