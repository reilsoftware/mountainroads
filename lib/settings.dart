import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import 'config.dart';
import 'lang.dart';
import 'mountain_map.dart';
import 'recorder.dart';
import 'road.dart';

bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;

const _channel = MethodChannel('mountain_roads/settings');

/// Opens an Android settings page (see MainActivity.openSettings); app info on iOS.
Future<void> _openPage(String page) async {
  if (!_isAndroid) {
    await openAppSettings();
    return;
  }
  await _channel.invokeMethod<bool>('openSettings', {'page': page});
}

/// One line in the permissions list: its status, how to switch it on, and
/// which Android settings page tapping its name opens.
class _Item {
  final String Function() _title, _detail;
  final bool required;
  final Future<bool> Function() check;
  final Future<void> Function() enable;
  final String page;
  final bool turnOn; // button says "Turn on" rather than "Allow"

  const _Item(
    this._title,
    this._detail, {
    required this.check,
    required this.enable,
    required this.page,
    this.required = true,
    this.turnOn = false,
  });

  String get title => _title();
  String get detail => _detail();
  String get action => turnOn ? tr('Turn on', 'Activar') : tr('Allow', 'Permitir');
  String get done => turnOn ? tr('On', 'Activado') : tr('Allowed', 'Permitido');

  factory _Item.permission(
    String Function() title,
    String Function() detail,
    Permission p,
    String page, {
    bool required = true,
  }) => _Item(
    title,
    detail,
    required: required,
    page: page,
    check: () => p.isGranted,
    enable: () async {
      if ((await p.request()).isPermanentlyDenied) await _openPage(page);
    },
  );
}

final _sdItem = _Item.permission(
  () => tr('SD card access (optional)', 'Acceso a la tarjeta SD (opcional)'),
  () => tr(
    'Lets the app use the settings folder $configDir: your own sounds, colours, and debug files.',
    'Permite que la app use la carpeta de ajustes $configDir: tus propios sonidos, colores y archivos de depuración.',
  ),
  Permission.manageExternalStorage,
  'allFiles',
  required: false,
);

final _items = [
  _Item(
    () => tr('Location switched on', 'Ubicación activada'),
    () => tr(
      'The phone\'s main Location switch (quick settings).',
      'El interruptor principal de Ubicación del teléfono (ajustes rápidos).',
    ),
    page: 'location',
    turnOn: true,
    check: Geolocator.isLocationServiceEnabled,
    enable: () => _openPage('location'),
  ),
  _Item.permission(
    () => tr('Location', 'Ubicación'),
    () => tr('Needed to measure your speed.', 'Necesaria para medir tu velocidad.'),
    Permission.locationWhenInUse,
    'app',
  ),
  _Item.permission(
    () => tr('Location all the time', 'Ubicación todo el tiempo'),
    () => tr(
      'Keeps watching speed after a restart and with the app closed.',
      'Sigue vigilando la velocidad después de reiniciar y con la app cerrada.',
    ),
    Permission.locationAlways,
    'app',
  ),
  _Item.permission(
    () => tr('Notifications', 'Notificaciones'),
    () => tr(
      'Shows the "Mountain Roads" status while it runs.',
      'Muestra el estado de "Mountain Roads" mientras funciona.',
    ),
    Permission.notification,
    'notifications',
  ),
  if (_isAndroid)
    _Item.permission(
      () => tr('Battery: unrestricted', 'Batería: sin restricciones'),
      () => tr('Stops Android from putting the app to sleep.', 'Evita que Android ponga la app a dormir.'),
      Permission.ignoreBatteryOptimizations,
      'battery',
    ),
  if (_isAndroid)
    _Item(
      () => tr('Google Location Accuracy (optional)', 'Precisión de ubicación de Google (opcional)'),
      () => tr(
        'Faster, battery-friendly location using Wi-Fi and mobile networks. Without it the app uses GPS only.',
        'Ubicación más rápida y que gasta menos batería, usando Wi-Fi y redes móviles. Sin ella la app usa solo GPS.',
      ),
      required: false,
      page: 'googleAccuracy',
      turnOn: true,
      check: () async => await _channel.invokeMethod<bool>('googleAccuracy') ?? false,
      enable: () => _channel.invokeMethod<bool>('enableGoogleAccuracy'),
    ),
  if (_isAndroid) _sdItem,
];

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

/// Keeps permission states and the config fresh (also after coming back
/// from an Android settings page). Shared by all the settings pages.
mixin _Live<T extends StatefulWidget> on State<T>, WidgetsBindingObserver {
  final Map<_Item, bool> _on = {};
  AppConfig _config = const AppConfig();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    for (final item in _items) {
      try {
        _on[item] = await item.check();
      } catch (_) {
        _on[item] = false;
      }
    }
    final config = await AppConfig.load(); // also creates the folder's files
    if (_isAndroid && config.folderAvailable != _config.folderAvailable) _reloadService();
    if (mounted) setState(() => _config = config);
  }

  Future<void> _enable(_Item item) async {
    await item.enable();
    await _refresh();
    // A new location source (e.g. Google accuracy) helps the tracker too.
    _reloadService();
  }

  Widget _row(_Item item) => ListTile(
    leading: Icon(
      Icons.circle,
      color: _on[item] == true
          ? Colors.green
          : item.required
          ? Colors.red
          : Colors.grey,
    ),
    title: Text(item.title, style: const TextStyle(decoration: TextDecoration.underline)),
    subtitle: Text(item.detail),
    onTap: () => _openPage(item.page),
    trailing: _on[item] == true
        ? Text(item.done, style: const TextStyle(color: Colors.green))
        : TextButton(onPressed: () => _enable(item), child: Text(item.action)),
  );
}

void _reloadService() {
  if (_isAndroid) FlutterBackgroundService().invoke('reload');
}

class _SettingsScreenState extends State<SettingsScreen> with WidgetsBindingObserver, _Live {
  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final c = _config;
    final missing = _items.where((i) => i.required && _on[i] == false).length;
    String onOff(bool on) => on ? tr('on', 'sí') : tr('off', 'no');
    return Scaffold(
      appBar: AppBar(title: Text(tr('Settings', 'Ajustes'))),
      body: ListView(
        children: [
          _MenuTile(
            Icons.verified_user_outlined,
            tr('Permissions', 'Permisos'),
            _on.isEmpty
                ? ' '
                : missing == 0
                ? tr('All required permissions allowed', 'Todos los permisos necesarios están dados')
                : tr(
                    '$missing required ${missing == 1 ? 'permission needs' : 'permissions need'} attention',
                    missing == 1 ? 'Falta 1 permiso necesario' : 'Faltan $missing permisos necesarios',
                  ),
            warn: missing > 0,
            onTap: () => _open(const _PermissionsPage()),
          ),
          _MenuTile(
            Icons.notifications_active_outlined,
            tr('Alarms', 'Alarmas'),
            '${c.escalating ? tr('Escalating', 'Progresiva') : tr('Normal', 'Normal')} · ${c.thresholds.description} · '
            '20/30: ${c.slowThresholds.label}',
            onTap: () => _open(const _AlarmsPage()),
          ),
          _MenuTile(
            Icons.toggle_on_outlined,
            tr('Toggles', 'Opciones'),
            tr(
              'English · Random sounds ${onOff(c.randomAlarm)} · Ruta 41 alarms ${onOff(c.ruta41)} · '
                  'Recinto alarms ${onOff(c.recinto)}',
              'Español · Sonidos al azar: ${onOff(c.randomAlarm)} · Alarmas Ruta 41: ${onOff(c.ruta41)} · '
                  'Alarmas Recinto: ${onOff(c.recinto)}',
            ),
            onTap: () => _open(const _TogglesPage()),
          ),
          _MenuTile(
            Icons.bug_report_outlined,
            tr('Debug mode', 'Modo depuración'),
            c.debugMode ? tr('On: recording speed signs', 'Activado: grabando señales') : tr('Off', 'Desactivado'),
            onTap: () => _open(const _DebugPage()),
          ),
          _MenuTile(
            Icons.sd_card_outlined,
            tr('SD Card / Settings Folder', 'Tarjeta SD / Carpeta de ajustes'),
            !_isAndroid
                ? tr(
                    'ReadMe (the settings folder is Android only)',
                    'Léeme (la carpeta de ajustes es solo para Android)',
                  )
                : c.folderAvailable
                ? '$configDir · ${tr('ReadMe', 'Léeme')}'
                : tr('Not allowed yet · ReadMe', 'Aún sin permiso · Léeme'),
            onTap: () => _open(const _FolderPage()),
          ),
        ],
      ),
    );
  }
}

class _MenuTile extends StatelessWidget {
  final IconData icon;
  final String title, subtitle;
  final bool warn;
  final VoidCallback onTap;

  const _MenuTile(this.icon, this.title, this.subtitle, {required this.onTap, this.warn = false});

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon, color: warn ? Colors.red : null),
    title: Text(title),
    subtitle: Text(subtitle, style: warn ? const TextStyle(color: Colors.red) : null),
    trailing: const Icon(Icons.chevron_right),
    onTap: onTap,
  );
}

class _PermissionsPage extends StatefulWidget {
  const _PermissionsPage();

  @override
  State<_PermissionsPage> createState() => _PermissionsPageState();
}

class _PermissionsPageState extends State<_PermissionsPage> with WidgetsBindingObserver, _Live {
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Permissions', 'Permisos'))),
    body: ListView(
      padding: _listPadding(context),
      children: [
        _Text(
          tr(
            'The required permissions let your phone stay in your pocket and still alarm you if you '
                'are going too fast. When you are not on the Mountain Roads the app is in a sleep-like '
                'mode: GPS off, checking your rough position only every 20 seconds.',
            'Los permisos necesarios permiten que el teléfono vaya en tu bolsillo y aun así te avise si '
                'vas muy rápido. Cuando no estás en los caminos del cerro, la app queda en reposo: '
                'GPS apagado, revisando tu posición aproximada solo cada 20 segundos.',
          ),
        ),
        if (_isAndroid)
          _Text(
            tr(
              'Tap a name to open its Android settings page.',
              'Toca un nombre para abrir su página de ajustes de Android.',
            ),
            small: true,
          ),
        for (final item in _items) _row(item),
      ],
    ),
  );
}

class _AlarmsPage extends StatefulWidget {
  const _AlarmsPage();

  @override
  State<_AlarmsPage> createState() => _AlarmsPageState();
}

class _AlarmsPageState extends State<_AlarmsPage> with WidgetsBindingObserver, _Live {
  Future<void> _set(Future<void> Function() save) async {
    await save();
    _reloadService();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final c = _config;
    final secret = !Thresholds.choices.contains(c.thresholds);
    return Scaffold(
      appBar: AppBar(title: Text(tr('Alarms', 'Alarmas'))),
      body: ListView(
        padding: _listPadding(context),
        children: [
          _Header(tr('Alarm', 'Alarma')),
          RadioGroup<bool>(
            groupValue: c.escalating,
            onChanged: (v) => _set(() => saveEscalating(v!)),
            child: Column(
              children: [
                RadioListTile(
                  value: true,
                  title: Text(tr('Escalating (default)', 'Progresiva (por defecto)')),
                  subtitle: Text(
                    tr(
                      'Between the yellow and red levels the yellow beep starts at 20% volume every 10 s and '
                          'rises steadily to full volume every 5 s. Past the red level the red alarm, or with '
                          'Random sounds any of the sounds.',
                      'Entre los niveles amarillo y rojo, el pitido amarillo parte al 20% del volumen cada 10 s y '
                          'sube de a poco hasta volumen máximo cada 5 s. Pasado el nivel rojo, la alarma roja o, con '
                          'Sonidos al azar, cualquiera de los sonidos.',
                    ),
                  ),
                ),
                RadioListTile(
                  value: false,
                  title: Text(tr('Normal', 'Normal')),
                  subtitle: Text(
                    tr(
                      'The yellow or red alarm at full volume, every 5 s.',
                      'La alarma amarilla o roja a volumen máximo, cada 5 s.',
                    ),
                  ),
                ),
              ],
            ),
          ),
          _Header(
            tr(
              'When the alarms start (yellow / red, over the limit)',
              'Cuándo parten las alarmas (amarilla / roja, sobre el límite)',
            ),
          ),
          RadioGroup<Thresholds>(
            groupValue: c.thresholds,
            onChanged: (t) => _set(() => saveThresholds(t!)),
            child: Column(
              children: [
                for (final t in Thresholds.choices)
                  RadioListTile(
                    value: t,
                    title: Text('${t.label}${t == Thresholds.standard ? tr(' (default)', ' (por defecto)') : ''}'),
                  ),
              ],
            ),
          ),
          _Header(
            tr(
              'In 20 and 30 km/h zones (yellow / red, over the limit)',
              'En zonas de 20 y 30 km/h (amarilla / roja, sobre el límite)',
            ),
          ),
          RadioGroup<Thresholds>(
            groupValue: c.slowThresholds,
            onChanged: (t) => _set(() => saveSlowThresholds(t!)),
            child: Column(
              children: [
                for (final t in Thresholds.slowChoices)
                  RadioListTile(
                    value: t,
                    title: Text('${t.label}${t == Thresholds.slowStandard ? tr(' (default)', ' (por defecto)') : ''}'),
                  ),
              ],
            ),
          ),
          _Text(
            tr('No voice alarm in 20 and 30 km/h zones.', 'Sin alarma de voz en zonas de 20 y 30 km/h.'),
            small: true,
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.lock_outline),
            title: Text(tr('Secret', 'Secreto')),
            subtitle: secret ? Text('${tr('In use', 'En uso')}: ${c.thresholds.label}') : null,
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const _SecretPage()));
              await _refresh();
            },
          ),
        ],
      ),
    );
  }
}

class _SecretPage extends StatefulWidget {
  const _SecretPage();

  @override
  State<_SecretPage> createState() => _SecretPageState();
}

class _SecretPageState extends State<_SecretPage> with WidgetsBindingObserver, _Live {
  final _player = AudioPlayer();

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _playVoice() async {
    await _player.stop();
    await _player.play(AssetSource(voiceAlarmSounds[Random().nextInt(voiceAlarmSounds.length)]));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(tr('Secret', 'Secreto'))),
    body: ListView(
      padding: _listPadding(context),
      children: [
        _Header(
          tr(
            'When the alarms start (yellow / red, over the limit)',
            'Cuándo parten las alarmas (amarilla / roja, sobre el límite)',
          ),
        ),
        RadioGroup<Thresholds>(
          groupValue: _config.thresholds,
          onChanged: (t) async {
            await saveThresholds(t!);
            _reloadService();
            await _refresh();
          },
          child: Column(
            children: [
              RadioListTile(
                value: const Thresholds(10, 20, percent: false),
                title: const Text('10 / 20 km/h'),
                subtitle: Text(
                  tr(
                    'Fixed km/h over the limit: 30 and 40 in a 20 zone.',
                    'km/h fijos sobre el límite: 30 y 40 en una zona de 20.',
                  ),
                ),
              ),
              const RadioListTile(value: Thresholds(15, 30), title: Text('15% / 30%')),
            ],
          ),
        ),
        _Text(
          tr(
            'Picking one of the normal choices in Alarms turns these off.',
            'Elegir una de las opciones normales en Alarmas desactiva estas.',
          ),
          small: true,
        ),
        _Header(tr('Your own levels', 'Tus propios niveles')),
        _CustomThresholds(
          current: _config.thresholds,
          onSave: (t) async {
            await saveThresholds(t);
            _reloadService();
            await _refresh();
          },
        ),
        _Header(tr('Voice alarm', 'Alarma de voz')),
        // Always on: shown switched on, and tapping it changes nothing.
        SwitchListTile(
          title: Text(tr('50% over the limit', '50% sobre el límite')),
          subtitle: Text(
            tr(
              'Always on (cannot be turned off), except in 20 and 30 km/h zones. Plays one of the voice '
                  'recordings at random.',
              'Siempre activa (no se puede apagar), salvo en zonas de 20 y 30 km/h. Toca una de las grabaciones '
                  'de voz al azar.',
            ),
          ),
          value: true,
          onChanged: (_) {},
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.play_arrow),
              label: Text(tr('Play a voice alarm', 'Escuchar una alarma de voz')),
              onPressed: _playVoice,
            ),
          ),
        ),
      ],
    ),
  );
}

class _TogglesPage extends StatefulWidget {
  const _TogglesPage();

  @override
  State<_TogglesPage> createState() => _TogglesPageState();
}

class _TogglesPageState extends State<_TogglesPage> with WidgetsBindingObserver, _Live {
  Future<void> _set(Future<void> Function() save) async {
    await save();
    _reloadService();
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final c = _config;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Toggles', 'Opciones'))),
      body: ListView(
        padding: _listPadding(context),
        children: [
          const _Header('Language / Idioma'),
          RadioGroup<Lang>(
            groupValue: language.value,
            onChanged: (l) => _set(() => saveLanguage(l!)),
            child: const Column(
              children: [
                RadioListTile(value: Lang.en, title: Text('English (default)')),
                RadioListTile(value: Lang.es, title: Text('Español (Chile)')),
              ],
            ),
          ),
          const Divider(),
          SwitchListTile(
            title: Text(tr('Random sounds', 'Sonidos al azar')),
            subtitle: Text(
              tr(
                'Each alarm picks a sound at random: yellow from the beep and 2 fun sounds, '
                    'red from the loud beep and 3. Default off.',
                'Cada alarma elige un sonido al azar: la amarilla entre el pitido y 2 sonidos divertidos, '
                    'la roja entre el pitido fuerte y 3. Desactivado por defecto.',
              ),
            ),
            value: c.randomAlarm,
            onChanged: (on) => _set(() => saveRandomAlarm(on)),
          ),
          SwitchListTile(
            title: Text(tr('Ruta 41 alarms', 'Alarmas en la Ruta 41')),
            subtitle: Text(
              tr(
                'Also watch Ruta 41 from La Serena airport to Control Puerta (limits from signs, Nov 2026). Default off.',
                'También vigila la Ruta 41 desde el aeropuerto de La Serena hasta Control Puerta '
                    '(límites según las señales, nov 2026). Desactivado por defecto.',
              ),
            ),
            value: c.ruta41,
            onChanged: (on) => _set(() => saveToggle(ruta41Toggle, on)),
          ),
          SwitchListTile(
            title: Text(tr('Recinto alarms', 'Alarmas en el Recinto')),
            subtitle: Text(
              tr(
                'Alarms in the AURA recinto in La Serena (Av. Juan Cisternas 1500), 20 km/h, 30 on the main roads. '
                    'When off, speed, limit and colours still show there but there is no sound. Default on.',
                'Alarmas en el recinto AURA en La Serena (Av. Juan Cisternas 1500), 20 km/h, 30 en las calles '
                    'principales. Desactivadas, igual se ven la velocidad, el límite y los colores, pero sin sonido. '
                    'Activadas por defecto.',
              ),
            ),
            value: c.recinto,
            onChanged: (on) => _set(() => saveToggle(recintoToggle, on)),
          ),
        ],
      ),
    );
  }
}

class _DebugPage extends StatefulWidget {
  const _DebugPage();

  @override
  State<_DebugPage> createState() => _DebugPageState();
}

class _DebugPageState extends State<_DebugPage> with WidgetsBindingObserver, _Live {
  Future<void> _postProcess(String mountain, {required bool undo}) async {
    final messenger = ScaffoldMessenger.of(context);
    final file = mountainFileName(mountain);
    String msg;
    try {
      if (undo) {
        msg = undoPostProcess(mountain)
            ? tr('$file.txt restored from the backup.', '$file.txt restaurado desde el respaldo.')
            : tr('No backup to restore.', 'No hay respaldo que restaurar.');
      } else {
        final n = postProcessMountain(mountain);
        msg = n == null
            ? tr('No $file.txt yet.', 'Aún no existe $file.txt.')
            : tr('$n rows smoothed; backup in $file.backup.txt.', '$n filas suavizadas; respaldo en $file.backup.txt.');
      }
      await buildMountainMap(mountain);
    } catch (_) {
      msg = tr(
        'Could not change the file (SD card access?).',
        'No se pudo cambiar el archivo (¿acceso a la tarjeta SD?).',
      );
    }
    if (!mounted) return;
    setState(() {});
    messenger.showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final c = _config;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Debug mode', 'Modo depuración'))),
      body: ListView(
        padding: _listPadding(context),
        children: [
          Card(
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            color: Theme.of(context).colorScheme.errorContainer,
            child: ListTile(
              leading: const Icon(Icons.warning_amber),
              title: Text(
                tr(
                  'Debug files will be written to your SD card but no other information sharing is enabled.',
                  'Los archivos de depuración se guardan en tu tarjeta SD, pero no se comparte ninguna otra información.',
                ),
              ),
            ),
          ),
          SwitchListTile(
            title: Text(tr('Debug mode', 'Modo depuración')),
            subtitle: Text(tr('Default off.', 'Desactivado por defecto.')),
            value: c.debugMode,
            onChanged: (on) async {
              if (on) await _showDebugNotice(context, folderAvailable: c.folderAvailable);
              await saveDebugMode(on);
              await _refresh();
            },
          ),
          _Header(tr('Mountain', 'Cerro')),
          _Text(
            tr(
              'Everything recorded goes into one file in $configDir named after the mountain, '
                  'e.g. ${mountainFileName(c.mountain)}.txt: time, latitude, longitude, elevation, heading, speed, '
                  'the recorded limit and the app\'s limit. A row every 50 m (or every 3.6 s), plus one per tapped sign.',
              'Todo lo grabado va a un archivo en $configDir con el nombre del cerro, '
                  'p. ej. ${mountainFileName(c.mountain)}.txt: hora, latitud, longitud, altura, rumbo, velocidad, '
                  'el límite grabado y el límite de la app. Una fila cada 50 m (o cada 3,6 s), más una por cada señal tocada.',
            ),
            small: true,
          ),
          RadioGroup<String>(
            groupValue: c.mountain,
            onChanged: (m) async {
              await saveMountain(m!);
              _reloadService();
              await _refresh();
            },
            child: Column(
              children: [
                for (final m in c.mountains)
                  RadioListTile(
                    value: m,
                    title: Text(
                      '$m${m == defaultMountain ? tr(' (default, the AURA roads)', ' (por defecto, caminos AURA)') : ''}',
                    ),
                    subtitle: Text('${mountainFileName(m)}.txt'),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.add),
                label: Text(tr('Add new mountain', 'Agregar cerro nuevo')),
                onPressed: () async {
                  final name = await _askMountainName(context);
                  if (name == null) return;
                  await saveMountain(name);
                  _reloadService();
                  await _refresh();
                },
              ),
            ),
          ),
          _Header(tr('Write', 'Escribir')),
          RadioGroup<bool>(
            groupValue: c.tapsOnly,
            onChanged: (on) async {
              await saveTapsOnly(on!);
              _reloadService();
              await _refresh();
            },
            child: Column(
              children: [
                RadioListTile(
                  value: false,
                  title: Text(tr('Continuous (default)', 'Continuo (por defecto)')),
                  subtitle: Text(
                    tr(
                      'The whole track, a row every 50 m, so the maps can be rebuilt from the file.',
                      'Todo el recorrido, una fila cada 50 m, para poder rehacer los mapas desde el archivo.',
                    ),
                  ),
                ),
                RadioListTile(
                  value: true,
                  title: Text(tr('Only on sign taps', 'Solo al tocar una señal')),
                  subtitle: Text(
                    tr(
                      'One row per tapped sign, nothing in between (no Start / Stop; Easy mode needs Continuous).',
                      'Una fila por señal tocada, nada entremedio (sin Iniciar / Detener; el modo Fácil necesita '
                          'Continuo).',
                    ),
                  ),
                ),
              ],
            ),
          ),
          _Header(tr('Mode', 'Modo')),
          RadioGroup<bool>(
            groupValue: c.easyMode,
            onChanged: (easy) async {
              await saveEasyMode(easy!);
              _reloadService();
              await _refresh();
            },
            child: Column(
              children: [
                RadioListTile(
                  value: false,
                  title: Text(tr('Normal (default)', 'Normal (por defecto)')),
                  subtitle: Text(
                    tr(
                      'Assumes you are driving up. Recording starts at the first speed sign you tap; each row '
                          'carries the last tapped limit.',
                      'Supone que vas subiendo. La grabación parte con la primera señal que toques; cada fila '
                          'lleva el último límite tocado.',
                    ),
                  ),
                ),
                RadioListTile(
                  value: true,
                  title: Text(tr('Easy', 'Fácil')),
                  subtitle: Text(
                    tr(
                      'No tapping needed: recording starts once you move, and your speed rounded to 10 km/h is '
                          'taken as the limit (assumes you obey it).',
                      'Sin tocar nada: la grabación parte al moverte, y tu velocidad redondeada a 10 km/h se toma '
                          'como el límite (supone que lo respetas).',
                    ),
                  ),
                ),
              ],
            ),
          ),
          _Text(
            tr(
              'Recording stops with Stop on the main screen, or after 15 minutes standing still; the map '
                  '${mountainFileName(c.mountain)}.png is then built in the same folder from the data file.',
              'La grabación se detiene con Detener en la pantalla principal, o tras 15 minutos detenido; '
                  'ahí se arma el mapa ${mountainFileName(c.mountain)}.png en la misma carpeta, a partir del archivo.',
            ),
            small: true,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                icon: const Icon(Icons.map_outlined),
                label: Text(tr('Build map now', 'Armar mapa ahora')),
                onPressed: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  String? path;
                  try {
                    path = await buildMountainMap(c.mountain);
                  } catch (_) {}
                  messenger.showSnackBar(
                    SnackBar(
                      content: Text(
                        path ??
                            tr(
                              'Not enough data yet (or no SD card access).',
                              'Aún no hay datos suficientes (o falta acceso a la tarjeta SD).',
                            ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          _Header(tr('Post-process', 'Post-proceso')),
          _Text(
            tr(
              'After a drive: removes blips from the recorded limits. A limit that lasts less than 60 s '
                  '(40 for ten minutes, 50 for ten seconds) takes the limit around it. Tapped signs are kept. '
                  '${mountainFileName(c.mountain)}.txt is first copied to ${mountainFileName(c.mountain)}.backup.txt, '
                  'and Undo puts that back. The map is rebuilt.',
              'Después de manejar: quita saltos en los límites grabados. Un límite que dura menos de 60 s '
                  '(40 por diez minutos, 50 por diez segundos) toma el límite de alrededor. Las señales tocadas se '
                  'mantienen. Primero se copia ${mountainFileName(c.mountain)}.txt a '
                  '${mountainFileName(c.mountain)}.backup.txt, y Deshacer lo restaura. El mapa se vuelve a armar.',
            ),
            small: true,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.auto_fix_high),
                  label: Text(tr('Post-process', 'Post-procesar')),
                  onPressed: () => _postProcess(c.mountain, undo: false),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.undo),
                  label: Text(tr('Undo', 'Deshacer')),
                  onPressed: hasBackup(c.mountain) ? () => _postProcess(c.mountain, undo: true) : null,
                ),
              ],
            ),
          ),
          _Header(tr('How it works', 'Cómo funciona')),
          _Text(
            tr(
              'The speed limit panel on the main screen becomes a grid of buttons:\n'
                  '• top bar: the mountain, mode and rows recorded, with Start / Stop.\n'
                  '• then the current limit, ↑ (driving up, the default) and ↓ (down).\n'
                  '• 20 to 100: tap the number on a speed sign as you pass it.\n\n'
                  'On $defaultMountain (the AURA roads) a tapped sign also replaces the built-in limit from there on, '
                  'the same going up and down. Edit or delete the file on the SD card to fix mistakes.',
              'El panel del límite de velocidad en la pantalla principal se convierte en una grilla de botones:\n'
                  '• barra de arriba: el cerro, el modo y las filas grabadas, con Iniciar / Detener.\n'
                  '• luego el límite actual, ↑ (subiendo, por defecto) y ↓ (bajando).\n'
                  '• 20 a 100: toca el número de cada señal de velocidad al pasarla.\n\n'
                  'En $defaultMountain (caminos AURA) una señal tocada además reemplaza el límite de la app desde ahí, '
                  'igual subiendo y bajando. Edita o borra el archivo en la tarjeta SD para corregir errores.',
            ),
          ),
          if (_isAndroid) ...[
            _Header(tr('Needs SD card access', 'Necesita acceso a la tarjeta SD')),
            _Text(
              tr(
                'Signs can only be saved if the app is allowed to use the SD card:',
                'Las señales solo se pueden guardar si la app tiene permiso para usar la tarjeta SD:',
              ),
            ),
            _row(_sdItem),
            if (c.folderAvailable) _Info(tr('Recorded signs', 'Señales grabadas'), '${c.signs.length}'),
          ] else
            _Text(
              tr(
                'On iPhone there is no SD card, so signs cannot be saved.',
                'En iPhone no hay tarjeta SD, así que no se pueden guardar señales.',
              ),
            ),
        ],
      ),
    );
  }
}

class _FolderPage extends StatefulWidget {
  const _FolderPage();

  @override
  State<_FolderPage> createState() => _FolderPageState();
}

class _FolderPageState extends State<_FolderPage> with WidgetsBindingObserver, _Live {
  void _reload() {
    _reloadService();
    _refresh();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Settings reloaded', 'Ajustes recargados'))));
  }

  @override
  Widget build(BuildContext context) {
    final c = _config;
    String sound(String? path, String fallback) => path == null ? fallback : path.split('/').last;
    return Scaffold(
      appBar: AppBar(title: Text(tr('SD Card / Settings Folder', 'Tarjeta SD / Carpeta de ajustes'))),
      body: ListView(
        padding: _listPadding(context),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: FilledButton.tonalIcon(
              onPressed: () => _showReadMe(context),
              icon: const Icon(Icons.article_outlined),
              label: Text(tr('Read ReadMe', 'Leer el Léeme')),
            ),
          ),
          if (!_isAndroid)
            _Text(
              tr(
                'The settings folder is Android only. On iPhone the app uses the built-in sounds '
                    'and standard colours.',
                'La carpeta de ajustes es solo para Android. En iPhone la app usa los sonidos incluidos '
                    'y los colores normales.',
              ),
            )
          else ...[
            _row(_sdItem),
            _Header('${tr('Folder', 'Carpeta')}: $configDir'),
            if (!c.folderAvailable)
              ListTile(
                leading: const Icon(Icons.folder_off),
                title: Text(tr('Not available', 'No disponible')),
                subtitle: Text(
                  tr(
                    'Allow SD card access to create the folder and its ReadMe.txt.',
                    'Permite el acceso a la tarjeta SD para crear la carpeta y su ReadMe.txt.',
                  ),
                ),
              )
            else ...[
              _Info(
                tr('Yellow alarm sound', 'Sonido alarma amarilla'),
                sound(c.lowSoundPath, tr('built-in beep', 'pitido incluido')),
              ),
              _Info(
                tr('Red alarm sound', 'Sonido alarma roja'),
                sound(c.loudSoundPath, tr('built-in beep', 'pitido incluido')),
              ),
              _Info(
                tr('Warning delay', 'Retraso del aviso'),
                tr(
                  '${c.alarmDelaySeconds == 0 ? 'immediately' : '${c.alarmDelaySeconds} s'} '
                      '(${c.alarmDelaySeconds}SecondsWarning.txt); after the limit goes down, 5 s more',
                  '${c.alarmDelaySeconds == 0 ? 'inmediato' : '${c.alarmDelaySeconds} s'} '
                      '(${c.alarmDelaySeconds}SecondsWarning.txt); cuando baja el límite, 5 s más',
                ),
              ),
              _Info(tr('Colours', 'Colores'), c.colors == null ? tr('standard', 'normales') : 'ColorBlind.txt'),
              _Info(tr('Recorded signs', 'Señales grabadas'), '${c.signs.length}'),
              _Info(tr('Maps', 'Mapas'), 'SpeedZones.png, SpeedZones_Ruta41.png, SpeedZones_Recinto.png'),
              _Text(
                tr(
                  'Edit or rename the files on the SD card (see ReadMe), then tap Reload.',
                  'Edita o renombra los archivos en la tarjeta SD (ver Léeme) y luego toca Recargar.',
                ),
                small: true,
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton.icon(
                  onPressed: _reload,
                  icon: const Icon(Icons.refresh),
                  label: Text(tr('Reload settings folder', 'Recargar carpeta de ajustes')),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// List padding that keeps the last row clear of Android's navigation bar
/// (the app draws edge to edge).
EdgeInsets _listPadding(BuildContext context) =>
    EdgeInsets.only(top: 8, bottom: 8 + MediaQuery.paddingOf(context).bottom);

class _Text extends StatelessWidget {
  final String text;
  final bool small;

  const _Text(this.text, {this.small = false});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Text(text, style: small ? const TextStyle(fontSize: 13) : null),
  );
}

class _Header extends StatelessWidget {
  final String text;

  const _Header(this.text);

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}

class _Info extends StatelessWidget {
  final String label;
  final String value;

  const _Info(this.label, this.value);

  @override
  Widget build(BuildContext context) => ListTile(dense: true, title: Text(label), trailing: Text(value));
}

Future<void> _showDebugNotice(BuildContext context, {required bool folderAvailable}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(tr('Debug mode', 'Modo depuración')),
    content: Text(
      tr(
            'Debug files will be written to your SD card but no other information sharing is enabled.',
            'Los archivos de depuración se guardan en tu tarjeta SD, pero no se comparte ninguna otra información.',
          ) +
          (folderAvailable
              ? ''
              : tr(
                  '\n\nAllow SD card access first, or nothing can be saved.',
                  '\n\nPrimero permite el acceso a la tarjeta SD, o no se podrá guardar nada.',
                )),
    ),
    actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('OK'))],
  ),
);

/// "Add new mountain": asks for its name (e.g. Las Campanas, Paranal).
Future<String?> _askMountainName(BuildContext context) {
  final ctrl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr('Add new mountain', 'Agregar cerro nuevo')),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(hintText: tr('Name, e.g. Paranal', 'Nombre, p. ej. Paranal')),
        onSubmitted: (v) => Navigator.of(context).pop(v.trim().isEmpty ? null : v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Cancel', 'Cancelar'))),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(ctrl.text.trim().isEmpty ? null : ctrl.text.trim()),
          child: Text(tr('Add', 'Agregar')),
        ),
      ],
    ),
  );
}

/// Full-screen ReadMe with an X to close. Always the copy built into the app.
void _showReadMe(BuildContext context) => showDialog<void>(
  context: context,
  builder: (context) => Dialog.fullscreen(
    child: Scaffold(
      appBar: AppBar(
        title: Text(tr('ReadMe', 'Léeme')),
        leading: IconButton(
          tooltip: tr('Close', 'Cerrar'),
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: SelectableText(readMeText, style: const TextStyle(fontFamily: 'monospace', fontSize: 14, height: 1.4)),
      ),
    ),
  ),
);

/// Secret page: type the yellow and red levels (0-99), in km/h or %.
class _CustomThresholds extends StatefulWidget {
  final Thresholds current;
  final Future<void> Function(Thresholds) onSave;

  const _CustomThresholds({required this.current, required this.onSave});

  @override
  State<_CustomThresholds> createState() => _CustomThresholdsState();
}

class _CustomThresholdsState extends State<_CustomThresholds> {
  late final _warn = TextEditingController(text: '${widget.current.warn}');
  late final _danger = TextEditingController(text: '${widget.current.danger}');
  late bool _percent = widget.current.percent;

  @override
  void dispose() {
    _warn.dispose();
    _danger.dispose();
    super.dispose();
  }

  Widget _box(TextEditingController c, String label) => Expanded(
    child: TextField(
      controller: c,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(2)],
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
    ),
  );

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.of(context);
    final w = int.tryParse(_warn.text), d = int.tryParse(_danger.text);
    if (w == null || d == null || d <= w) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(tr('Red must be higher than yellow (0-99).', 'La roja debe ser mayor que la amarilla (0-99).')),
        ),
      );
      return;
    }
    final t = Thresholds(w, d, percent: _percent);
    await widget.onSave(t);
    messenger.showSnackBar(SnackBar(content: Text('${tr('In use', 'En uso')}: ${t.label}')));
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _box(_warn, tr('Yellow', 'Amarilla')),
            const SizedBox(width: 12),
            _box(_danger, tr('Red', 'Roja')),
          ],
        ),
        const SizedBox(height: 12),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('km/h')),
            ButtonSegment(value: true, label: Text('%')),
          ],
          selected: {_percent},
          onSelectionChanged: (v) => setState(() => _percent = v.first),
        ),
        const SizedBox(height: 12),
        FilledButton.tonal(onPressed: _save, child: Text(tr('Use these', 'Usar estos'))),
        const SizedBox(height: 4),
        Text(
          tr(
            'Over the limit: e.g. 20 and 40 with % gives yellow at 20% over and red at 40% over.',
            'Sobre el límite: p. ej. 20 y 40 con % da amarilla al 20% y roja al 40% sobre el límite.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );
}
