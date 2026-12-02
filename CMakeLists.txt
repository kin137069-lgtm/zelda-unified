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
  ${CMAKE_CURRENT_SOURCE_DIR}/engines/earthbound/host
  ${CMAKE_CURRENT_SOURCE_DIR}/shared/controls
  ${CMAKE_CURRENT_SOURCE_DIR}/apps/launcher
)
target_link_libraries(ZeldaUnified PRIVATE
  zelda3
  earthbound_host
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
