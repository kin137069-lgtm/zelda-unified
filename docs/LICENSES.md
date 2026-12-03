# Zelda Unified — licences and attribution

This app is for the user's own devices only and must stay private.
See the per-component notes below.

## Engines (phases 1–5, 7–10)

| Component | Licence | Notes |
|---|---|---|
| A Link to the Past — `snesrev/zelda3` @ `45a149d8` | **MIT** (+ bundled Opus BSD-style licence text, see `engines/alttp/LICENSE.txt`) | Permissive; keep the notice. Covers the code, not Nintendo's game data — the ROM and `zelda3_assets.dat` must never be redistributed or committed. Private one-app build, including modification and combining: allowed. |
| Zelda II — `troyedwardsjr/z2rs` v0.6.0 @ `4c5e344` | **MIT** (see `engines/zelda2/z2rs/LICENSE`) | Permissive; keep the notice. Interpreter hybrid (6502 interpreter + Rust routines via traps), not a standalone reimplementation — the user accepted this as native for the app. Covers the code, not Nintendo's game data — the ROM must never be redistributed or committed. |
| The Minish Cap — `awkitsune/tmc_macos` @ `dbb54d1` (v1.2.1) | **No licence file** (unlicensed) | Its own code is all-rights-reserved by default; cannot be published/redistributed without sorting this out. |
| EarthBound — `TheRunaway5/Phase-Distorter` v0.5 @ `d6b5802` | **MIT** (in-repo `LICENSE`, Copyright 2026 TheRunaway5) | Permissive; keep the notice. Covers the code, not Nintendo's game data — the ROM and `earthbound.ebpak` must never be redistributed or committed. Private one-app build, including modification and combining: allowed. |
| Link's Awakening — `sp00nznet/LinksAwakening` v0.1.0 @ `58437d3` + `sp00nznet/gb-recompiled` @ `c50ca3c` | **MIT** (see `engines/la/linksawakening/LICENSE` and `engines/la/linksawakening/gbrecomp/LICENSE`) | Permissive; keep the notices. Static recomp + small interpreter fallback, no JIT. Beta: playable through dungeons, completion unverified beyond that. Covers the code, not Nintendo's game data — the ROM and `gen/` must never be redistributed or committed. |
| The Legend of Zelda — `mstan/LegendOfZeldaNESRecomp` v1.12.4 @ `33855145` | **PolyForm Noncommercial 1.0.0** | Private personal use is a permitted purpose; no commercial use, no sublicensing. Keep the licence + notices in the build. Beta: cycle-backend checks cover cave/Level 1, no full-game audit. |
| The Legend of Zelda — framework `mstan/nesrecomp` @ `41a3354` | **PolyForm Noncommercial 1.0.0** (+ `PERMISSIONS.md` additional grant) | Same terms as the game repo. |
| SDL2 2.30.11 | **zlib** | Permissive; used audio-only. |
| GT Advance 2 — `mstan/gbarecomp` @ `75540b2` | **PolyForm Noncommercial 1.0.0** (see `engines/gt/gbarecomp/LICENSE`) | Private personal use is a permitted purpose; no commercial use, no sublicensing. The app stays private. Covers the framework code, not the game data — the ROM and the generated code must never be redistributed or committed. The mGBA-derived BIOS/solar code in the framework is MPL-2.0 (see the framework's `third_party/README.md`); the oracle that uses it is not shipped. |
| GT Advance 3 — `mstan/gbarecomp` @ `75540b2` (same framework, second generated program) | **PolyForm Noncommercial 1.0.0** (see `engines/gt/gbarecomp/LICENSE`) | Same terms as GT Advance 2. The generated GT3 code (private data repo, `gt3/`, `--output-prefix gt3_`) must never be redistributed or committed. Beta: only Beginner's Class, first race, Straight course verified. |
| Colin McRae Rally 2.0 — `mstan/gbarecomp` @ `75540b2` (same framework, third generated program) | **PolyForm Noncommercial 1.0.0** (see `engines/gt/gbarecomp/LICENSE`) | Same terms as GT Advance 2. The generated CMR2 code (private data repo, `cmr2/`, `--output-prefix cmr2_`) must never be redistributed or committed. Beta: only the Finland hub and the first stage's opening verified; save round-trip unproven (needs a finished stage). |

## Shared controls

The bubble-button look and the layout editor in `shared/controls/`
are adapted from the kwshd touch layer (`cheemu21/
kid-with-sister-hd-ios-port`, **MPL-2.0**) via our BlueWake fork
(`kin137069-lgtm/bluewake`, branch `drag-look`, `BWGameOverlay.mm`).
No artwork files were copied — the look is recreated in code from the
reference's fallback drawing. Keep the MPL-2.0 attribution and notices
on adapted code.

## Later phases (not in this build yet)

| Component | Licence | Notes |
|---|---|---|
| The Minish Cap — `999sian/tmc` | **GPL-3.0** | Copyleft. Private personal use is fine; if the app were ever distributed, the combined work must be offered under GPL-3.0 with source. |

## Nintendo game data

Not licensed to us. The user's own ROMs only, imported on his device,
never in git, CI, or the IPA.
