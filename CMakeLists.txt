# Zelda Unified — CMake superbuild (phase 1: launcher + A Link to the
# Past; phase 3: + Link's Awakening).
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
# runtime (see apps/launcher/GameImportViewController.m). The Link's
# Awakening build fetches pre-generated, ROM-derived build inputs
# (gen/rom.c + gen/rom_rom.c + gen/rom.h — the recompiler's C output,
# no ROM) from the private data repo before configure; the app also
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
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/la
  ${CMAKE_CURRENT_SOURCE_DIR}/shared/controls
  ${CMAKE_CURRENT_SOURCE_DIR}/apps/launcher
)
target_link_libraries(ZeldaUnified PRIVATE
  zelda3
  # Link's Awakening, as plain target entries (never via a
  # $<TARGET_FILE:> generator expression in a link-option string:
  # the Xcode generator never builds targets referenced only that
  # way — 2026-12-02 ~03:27 lesson).
  la_gbrt
  la_game
  la_host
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
