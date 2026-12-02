# Zelda Unified — CMake superbuild (phase 1: launcher + A Link to the Past).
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
# runtime (see apps/launcher/GameImportViewController.m). The app also
# accepts a bundled copy (GameRegistry.bundledDataFilePath): the merged
# IPA is produced by placing zelda3_assets.dat in the built .app
# bundle locally at packaging time — never in git, never in CI.

cmake_minimum_required(VERSION 3.28)
project(ZeldaUnified C CXX OBJC OBJCXX)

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

# ---------------------------------------------------------------- launcher
add_executable(ZeldaUnified MACOSX_BUNDLE
  apps/launcher/main.m
  apps/launcher/AppDelegate.m
  apps/launcher/LibraryViewController.m
  apps/launcher/GameImportViewController.m
  apps/launcher/EngineHostViewController.m
  apps/launcher/GameRegistry.m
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
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/zelda1/host
  ${CMAKE_CURRENT_SOURCE_DIR}/shared/controls
  ${CMAKE_CURRENT_SOURCE_DIR}/apps/launcher
)
target_link_libraries(ZeldaUnified PRIVATE
  zelda3
  zelda1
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
