# Zelda Unified — CMake superbuild (phase 1: launcher + A Link to the
# Past; phases 3 + 5 + 8: + Link's Awakening + The Minish Cap + GT Advance 2).
#
# One Xcode app target, one engine static library per game, one UIKit
# launcher. Later phases add their engines as further static-library
# targets (each with its own flags, pins and patches, in isolation) and
# link them into the same app target.
#
# Configure + build on a Mac (or a GitHub Actions macos-15 runner):
#   cmake -S . -B build/ios -G Xcode \
#     -DCMAKE_SYSTEM_NAME=iOS \
#     -DCMAKE_OSX_SYSROOT=iphoneos \
#     -DCMAKE_OSX_ARCHITECTURES=arm64 \
#     -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 \
#     -DCMAKE_BUILD_TYPE=Release
#   cmake --build build/ios --config Release --target ZeldaUnified
#
# The build is ROM-free: no game data is downloaded, generated or
# embedded anywhere. zelda3_assets.dat is imported by the user at
# runtime (see apps/launcher/GameImportViewController.m). The Minish
# Cap build fetches pre-generated, ROM-derived build inputs (offsets,
# converted data, pointer map — no game bytes) from the private data
# repo before configure, and the Link's Awakening build fetches
# pre-generated, ROM-derived build inputs (gen/rom.c + gen/rom_rom.c
# + gen/rom.h — the recompiler's C output, no ROM) from the same repo;
# the app also accepts a bundled copy (GameRegistry.bundledDataFilePath):
# the merged IPA is produced by placing zelda3_assets.dat in the built
# .app bundle locally at packaging time — never in git, never in CI.

cmake_minimum_required(VERSION 3.28)
project(ZeldaUnified C CXX OBJC OBJCXX ASM)

if(NOT CMAKE_SYSTEM_NAME STREQUAL "iOS")
  message(FATAL_ERROR "This project builds for iOS only. Configure with -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos")
endif()

# ---------------------------------------------------------------- SDL2
# SDL2 provides the engines' mutexes only (no SDL window, no SDL
# event loop, no SDL audio since v0.1.2 — the launcher drives audio
# through AVAudioEngine). Built from the pinned release tarball as a
# static library.
include(ExternalProject)
set(SDL2_INSTALL ${CMAKE_BINARY_DIR}/deps/SDL2)
ExternalProject_Add(sdl2_ep
  URL https://github.com/libsdl-org/SDL/releases/download/release-2.30.11/SDL2-2.30.11.tar.gz
  URL_HASH SHA256=8b8d4aef2038533da814965220f88f77d60dfa0f32685f80ead65e501337da7f
  CMAKE_ARGS
    -DCMAKE_INSTALL_PREFIX=${SDL2_INSTALL}
    -DCMAKE_SYSTEM_NAME=iOS
    -DCMAKE_OSX_SYSROOT=iphoneos
    -DCMAKE_OSX_ARCHITECTURES=arm64
    -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0
    -DCMAKE_BUILD_TYPE=Release
    -DSDL_SHARED=OFF
    -DSDL_STATIC=ON
    -DSDL_TEST=OFF
    -DSDL_TEST_LIBRARY=OFF
  BUILD_BYPRODUCTS ${SDL2_INSTALL}/lib/libSDL2.a
)
add_library(SDL2 STATIC IMPORTED GLOBAL)
set_target_properties(SDL2 PROPERTIES IMPORTED_LOCATION ${SDL2_INSTALL}/lib/libSDL2.a)
add_dependencies(SDL2 sdl2_ep)

# ------------------------------------------------- A Link to the Past
# snesrev/zelda3 @ 45a149d8, MIT. Built as a static library with hidden
# symbol visibility; only the zelda_alttp_* host functions are exported.
set(ZELDA3_DIR ${CMAKE_CURRENT_SOURCE_DIR}/engines/alttp/zelda3)
file(GLOB ZELDA3_SRC ${ZELDA3_DIR}/src/*.c)
list(REMOVE_ITEM ZELDA3_SRC ${ZELDA3_DIR}/src/glsl_shader.c) # OpenGL-only, unused on iOS
file(GLOB ZELDA3_SNES ${ZELDA3_DIR}/snes/*.c)
add_library(zelda3 STATIC
  ${ZELDA3_SRC}
  ${ZELDA3_SNES}
  ${ZELDA3_DIR}/third_party/opus-1.3.1-stripped/opus_decoder_amalgam.c
)
# NOTE: engines/alttp/zelda3/src/zelda_alttp_host.c is picked up by the
# ZELDA3_SRC glob above. It lives in src/ (not in host/) on purpose:
# the engine's headers must resolve by quoted include from src/, and
# adding src/ to the include path would shadow glibc's <features.h>
# with the engine's own features.h. The public header stays in host/.
target_include_directories(zelda3 PRIVATE
  ${ZELDA3_DIR}
  ${SDL2_INSTALL}/include/SDL2
)
target_compile_definitions(zelda3 PRIVATE SYSTEM_VOLUME_MIXER_AVAILABLE=0)
target_compile_options(zelda3 PRIVATE -fvisibility=hidden)
set_target_properties(zelda3 PROPERTIES C_STANDARD 11 C_EXTENSIONS ON)
add_dependencies(zelda3 sdl2_ep)
target_link_libraries(zelda3 PRIVATE SDL2)

# ------------------------------------------------------- Zelda II
# troyedwardsjr/z2rs v0.6.0 (4c5e344), MIT, vendored under
# engines/zelda2/z2rs/. The iOS glue is the z2-ios crate (staticlib)
# with the C API in engines/zelda2/host/zelda2_host.h; only the
# zelda2_* functions are exported. Built with Cargo — the workflow
# installs the pinned Rust toolchain + aarch64-apple-ios target
# before configure. The build is ROM-free: the user imports their
# Zelda II (USA) .nes at runtime (see GameImportViewController).
find_program(CARGO_EXE cargo REQUIRED)
set(Z2RS_DIR ${CMAKE_CURRENT_SOURCE_DIR}/engines/zelda2/z2rs)
set(Z2_IOS_LIB ${CMAKE_BINARY_DIR}/cargo-target/aarch64-apple-ios/release/libz2_ios.a)
include(ExternalProject)
ExternalProject_Add(z2_ios_ep
  SOURCE_DIR ${Z2RS_DIR}
  DOWNLOAD_COMMAND ""
  UPDATE_COMMAND ""
  PATCH_COMMAND ""
  CONFIGURE_COMMAND ""
  BUILD_COMMAND
    ${CMAKE_COMMAND} -E env
      CARGO_TARGET_DIR=${CMAKE_BINARY_DIR}/cargo-target
      ${CARGO_EXE} build --release --target aarch64-apple-ios
        --manifest-path ${Z2RS_DIR}/Cargo.toml -p z2-ios
  INSTALL_COMMAND ""
  BUILD_BYPRODUCTS ${Z2_IOS_LIB}
)
add_library(z2_ios STATIC IMPORTED GLOBAL)
set_target_properties(z2_ios PROPERTIES IMPORTED_LOCATION ${Z2_IOS_LIB})
add_dependencies(z2_ios z2_ios_ep)

# ------------------------------------------------- The Minish Cap
# awkitsune/tmc_macos @ dbb54d1 (v1.2.1), unlicensed — private only.
# The game runs on its own thread (port/src/apple/game.c); the
# launcher feeds keys and copies frames through the shared Metal
# view (see engines/tmc/host/tmc_host.h). Targets mirror awkitsune's
# port/CMakeLists.txt (tmc_game / tmc_port / tmc_data), minus the
# iOS shell, the macOS shell, the renderer and the GPU PPU — the
# launcher is the shell here.
set(TMC_DIR ${CMAKE_CURRENT_SOURCE_DIR}/engines/tmc/tmc_macos)
set(TMC_APPLE_DIR ${TMC_DIR}/port/src/apple)
set(TMC_GAME_DEFINITIONS PLATFORM_NATIVE=1 PORT_HOSTED=1 PORT_LAYOUT_64=1 NON_MATCHING=1 USA ENGLISH REVISION=0)

# Private data repo (kin137069-lgtm/zelda-unified-data), fetched by
# the workflow into the build dir before configure: extraction
# headers, the pre-generated --no-bake data dir + stamp, and the
# pre-generated state_map.c. The build is ROM-free — no datagen or
# statemap ever runs in CI. A missing fetch fails configure here,
# with the reason, rather than halfway through the build.
set(TMC_DATA_FETCH_DIR ${CMAKE_BINARY_DIR}/tmc-data)
set(TMC_ASSETS_BUILD_DIR ${TMC_DATA_FETCH_DIR}/assets-build)
if(NOT EXISTS ${TMC_ASSETS_BUILD_DIR}/assets/gfx_offsets.h)
    message(FATAL_ERROR "Extracted TMC assets not found in ${TMC_ASSETS_BUILD_DIR}. The workflow fetches them from the private data repo (kin137069-lgtm/zelda-unified-data) before configure — check the fetch step and the GAME_DATA_TOKEN secret.")
endif()
set(TMC_DATA_DIR ${TMC_DATA_FETCH_DIR}/data)
if(NOT EXISTS ${TMC_DATA_DIR}/mode.txt OR NOT EXISTS ${TMC_DATA_DIR}/sources.txt OR NOT EXISTS ${TMC_DATA_FETCH_DIR}/datagen.stamp)
    message(FATAL_ERROR "Pre-generated TMC data not found in ${TMC_DATA_DIR}. The workflow fetches it from the private data repo (kin137069-lgtm/zelda-unified-data) before configure — check the fetch step and the GAME_DATA_TOKEN secret.")
endif()
file(STRINGS ${TMC_DATA_DIR}/mode.txt TMC_DATA_MODE)
if(NOT TMC_DATA_MODE STREQUAL "rom")
    message(FATAL_ERROR "Pre-generated TMC data is in mode '${TMC_DATA_MODE}', not 'rom' — the fetched data dir is not the --no-bake one.")
endif()
set(TMC_STATE_MAP ${TMC_DATA_FETCH_DIR}/state_map.c)
if(NOT EXISTS ${TMC_STATE_MAP})
    message(FATAL_ERROR "Pre-generated TMC state map not found at ${TMC_STATE_MAP}. The workflow fetches it from the private data repo (kin137069-lgtm/zelda-unified-data) before configure — check the fetch step and the GAME_DATA_TOKEN secret.")
endif()
file(STRINGS ${TMC_DATA_DIR}/sources.txt TMC_DATA_SOURCES)

file(GLOB_RECURSE TMC_GAME_SOURCES CONFIGURE_DEPENDS ${TMC_DIR}/src/*.c)
list(REMOVE_ITEM TMC_GAME_SOURCES ${TMC_DIR}/src/eeprom.c) # port's eeprom.c emulates it
add_library(tmc_game STATIC ${TMC_GAME_SOURCES})
target_include_directories(tmc_game PRIVATE
  ${TMC_DIR}/include
  ${TMC_ASSETS_BUILD_DIR}
  ${TMC_DIR}/port/include
)
target_compile_definitions(tmc_game PRIVATE ${TMC_GAME_DEFINITIONS})
target_compile_options(tmc_game PRIVATE
  # Writable globals into the save state segment (port/include/port/state.h).
  -include ${TMC_DIR}/port/include/port/state_segment.h
  # The game relies on signed overflow and sign-bit shifts wrapping, as on the GBA.
  -fwrapv
  -fvisibility=hidden
  # Decomp idioms that are fine on GBA but noisy here; revisit as code gets ported.
  -Wno-missing-braces
  -Wno-deprecated-non-prototype
  -Wno-shift-negative-value
  -Wno-unused-variable
  -Wno-unused-but-set-variable
  -Wno-pointer-sign
  -Wno-macro-redefined
  -Wno-extra-semi
  # Keep the 64-bit hazards visible: these are the Phase 1 worklist.
  -Wint-to-pointer-cast
  -Wpointer-to-int-cast
  -Wcast-function-type-mismatch
)
set_target_properties(tmc_game PROPERTIES C_STANDARD 11 C_EXTENSIONS ON)

# Game data: the GBA data objects converted to native assembly by
# port/tools/datagen — pre-generated privately, fetched above. The
# .s files carry absolute paths (rewritten by the workflow's fetch
# step to the fetched location), and .incbin their .rodata.bin blobs.
add_library(tmc_data STATIC ${TMC_DATA_SOURCES})
set_target_properties(tmc_data PROPERTIES C_STANDARD 11 C_EXTENSIONS ON)

# The rooms the area renderer can load (port/src/arearender.c).
# Generated at build time from the vendored decomp data by a
# stdlib-only Python script — no ROM, no venv, no macOS-only tool.
set(TMC_AREA_ROOMS ${CMAKE_BINARY_DIR}/tmc-area-rooms.c)
add_custom_command(
    OUTPUT ${TMC_AREA_ROOMS}
    COMMAND python3 ${TMC_DIR}/port/scripts/area_rooms.py ${TMC_AREA_ROOMS}
    DEPENDS ${TMC_DIR}/port/scripts/area_rooms.py ${TMC_DIR}/port/scripts/room_smoke_rooms.py
        ${TMC_DIR}/data/map/room_headers.s ${TMC_DIR}/data/map/entity_headers.s
        ${TMC_DIR}/data/map/map_headers.s ${TMC_DIR}/data/map/tileset_headers.s
    COMMENT "Generating the TMC area renderer's room table"
    VERBATIM
)

file(GLOB TMC_PORT_ASM_SOURCES CONFIGURE_DEPENDS ${TMC_DIR}/port/src/asm/*.c)
# The m4a engine's assembly in C, the CGB channels, WAV output (port/src/sound).
file(GLOB TMC_PORT_SOUND_SOURCES CONFIGURE_DEPENDS ${TMC_DIR}/port/src/sound/*.c)
add_library(tmc_port STATIC
    ${TMC_DIR}/port/src/hw.c
    ${TMC_DIR}/port/src/bios.c
    ${TMC_DIR}/port/src/interrupts.c
    ${TMC_DIR}/port/src/data_glue.c
    ${TMC_DIR}/port/src/eeprom.c
    ${TMC_DIR}/port/src/trace.c
    ${TMC_DIR}/port/src/view.c
    ${TMC_DIR}/port/src/warp.c
    ${TMC_DIR}/port/src/mapdump.c
    ${TMC_DIR}/port/src/mapview.c
    ${TMC_DIR}/port/src/mapoverview.c
    ${TMC_DIR}/port/src/arearender.c
    ${TMC_AREA_ROOMS}
    ${TMC_DIR}/port/src/entitylistcheck.c
    ${TMC_DIR}/port/src/ppu.c
    ${TMC_DIR}/port/src/ppucapture.c
    ${TMC_DIR}/port/src/performance.c
    ${TMC_DIR}/port/src/frame.c
    ${TMC_DIR}/port/src/hw_crc.c
    ${TMC_DIR}/port/src/gfxdebug.c
    ${TMC_DIR}/port/src/romdata.c
    ${TMC_DIR}/port/src/state.c
    ${TMC_DIR}/port/src/heap.c
    ${TMC_STATE_MAP}
    ${TMC_PORT_ASM_SOURCES}
    ${TMC_PORT_SOUND_SOURCES}
    # Apple layer, shared with awkitsune's iOS app: the game thread,
    # RemoteIO audio, display-sync core, latency log. NOT the iOS
    # shell (app.m, gameview.m, romimport.m, settingsview.m,
    # touchcontrols.m, touchlayout.m, selftest.m, audiosession.m) and
    # NOT the renderer (renderer.m, gpuppu.m) — the launcher's shared
    # Metal view presents the CPU frame instead.
    ${TMC_APPLE_DIR}/game.c
    ${TMC_APPLE_DIR}/audio.c
    ${TMC_APPLE_DIR}/displaysynccore.m
    ${TMC_APPLE_DIR}/latency.c
)
# The port's game state (emulated hardware, EEPROM, sound engine)
# goes into the save state segment with the game's; renderers, tools
# and caches stay out.
set(TMC_PORT_STATE_SOURCES
    ${TMC_DIR}/port/src/hw.c
    ${TMC_DIR}/port/src/bios.c
    ${TMC_DIR}/port/src/interrupts.c
    ${TMC_DIR}/port/src/data_glue.c
    ${TMC_DIR}/port/src/eeprom.c
    ${TMC_DIR}/port/src/heap.c
    ${TMC_DIR}/port/src/sound/m4a_engine.c
    ${TMC_DIR}/port/src/sound/m4a_mixer.c
    ${TMC_DIR}/port/src/sound/psg.c
    ${TMC_PORT_ASM_SOURCES}
)
set_source_files_properties(${TMC_PORT_STATE_SOURCES} PROPERTIES
    COMPILE_OPTIONS "-include;${TMC_DIR}/port/include/port/state_segment.h")
# displaysynccore.m keeps a block in a static (upstream's iOS target
# builds it with ARC); the app target's ARC setting does not apply to
# this library target.
set_source_files_properties(${TMC_APPLE_DIR}/displaysynccore.m PROPERTIES
    COMPILE_OPTIONS "-fobjc-arc")
target_include_directories(tmc_port PRIVATE
    ${TMC_DIR}/include
    ${TMC_ASSETS_BUILD_DIR}
    ${TMC_DATA_DIR}
    ${TMC_DIR}/port/include
    ${TMC_APPLE_DIR}
)
target_compile_definitions(tmc_port PRIVATE ${TMC_GAME_DEFINITIONS})
target_compile_options(tmc_port PRIVATE -fvisibility=hidden)
set_target_properties(tmc_port PROPERTIES C_STANDARD 11 C_EXTENSIONS ON)

# ------------------------------------------------------- EarthBound
# TheRunaway5/Phase-Distorter v0.5 @ d6b5802, MIT. Static
# recompilation with an SDL-free session library; the iOS host blits
# the 256x224 framebuffer into the shared Metal view (see
# engines/earthbound/README.md). No upstream files modified.
# With these three set, the vendored build needs no Python, no
# ca65/ld65, no SDL2, no new workflow toolchain step.
set(EB_BUILD_FRONTEND OFF CACHE BOOL "" FORCE)
set(EB_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(EB_PREGENERATED_DIR ${CMAKE_CURRENT_SOURCE_DIR}/engines/earthbound/phase-distorter/generated CACHE PATH "" FORCE)
add_subdirectory(engines/earthbound/phase-distorter/cpp)

# The iOS glue: the earthbound_* C API the launcher calls (see
# engines/earthbound/host/earthbound_host.h). C++20, hidden symbol
# visibility; only the earthbound_* symbols are exported.
add_library(earthbound_host STATIC
  engines/earthbound/host/earthbound_host.cpp
)
target_include_directories(earthbound_host PUBLIC
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/earthbound/host
)
target_compile_options(earthbound_host PRIVATE -fvisibility=hidden)
set_target_properties(earthbound_host PROPERTIES CXX_STANDARD 20 CXX_EXTENSIONS OFF)
# eb_core already carries asset_profiles() (generated_assets.cpp is in
# EB_CORE_GENERATED_SOURCES); eb_native_asset_profiles is NOT linked.
# eb_video / eb_desktop / eb_imgui are never built (frontend off).
target_link_libraries(earthbound_host PUBLIC eb_session eb_core eb_assets)
# ------------------------------------------------- Link's Awakening
# sp00nznet/LinksAwakening v0.1.0 @ 58437d3, MIT; runtime
# sp00nznet/gb-recompiled @ c50ca3c, MIT. Static recompilation with a
# small interpreter fallback; the iOS host steps it one frame at a
# time (see engines/la/README.md). No upstream files modified.
# The runtime's own CMake is NOT used — it would drag in
# platform_sdl.cpp. The gbrt library below is the explicit source list
# from runtime/CMakeLists.txt with ImGui off (menu_gui_stubs.c /
# asset_viewer_stubs.c) and multiplayer off.
set(LA_HAS_IMGUI OFF CACHE BOOL "ImGui menu off on iOS (stubs)" FORCE)
set(LA_HAS_MULTIPLAYER OFF CACHE BOOL "Multiplayer lives in sp00nznet/la-mp" FORCE)

# Private data repo (kin137069-lgtm/zelda-unified-data), fetched by
# the workflow into the build dir before configure: the pre-generated
# gen/ (rom.h, rom.c, rom_rom.c). The build is ROM-free — no
# gbrecomp ever runs in CI. A missing fetch fails configure here,
# with the reason, rather than halfway through the build.
set(LA_GEN_DIR ${CMAKE_BINARY_DIR}/la-data/gen)
if(NOT EXISTS ${LA_GEN_DIR}/rom.c)
    message(FATAL_ERROR "Generated LA files not found in ${LA_GEN_DIR}. The workflow fetches them from the private data repo (kin137069-lgtm/zelda-unified-data) before configure — check the fetch step and the GAME_DATA_TOKEN secret.")
endif()
if(NOT EXISTS ${LA_GEN_DIR}/rom.h OR NOT EXISTS ${LA_GEN_DIR}/rom_rom.c)
    message(FATAL_ERROR "Generated LA files incomplete in ${LA_GEN_DIR} (need rom.h + rom.c + rom_rom.c). The workflow fetches them from the private data repo (kin137069-lgtm/zelda-unified-data) before configure — check the fetch step.")
endif()

set(LA_GBRT_DIR ${CMAKE_CURRENT_SOURCE_DIR}/engines/la/linksawakening/gbrecomp/runtime)
add_library(la_gbrt STATIC
  ${LA_GBRT_DIR}/src/gbrt.c
  ${LA_GBRT_DIR}/src/interpreter.c
  ${LA_GBRT_DIR}/src/ppu.c
  ${LA_GBRT_DIR}/src/audio.c
  ${LA_GBRT_DIR}/src/hwtrace.c
  ${LA_GBRT_DIR}/src/menu_gui_stubs.c
  ${LA_GBRT_DIR}/src/asset_viewer_stubs.c
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/la/platform_ios.c
)
target_include_directories(la_gbrt PRIVATE
  ${LA_GBRT_DIR}/include
  ${LA_GBRT_DIR}/src
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/la
)
target_compile_options(la_gbrt PRIVATE -fvisibility=hidden)
set_target_properties(la_gbrt PROPERTIES C_STANDARD 11 C_EXTENSIONS ON)

# The game itself: the recompiler's C output (one 105 MB translation
# unit — expect 5-15 min on the macOS runner; keep Release/-O2).
# rom.c's gb_dispatch / gb_dispatch_call are the strong definitions;
# the runtime's copies are weak by design, so no duplicate symbols.
add_library(la_game STATIC
  ${LA_GEN_DIR}/rom.c
  ${LA_GEN_DIR}/rom_rom.c
)
target_include_directories(la_game PRIVATE
  ${LA_GEN_DIR}
  ${LA_GBRT_DIR}/include
)
target_compile_options(la_game PRIVATE -fvisibility=hidden)
set_target_properties(la_game PROPERTIES C_STANDARD 11 C_EXTENSIONS ON)

# The iOS glue: the la_* C API the launcher calls (see
# engines/la/la_host.h). C11, hidden symbol visibility; only the
# la_* symbols are exported.
add_library(la_host STATIC
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/la/la_host.c
)
target_include_directories(la_host PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/la
  ${LA_GBRT_DIR}/include
  ${LA_GEN_DIR}
)
target_compile_options(la_host PRIVATE -fvisibility=hidden)
set_target_properties(la_host PROPERTIES C_STANDARD 11 C_EXTENSIONS ON)

# ------------------------------------------------- The Legend of Zelda
# jorimwalter/LegendOfZeldaNESRecomp v1.12.4 @ 33855145, on the
# mstan/nesrecomp cycle backend @ 41a3354 (cycle-accurate 6502 recomp,
# no JIT, no SDL). The engine is host-driven: the launcher steps one
# frame at a time (see engines/zelda1/host/zelda1_host.h).
#
# The 6502->C translation runs at configure time, so the build needs
# TWO private inputs, both supplied by the workflow before configure:
#   ZELDA1_ROM — the user's own PRG0 USA ROM (zelda-unified-data,
#     zelda1/zelda.nes; never in git, only transient on the runner).
#   ZELDA1_HOST_RECOMPILER — the NESRecomp binary built on the host
#     (macOS runner) from the vendored recompiler sources with the
#     host compiler; an iOS (cross) build cannot run its own
#     recompiler, and the framework FATALs on cross builds without one.
# The ROM is also imported by the user on the phone at runtime
# (Documents/zelda1/zelda.nes) and validated by the host glue.
set(ZELDA1_GAME_DIR ${CMAKE_CURRENT_SOURCE_DIR}/engines/zelda1/LegendOfZeldaNESRecomp)
set(ZELDA1_FRAMEWORK_DIR ${CMAKE_CURRENT_SOURCE_DIR}/engines/zelda1/nesrecomp)
set(ZELDA1_ROM "" CACHE FILEPATH "Path to the user's Zelda 1 (USA) PRG0 ROM (.nes), fetched from the private data repo")
set(ZELDA1_HOST_RECOMPILER "" CACHE FILEPATH "Path to a host-built NESRecomp binary (built with the host compiler before configure)")
if(NOT ZELDA1_ROM OR NOT EXISTS ${ZELDA1_ROM})
    message(FATAL_ERROR "Zelda 1 ROM not found at ZELDA1_ROM='${ZELDA1_ROM}'. The workflow fetches it from the private data repo (kin137069-lgtm/zelda-unified-data, zelda1/zelda.nes) before configure — check the fetch step and the GAME_DATA_TOKEN secret.")
endif()
if(NOT ZELDA1_HOST_RECOMPILER OR NOT EXISTS ${ZELDA1_HOST_RECOMPILER})
    message(FATAL_ERROR "Host NESRecomp binary not found at ZELDA1_HOST_RECOMPILER='${ZELDA1_HOST_RECOMPILER}'. The workflow builds it from the vendored recompiler sources with the host compiler before configure.")
endif()
find_package(Python3 3.11 REQUIRED COMPONENTS Interpreter)

# Configure-time codegen: translate the ROM's 6502 code to C. Mirrors
# the framework's nesrecomp_add_cycle_game (project.cmake) for a
# single stock image, but as a static library — the framework's
# function is executable-only.
set(ZELDA1_CODEGEN_DIR ${CMAKE_BINARY_DIR}/cycle-zelda1)
execute_process(
    COMMAND ${Python3_EXECUTABLE}
        ${ZELDA1_FRAMEWORK_DIR}/tools/cyc/prepare_project.py
        --rom ${ZELDA1_ROM}
        --recompiler ${ZELDA1_HOST_RECOMPILER}
        --out ${ZELDA1_CODEGEN_DIR}
        --game ${ZELDA1_GAME_DIR}/config/cycle/game-cycle-stock.toml
        --seeds ${ZELDA1_GAME_DIR}/config/cycle/cyc_seeds_stock.txt
        --captures ${ZELDA1_GAME_DIR}/config/cycle/cyc_captures_stock.txt
    RESULT_VARIABLE ZELDA1_CODEGEN_RESULT
    OUTPUT_VARIABLE ZELDA1_CODEGEN_OUT
    ERROR_VARIABLE ZELDA1_CODEGEN_ERR
)
if(NOT ZELDA1_CODEGEN_RESULT EQUAL 0)
    message(FATAL_ERROR "Zelda 1 codegen failed:\n${ZELDA1_CODEGEN_OUT}\n${ZELDA1_CODEGEN_ERR}")
endif()
include(${ZELDA1_CODEGEN_DIR}/sources.cmake)
# sources.cmake lists the generated files as absolute paths already
# (same as the framework's own project.cmake, which uses them
# directly — no PREPEND). Re-run codegen if the ROM or the inputs
# change.
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS
    ${CYC_PROJECT_DEPENDS} ${ZELDA1_FRAMEWORK_DIR}/tools/cyc/prepare_project.py)

# Minimal library shape (phase4-notes.md §7): the machine core, the
# hooks/mods files the core pulls in (cyc_state.c included — cyc_mod.c
# needs its cyc_snapshot_* functions, exactly as the framework's own
# NESRECOMP_CYC_SCHEDULER_SOURCES pairs them), the render/video/disk
# files, the generated game code, and the host glue. NOT included:
# cyc_hdpack.c (an optional component — hdpack.cmake only — whose
# header includes SDL.h unconditionally; hw_ppu.c's cyc_hdpack_* calls
# are all guarded by #ifdef NESRECOMP_CYCLE_HDPACK, which we do not
# define, so nothing references it). No mod-runtime stubs: the link
# proved nothing in the minimal set references the C++ mod_runtime.cpp
# symbols (the only referencer was cyc_hdpack.c, now excluded).
# cyc_state.c needs recomp_persistence/atomic_file.h, a submodule
# header that was never initialized and is NOT vendored — the glue
# provides a minimal replacement (host/recomp_persistence/) for the
# one function it uses. Excluded (verified by dependency greps): the
# CLI host (cyc_host.c, defines main()), the SDL shell, the session /
# replay / widescreen / cheat / diagnostics files, the game extras,
# recomp-ui, and the submodule-only shared-cores / recomp-net /
# retcomm-rbengine trees.
add_library(zelda1 STATIC
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/cpu6502.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/cpu6502_interp.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/hw_machine.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/hw_mapper.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/vendor/emu2413/emu2413.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/hw_ppu.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/hw_apu.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/hw_palette.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/cyc_trace.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/cyc_ring.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/cyc_run.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/cyc_ramview.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/cyc_overlay.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/cyc_hooks.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/cyc_mod.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/src/mod_function_hooks.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/src/mod_savestate.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/cyc_state.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/cyc_render.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/cyc_video.c
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc/cyc_disk_none.c
    ${CYC_PROJECT_SOURCES}
    ${CMAKE_CURRENT_SOURCE_DIR}/engines/zelda1/host/zelda1_host.c
    ${CMAKE_CURRENT_SOURCE_DIR}/engines/zelda1/host/recomp_persistence/atomic_file.c
)
target_include_directories(zelda1 PRIVATE
    ${ZELDA1_FRAMEWORK_DIR}/runner/cyc
    ${ZELDA1_FRAMEWORK_DIR}/runner/include
    ${ZELDA1_FRAMEWORK_DIR}/common
    ${CMAKE_CURRENT_SOURCE_DIR}/engines/zelda1/host
)
target_compile_definitions(zelda1 PRIVATE
    # Same as the game's own player program (game CMakeLists.txt):
    # PRG guards on, isolated native on, windowed (no input paths),
    # debug rings only in Debug builds.
    NESRECOMP_NATIVE_PRG_GUARDS=1
    NESRECOMP_ISOLATED_NATIVE=1
    NESRECOMP_BUILD_INPUT_PATHS=0
    NESRECOMP_DEBUG_RINGS=$<IF:$<CONFIG:Debug>,1,0>
    # The glue uses strdup (POSIX). Declared under gnu11 either way,
    # but state the requirement explicitly — a strict -std=c11 build
    # without this truncates the strdup pointer to int and segfaults
    # in zelda1_save_sram (host-test lesson, 2026-12-02).
    _POSIX_C_SOURCE=200809L
)
target_compile_options(zelda1 PRIVATE -fvisibility=hidden)
set_target_properties(zelda1 PROPERTIES C_STANDARD 11 C_EXTENSIONS ON)
if(NOT APPLE)
    target_link_libraries(zelda1 PRIVATE m)
endif()


# ------------------------------------------------------- GT Advance 2
# mstan/gbarecomp @ 75540b2, PolyForm Noncommercial 1.0.0 — private
# only. The game runs headless on its own thread inside
# gbarecomp::run_game() (--tcp); the iOS host drives it through the
# TCP debug seam (see engines/gt/host/gt_host.h). Static recompilation
# only: gt_start() sets GBARECOMP_STRICT_STATIC=1 and
# GBARECOMP_SELFHEAL_RECOMPILE=0 at runtime, and the self-heal default
# is off at configure too — a device has no toolchain to recompile
# with. No Rust toolchain step (C++ only).
set(GT_DIR ${CMAKE_CURRENT_SOURCE_DIR}/engines/gt)

# Private data repo (kin137069-lgtm/zelda-unified-data), fetched by
# the workflow into the build dir before configure: the pre-generated
# GT2 code (recompiled shards, dispatch table, symbol map, the
# generator's CMakeLists + the four framework headers it emitted).
# The build is ROM-free. A missing fetch fails configure here, with
# the reason, rather than halfway through the build (TMC pattern).
set(GT_DATA_FETCH_DIR ${CMAKE_BINARY_DIR}/gt2-data)
if(NOT EXISTS ${GT_DATA_FETCH_DIR}/generated/recompiled.h
   OR NOT EXISTS ${GT_DATA_FETCH_DIR}/generated/dispatch_table.cpp
   OR NOT EXISTS ${GT_DATA_FETCH_DIR}/generated/symbol_map.cpp
   OR NOT EXISTS ${GT_DATA_FETCH_DIR}/CMakeLists.txt)
    message(FATAL_ERROR "Pre-generated GT Advance 2 code not found in ${GT_DATA_FETCH_DIR}. The workflow fetches it from the private data repo (kin137069-lgtm/zelda-unified-data, gt2/) before configure — check the fetch step and the GAME_DATA_TOKEN secret.")
endif()

# GT Advance 3: the pre-generated code, generated with
# --output-prefix gt3_ (see engines/gt/host/gt3_host.h and
# ~/workspace/zelda-unified/phase9-notes.md "The two-program problem").
# Same private data repo, gt3/ — same rules as GT2: build dir only,
# never in the IPA. The symbol map is published in the data repo for
# offline PC -> name resolution but is NOT built into the app (it
# would register into the runtime's single global cart map and make
# GT Advance 2's debug PCs resolve against GT Advance 3 names — see
# gt3/CMakeLists.txt).
set(GT3_DATA_FETCH_DIR ${CMAKE_BINARY_DIR}/gt3-data)
if(NOT EXISTS ${GT3_DATA_FETCH_DIR}/generated/gt3_recompiled.h
   OR NOT EXISTS ${GT3_DATA_FETCH_DIR}/generated/gt3_dispatch_table.cpp
   OR NOT EXISTS ${GT3_DATA_FETCH_DIR}/CMakeLists.txt)
    message(FATAL_ERROR "Pre-generated GT Advance 3 code not found in ${GT3_DATA_FETCH_DIR}. The workflow fetches it from the private data repo (kin137069-lgtm/zelda-unified-data, gt3/) before configure — check the fetch step and the GAME_DATA_TOKEN secret.")
endif()

# Colin McRae Rally 2.0: the pre-generated code, generated with
# --output-prefix cmr2_ (see engines/gt/host/cmr2_host.h and
# ~/workspace/zelda-unified/phase10-notes.md "The two-program problem").
# Same private data repo, cmr2/ — same rules as GT2: build dir only,
# never in the IPA. The symbol map is published in the data repo for
# offline PC -> name resolution but is NOT built into the app (it
# would register into the runtime's single global cart map and make
# GT Advance 2's debug PCs resolve against Colin McRae Rally 2.0
# names — see cmr2/CMakeLists.txt).
set(CMR2_DATA_FETCH_DIR ${CMAKE_BINARY_DIR}/cmr2-data)
if(NOT EXISTS ${CMR2_DATA_FETCH_DIR}/generated/cmr2_recompiled.h
   OR NOT EXISTS ${CMR2_DATA_FETCH_DIR}/generated/cmr2_dispatch_table.cpp
   OR NOT EXISTS ${CMR2_DATA_FETCH_DIR}/CMakeLists.txt)
    message(FATAL_ERROR "Pre-generated Colin McRae Rally 2.0 code not found in ${CMR2_DATA_FETCH_DIR}. The workflow fetches it from the private data repo (kin137069-lgtm/zelda-unified-data, cmr2/) before configure — check the fetch step and the GAME_DATA_TOKEN secret.")
endif()

# The framework's SDL2 discovery must not pick up a host SDL2 on the
# build machine: the iOS path builds host_window as a stub and never
# links SDL (the app's own SDL2, built above for ALTTP, is a separate
# imported target and is untouched by these cache variables). A value
# ending in -NOTFOUND is false in CMake's if(), so the framework's
# `if(SDL2_INCLUDE_DIR AND SDL2_LIBRARY)` stays false either way —
# whether the find calls honour the pin or re-search inside the iOS
# sysroot, where no SDL2 exists.
set(SDL2_INCLUDE_DIR "SDL2_INCLUDE_DIR-NOTFOUND" CACHE PATH "" FORCE)
set(SDL2_LIBRARY "SDL2_LIBRARY-NOTFOUND" CACHE FILEPATH "" FORCE)
set(GBARECOMP_SELFHEAL_RECOMPILE_DEFAULT OFF CACHE BOOL "" FORCE)
add_subdirectory(${GT_DIR}/gbarecomp gbarecomp_build EXCLUDE_FROM_ALL)
add_subdirectory(${GT_DATA_FETCH_DIR} gt2_data_build)
add_subdirectory(${GT3_DATA_FETCH_DIR} gt3_data_build)
add_subdirectory(${CMR2_DATA_FETCH_DIR} cmr2_data_build)
# dispatch_table.cpp includes "native_program.h" from the framework's
# src/armv4t — the generated project only ships framework/include/.
target_include_directories(gbarecomp_game PRIVATE ${GT_DIR}/gbarecomp/src/armv4t)
target_include_directories(gt3_game PRIVATE ${GT_DIR}/gbarecomp/src/armv4t)
target_include_directories(cmr2_game PRIVATE ${GT_DIR}/gbarecomp/src/armv4t)

# The iOS glue: the gt_* C API the launcher calls (see
# engines/gt/host/gt_host.h). C++20, hidden symbol visibility; only
# the gt_* symbols are exported. gbarecomp_target_runtime() reads
# GBARECOMP_CORE_DIR for the framework root (its contract test sets
# it the same way) and links the runtime stack.
set(GBARECOMP_CORE_DIR ${GT_DIR}/gbarecomp)
add_library(gt_host STATIC
  engines/gt/host/gt_host.cpp
)
target_include_directories(gt_host PUBLIC
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/gt/host
)
target_include_directories(gt_host PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}/shared/controls
)
gbarecomp_target_runtime(gt_host)
target_link_libraries(gt_host PRIVATE gbarecomp_game)
target_compile_options(gt_host PRIVATE -fvisibility=hidden)
set_target_properties(gt_host PROPERTIES CXX_STANDARD 20 CXX_EXTENSIONS OFF)

# The iOS glue: the gt3_* C API the launcher calls (see
# engines/gt/host/gt3_host.h). Same shape as gt_host, own session,
# own TCP port (19843). Links the prefixed GT3 program (gt3_game);
# the gt3_kNativeProgram descriptor is what gt3_start() hands to
# run_game() via RunOptions::select_native_program (Patch 6).
add_library(gt3_host STATIC
  engines/gt/host/gt3_host.cpp
)
target_include_directories(gt3_host PUBLIC
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/gt/host
)
target_include_directories(gt3_host PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}/shared/controls
)
gbarecomp_target_runtime(gt3_host)
target_link_libraries(gt3_host PRIVATE gt3_game)
target_compile_options(gt3_host PRIVATE -fvisibility=hidden)
set_target_properties(gt3_host PROPERTIES CXX_STANDARD 20 CXX_EXTENSIONS OFF)
# The iOS glue: the cmr2_* C API the launcher calls (see
# engines/gt/host/cmr2_host.h). Same shape as gt_host, own session,
# own TCP port (19844). Links the prefixed CMR2 program (cmr2_game);
# the cmr2_kNativeProgram descriptor is what cmr2_start() hands to
# run_game() via RunOptions::select_native_program (Patch 6).
add_library(cmr2_host STATIC
  engines/gt/host/cmr2_host.cpp
)
target_include_directories(cmr2_host PUBLIC
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/gt/host
)
target_include_directories(cmr2_host PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}/shared/controls
)
gbarecomp_target_runtime(cmr2_host)
target_link_libraries(cmr2_host PRIVATE cmr2_game)
target_compile_options(cmr2_host PRIVATE -fvisibility=hidden)
set_target_properties(cmr2_host PROPERTIES CXX_STANDARD 20 CXX_EXTENSIONS OFF)
# ---------------------------------------------------------------- launcher
add_executable(ZeldaUnified MACOSX_BUNDLE
  apps/launcher/main.m
  apps/launcher/AppDelegate.m
  apps/launcher/LibraryViewController.m
  apps/launcher/GameImportViewController.m
  apps/launcher/EngineHostViewController.m
  apps/launcher/GameRegistry.m
  apps/launcher/ZELDABundledData.m
  engines/tmc/host/tmc_host.m
  shared/controls/ZELDAPadLook.m
  shared/controls/ZELDAButtonIcon.m
  shared/controls/ZELDAPadOverlay.mm
  shared/controls/ZELDAPadSettings.m
  apps/launcher/Assets.xcassets
  apps/launcher/LaunchScreen.storyboard
)
# The shipped 4:3-defaults config lands in the bundle's Resources; the
# host copies it into Documents/alttp/ on first launch.
set_source_files_properties(engines/alttp/zelda3.ini PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
target_sources(ZeldaUnified PRIVATE engines/alttp/zelda3.ini)
target_include_directories(ZeldaUnified PRIVATE
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/alttp/host
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/zelda2/host
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/tmc/host
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/tmc/tmc_macos/port/src/apple
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/tmc/tmc_macos/port/include
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/earthbound/host
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/la
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/zelda1/host
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/gt/host
  ${CMAKE_CURRENT_SOURCE_DIR}/shared/controls
  ${CMAKE_CURRENT_SOURCE_DIR}/apps/launcher
)
target_link_libraries(ZeldaUnified PRIVATE
  zelda3
  z2_ios
  tmc_port
  # Plain entries (below) create the target dependency edge so the
  # Xcode generator actually builds these libraries. $<TARGET_FILE:>
  # inside a link-option string does NOT create that edge — Xcode
  # never scheduled them and the link failed on the missing .a files
  # (the Makefile/Ninja generators honour the genex, which is why
  # the Linux host-test configure checks passed and masked this).
  tmc_game
  tmc_data
  # Every object of the TMC game and its data, referenced or not
  # (the data's sections are found by name, not by symbol).
  "-Wl,-force_load,$<TARGET_FILE:tmc_game>"
  "-Wl,-force_load,$<TARGET_FILE:tmc_data>"
  # zlib: tmc_port's state.c compresses save states with
  # compress2/compressBound/uncompress (#include <zlib.h>). Without
  # this the link failed with undefined _compress2/_compressBound/
  # _uncompress (run 46802774504). Upstream's own Xcode project links
  # libz.tbd the same way; tmc_port has no link libraries of its own.
  "-lz"
  earthbound_host
  # Link's Awakening, as plain target entries (never via a
  # $<TARGET_FILE:> generator expression in a link-option string:
  # the Xcode generator never builds targets referenced only that
  # way — 2026-12-02 ~03:27 lesson).
  la_gbrt
  la_game
  la_host
  zelda1
  gt_host
  gt3_host
  cmr2_host
  SDL2
  "-framework UIKit"
  "-framework Foundation"
  "-framework Metal"
  "-framework MetalKit"
  "-framework QuartzCore"
  "-framework CoreGraphics"
  "-framework UniformTypeIdentifiers"
  "-framework AVFoundation"
  "-framework AudioToolbox"
  "-framework CoreAudio"
  "-framework CoreMotion"
  "-framework CoreVideo"
  "-framework GameController"
  "-framework CoreHaptics"
  # Rust's std links the Security framework on Apple platforms
  # (getrandom/SecRandomCopyBytes); the z2-ios staticlib needs it.
  "-framework Security"
  # SDL2's static library pulls these in: Bluetooth HID gamepads
  # (CoreBluetooth) and the UIKit OpenGL ES view (OpenGLES).
  "-framework CoreBluetooth"
  "-framework OpenGLES"
)
set_target_properties(ZeldaUnified PROPERTIES
  MACOSX_BUNDLE_INFO_PLIST ${CMAKE_CURRENT_SOURCE_DIR}/apps/launcher/Info.plist
  MACOSX_BUNDLE_GUI_IDENTIFIER dev.zelda.unified
  XCODE_ATTRIBUTE_PRODUCT_BUNDLE_IDENTIFIER dev.zelda.unified
  XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED NO
  XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY ""
  XCODE_ATTRIBUTE_IPHONEOS_DEPLOYMENT_TARGET 16.0
  XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "1,2"
  XCODE_ATTRIBUTE_ASSETCATALOG_COMPILER_APPICON_NAME AppIcon
  # The overlay uses __weak references; the CMake-generated project
  # does not enable ARC for .mm files unless asked.
  XCODE_ATTRIBUTE_CLANG_ENABLE_OBJC_ARC YES
  OUTPUT_NAME "Zelda Unified"
)

# The Zelda II engine (z2_ios) is built by Cargo at build time; the
# app link must wait for it.
add_dependencies(ZeldaUnified z2_ios_ep)
