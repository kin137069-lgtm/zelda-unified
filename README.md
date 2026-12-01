# Zelda Unified

One native iOS app for five 2D Zelda games — The Legend of Zelda (NES),
Zelda II: The Adventure of Link (NES), A Link to the Past (SNES),
Link's Awakening (Game Boy), and The Minish Cap (GBA). One UIKit
launcher with a game-picker grid, one engine static library per game,
one shared touch-controls overlay (floating 8-way D-pad + bubble
buttons, with a layout editor).

**Phase 1 ships A Link to the Past only.** The other four cards show
as "Not installed" until their phases land.

## Bring your own game files

The app ships **no game data**. Each game needs its own file, imported
in the app (Files / document picker) on first launch:

| Game | File needed |
|---|---|
| A Link to the Past | `zelda3_assets.dat` — generated once from your USA SNES ROM (see below) |

To generate `zelda3_assets.dat` (once, on a PC with Python):
```
pip install Pillow PyYAML
# in the snesrev/zelda3 source folder, with your USA ROM next to it as zelda3.sfc:
python assets/restool.py --extract-from-rom
```
That writes `zelda3_assets.dat` (~0.7 MB). Send it to the phone
(Files, AirDrop, Drive) and choose it in the app. The ROM itself
cannot be imported — only the generated file.

## Build (Mac / GitHub Actions)

```
cmake -S . -B build/ios -G Xcode \
  -DCMAKE_SYSTEM_NAME=iOS \
  -DCMAKE_OSX_SYSROOT=iphoneos \
  -DCMAKE_OSX_ARCHITECTURES=arm64 \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
  -DCMAKE_BUILD_TYPE=Release
cmake --build build/ios --config Release --target ZeldaUnified
```

Or dispatch the `iOS app only` workflow (`.github/workflows/
ios-app-only.yml`) — it builds the unsigned app-only IPA on a macOS
runner. No game data is involved in the build at any point.

## Architecture

See `docs/ARCHITECTURE.md` (condensed design), `docs/PHASE0-SPIKES.md`
(phase-0 spike verdicts), and `docs/LICENSES.md` (per-engine licences
and attribution).

## Private use only

This app is for the user's own devices only. The licences of the
engines it embeds (notably the later phases' GPL-3.0 and PolyForm
Noncommercial components) and the fact that the game data is
Nintendo's mean the IPA must never be shared publicly. See
`docs/LICENSES.md`.
