# Mountain Roads

Speed awareness for drivers on the AURA road from the gate (Control Puerta
AURA) to Cerro Tololo and Cerro Pachón.

- "Your Speed" and "Speed Limit" side by side (stacked in portrait). Off the
  mountain roads the limit shows X, with the distance to the nearest road.
- Background: solid green when fine; solid yellow with yield-triangle outlines
  plus the yellow alarm when more than 10% over; solid red with stop-octagon outlines plus the red
  alarm when more than 30% over (levels set in Settings → Alarms); a voice alarm at 50% over (one of three built-in recordings at random), never in 20 and 30 km/h zones, which have their own levels (default 10 / 20 km/h over).
  Escalating alarm (default): in the yellow range the beep goes from 20% volume every 10 s to full
  volume every 5 s; normal alarm: full volume, 5 s of silence between beeps.
- Android: always running. A background service starts at boot, keeps going
  when the app is closed or swiped away, and sleeps (coarse location every
  20 s, GPS off) when more than 1 km from the mountain roads. iOS tracks in
  the background but stops when the app is swiped away.
- Gear button (bottom right): permission status (green/red) and the optional
  SD card access.

### Settings folder (Android, optional)

With SD card access allowed, the app creates `/sdcard/MountainRoads` with a
`ReadMe.txt` and reads it at startup (or via Settings → Reload):

| File | Effect |
|---|---|
| `1.mp3` / `2.mp3` | Yellow and red alarm sounds; replace with your own (`.wav`, `.m4a`, `.ogg` also work). Written with the built-in beeps if missing. |
| `0SecondsWarning.txt` | Beep immediately. Rename to `10SecondsWarning.txt` / `20SecondsWarning.txt` to beep only after 10 / 20 s over the limit (the screen still changes at once). When the limit goes down there are always 5 s to slow down first, then this delay on top. |
| `NOIRLab.txt`, `noirlab2.txt`, … | Debug mode recordings, one file per mountain. CSV rows: `time,lat,lon,elevation_m,heading_deg,speed_kmh,limit_kmh,app_limit_kmh,event` (a `track` row every 50 m or 3.6 s, `sign_up` / `sign_down` for a tapped sign, `start`, `stop`). Signs tapped in `NOIRLab.txt` replace the built-in limit on the AURA roads from that sign on, the same both ways. Older `60_up.txt` / `40_down.txt` files are still read. |
| `NOIRLab.png`, … | Map built from `NAME.txt` (track coloured by limit, signs, scale) when recording stops, or with Debug mode → Build map now. |
| `SpeedZones.png`, `SpeedZones_Ruta41.png`, `SpeedZones_Recinto.png` | The three speed-limit maps (rewritten by the app at each start). |
| `ColorBlind.txt` | First line `color1,color2,color3` (hex) replaces green / yellow / red. An empty file gets the Okabe–Ito colour-blind-safe set `#0072B2,#F0E442,#D55E00`. |

Settings has five sub-menus: **Permissions**, **Alarms** (escalating, the default, or normal; when the alarms start: 0% / 15%, 10% / 20% or 10% / 30% over, default 10% / 30%; in 20 and 30 km/h zones 10 / 20 km/h over, the default, or the same % choices, with no voice alarm; and at the bottom **Secret**: 10 / 20 km/h over, or 15% / 30%, your own yellow / red levels (two boxes, km/h or %), and the voice alarm at 50% over, always on, with a button to play one; kept in the app, an old `1530percent.txt`-style file is taken over once and removed), **Toggles** (Language: English, the default, or Spanish (Chile), for every screen, the notification and the ReadMe; Random sounds; Ruta 41 alarms, off by default, which start the alarm at La Serena airport and cover Ruta 41; Recinto alarms, on by default, for the AURA recinto in La Serena (Av. Juan Cisternas 1500, 20 km/h, 30 on the main roads); all kept in the app, not as files), **Debug mode**, and **SD Card / Settings Folder** (SD access, ReadMe, what each file currently sets).

**Random sounds** (Settings → Toggles, off by default, stored in the app): each alarm then picks a sound at random: yellow from the beep (or `1.mp3`), `mein-leben` and `fallout-sirene`; red from the loud beep (or `2.mp3`), `r2d2_scream_converted`, `red-siren-alert` and `firebat-slow-down` (all in `assets/sounds/random/`). Alarm 1 peaks at 60% of full scale.

**Debug mode** (Settings → Debug mode, off by default) replaces the speed limit panel with a Start/Stop recording bar and a 3×4 grid: the current limit, ↑ / ↓ for the driving direction, and buttons 20–100. The Debug mode page picks the mountain (NOIRLab, the default, or **Add new mountain**: Los Condes, Paranal, …) and the mode. **Normal** (default) assumes you are driving up and starts recording at the first tapped sign; rows carry the last tapped limit. **Easy** starts once you are moving and takes your speed, rounded to 10 km/h, as the limit. Everything goes in `NAME.txt`; recording stops with Stop or after 15 minutes standing still, and `NAME.png` is then built from the file. GPS stays at full rate while debug mode is on. **Write**: Continuous (default, the whole track, so maps can be rebuilt) or Only on sign taps (one row per tapped sign). **Post-process** removes blips from the recorded limits (a limit lasting under 60 s takes the limit around it; tapped signs are kept), after copying `NAME.txt` to `NAME.backup.txt`; **Undo** puts the backup back. The map is rebuilt either way.

## Privacy

This application is developed solely to assist the driver in maintaining
proper speed. This application will never send data to the internet and
never record, transmit or share any information with anyone.

The required permissions (location all the time, notifications, unrestricted
battery) are used so your phone can stay in your pocket and still alarm you if
you are going too fast. When you are not on the Mountain Roads the app is in a
sleep-like mode: GPS off, rough position checked only every 20 seconds.

The Android app does not request the `INTERNET` permission, so it cannot
connect to the internet. Position and speed are kept in memory only, never
written to storage. The only files it writes are the settings files in
`/sdcard/MountainRoads`, and only if you allow SD card access.

## Speed-limit data

![Speed zones](docs/speed_zones.png)

With Ruta 41 alarms on: [docs/speed_zones_ruta41.png](docs/speed_zones_ruta41.png)
(`.venv/bin/python tools/render_map.py --ruta41`).

Ruta 41 limits come from signs tapped in debug mode on 2026-11-19 (24 zones,
airport to the D-317 turn-off; the D-317 to Control Puerta stays 50 from the
2020 report). Signs are missing on parts of the highway, so each stretch takes
the up sign at its lower end and the down sign at its upper end; where they
differ, or there is no sign either way, the lower limit is used. The 20/30
construction zones seen that day are left out. OpenStreetMap `maxspeed` was
tried and dropped: it is wrong for most of the route.

Zones come from the 2020 AURA report `Report_GPS_RUBIN_08_2020_Kevin.xlsx` (not in this repository; sheet "Zone
locations": km from Control Puerta and max speed), copied into
`tools/data/zones.csv`:

- Zones 1–13: gate to El Quisco (the split), shared by all branches.
- Zone 27: El Quisco to Tololo, 40 km/h.
- Zones 14–26: El Quisco to Gemini South and on to SOAR on Cerro Pachón.
- Rubin spur: from where the road to Rubin Observatory splits from the
  Gemini/SOAR road just after zone 26, 20 km/h (not in the 2020 report).
  Its geometry is OpenStreetMap way 136183611 (`tools/data/rubin_access_road.json`);
  routers skip it as private and use the old, closed road instead.

Report km are scaled (×0.98) so El Quisco lands where it is on the mapped
road, which places zone starts to roughly ±100 m. Near each change the lower
limit is used for 100 m either side, so very short zones (13, 21) are
absorbed by the slower neighbour. Zones placed by `lat,lon` (the El Quisco
and Rubin splits, sign photos) are exact and not moved, so a branch's limit
never spills back onto the shared road.

A zone row can give `lat,lon` instead of `start_km` for an exact position,
e.g. from a sign photo (`tools/photos_to_csv.py` reads photo GPS). After
editing:

```bash
python3 tools/build_road_data.py
.venv/bin/python tools/render_map.py     # docs/speed_zones.png (needs matplotlib)
```

## Build

```bash
flutter test
flutter build apk --release      # Android: build/app/outputs/flutter-apk/app-release.apk
flutter run                      # on a connected phone
```

iOS needs full Xcode (App Store), then `sudo xcode-select --switch
/Applications/Xcode.app/Contents/Developer`, open `ios/Runner.xcworkspace`,
set your Team under Signing, and `flutter run` with the iPhone connected.

## iPhone

See [BuildOSX.txt](BuildOSX.txt): build on a Mac with `tools/build_ios.sh TEAM_ID` and share through TestFlight.
