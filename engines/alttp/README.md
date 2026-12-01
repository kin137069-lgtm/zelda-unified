# A Link to the Past — engine sources

Upstream: **snesrev/zelda3**, master HEAD **`45a149d8`** (2026-10-02),
MIT (see `LICENSE.txt` — the file bundles the Opus licence text as well;
GitHub's detector reports NOASSERTION for that reason, the project
README states MIT).

## What is copied here (and what is not)

Copied from the pinned commit — the minimum the static library needs:

- `zelda3/src/*.c` except `main.c` and `opengl.c`, plus `zelda3/src/*.h`
- `zelda3/snes/*.c`, `zelda3/snes/*.h`
- `zelda3/third_party/opus-1.3.1-stripped/` (whole directory — the
  amalgamated Opus decoder includes its sibling files; used by the
  MSU-1 audio path in `audio.c`)
- `LICENSE.txt`

Not copied: `src/main.c` (replaced by `zelda3/src/zelda_alttp_host.c` — see
`patches/README.md`), `src/opengl.c` + `src/glsl_shader.c` (the OpenGL
renderer; OpenGL ES is unavailable on modern iOS — the SDL path is the
iOS route and the host-driven path does not use an SDL renderer at all),
`src/platform/` (Windows/Switch ports), `assets/` (the Python resource
tooling — only needed to generate `zelda3_assets.dat`, which is done
privately on a machine with the ROM, never in this repo or in CI),
docs and build files.

## Game data

The engine needs `zelda3_assets.dat` (165 assets, generated once from
the user's own USA `zelda3.sfc` ROM with
`python3 assets/restool.py --extract-from-rom`). That file is **never**
in this repo, never in CI, never in the IPA. The app accepts it at
runtime through the import screen (Files / document picker) and stores
it in the app's `Documents/alttp/` folder. Saves live in
`Documents/alttp/saves/sram.dat` (8 KiB).

## Build

Built as a static library (`zelda3` target in the root `CMakeLists.txt`)
with hidden symbol visibility; only the `zelda_alttp_*` functions in
`host/zelda_alttp_host.h` are exported. SDL2 is initialised audio-only
inside the host glue — there is no SDL window, renderer or event loop.
