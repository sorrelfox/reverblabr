# SPDX-FileCopyrightText: 2026 Reverblabr contributors
# SPDX-License-Identifier: MPL-2.0
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

cmake_minimum_required(VERSION 3.24)

# **The version is written once, in VERSION**: everything built takes
# it from here, and what cannot be built from it (the AppStream release
# notes, a release tag) is checked against it. tools/release.sh changes it.
file(STRINGS "${CMAKE_CURRENT_SOURCE_DIR}/VERSION" RB_VERSION LIMIT_COUNT 1)
if(NOT RB_VERSION MATCHES "^[0-9]+\\.[0-9]+\\.[0-9]+$")
    message(FATAL_ERROR "VERSION must hold MAJOR.MINOR.PATCH on its first line, not \"${RB_VERSION}\"")
endif()
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/VERSION")

project(reverblabr VERSION ${RB_VERSION} LANGUAGES CXX)

# Minimum versions: the oldest supported platform (Kubuntu 26.04) sets them.
# Keep in sync with tools/check-deps.sh and docs/development.md.
set(QT_MIN_VERSION "6.10.0")
set(KF_MIN_VERSION "6.24.0")
set(PIPEWIRE_MIN_VERSION "1.6.0")

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

find_package(ECM ${KF_MIN_VERSION} REQUIRED NO_MODULE)
list(APPEND CMAKE_MODULE_PATH ${ECM_MODULE_PATH} ${PROJECT_SOURCE_DIR}/cmake)

# GCC's -Wmissing-include-dirs fires on the include directories Qt's code
# generators create during the build, which breaks builds with -Werror.
set(KDE_SKIP_MISSING_INCLUDE_DIRS_WARNINGS_SETTINGS TRUE)

include(KDEInstallDirs)
include(KDECMakeSettings)
include(KDECompilerSettings NO_POLICY_SCOPE)
include(ECMDeprecationSettings)
include(ECMQmlModule)
include(ECMSetupVersion)
include(ECMInstallIcons)
include(RbTranslateDataFile)
include(RbBlocks)
include(FeatureSummary)

# Our own code reports errors as values, but the standard library can throw,
# so exceptions stay enabled. See docs/conventions.md.
kde_enable_exceptions()

# With Clang, check functions marked RB_NONBLOCKING at compile time: they must
# not allocate, lock or call functions that might (see engine/rt/realtime.h).
if(CMAKE_CXX_COMPILER_ID MATCHES "Clang")
    add_compile_options(-Wfunction-effects)
endif()

# A target sees only the include directories it declares, not those of every
# directory it links against.
set(CMAKE_INCLUDE_CURRENT_DIR_IN_INTERFACE OFF)

find_package(Qt6 ${QT_MIN_VERSION} REQUIRED COMPONENTS Core DBus Gui Widgets Qml Quick QuickControls2 Sql Svg Xml)
find_package(KF6 ${KF_MIN_VERSION} REQUIRED COMPONENTS Config Kirigami I18n CoreAddons DBusAddons WindowSystem KIO GuiAddons Notifications StatusNotifierItem GlobalAccel)
# **The compositor's own window menu** for the frameless window of the
# Reverblabr appearances: Qt has no public call for it, and its Wayland
# client internals do. Optional — without them a right-click on the header
# opens a smaller menu of our own.
find_package(Qt6 ${QT_MIN_VERSION} QUIET COMPONENTS WaylandClientPrivate)
# **The all-users virtual devices**: a small helper the system bus
# starts as root, asked through KAuth and polkit. Optional — without KAuth
# the app still builds, and a device for all users is refused as needing a
# helper that is not there.
find_package(KF6Auth ${KF_MIN_VERSION} QUIET CONFIG)
set_package_properties(KF6Auth PROPERTIES
    TYPE OPTIONAL
    PURPOSE "Virtual devices for all users of the computer, through an administrator's password"
)
option(RB_BUILD_AUTH_HELPER "Build the all-users virtual devices helper and let the app call it (needs KF6Auth)" ${KF6Auth_FOUND})
if(RB_BUILD_AUTH_HELPER AND NOT KF6Auth_FOUND)
    message(FATAL_ERROR "RB_BUILD_AUTH_HELPER is on, but KF6Auth was not found (kf6-kauth-devel / libkf6auth-dev)")
endif()
# **The handbook** that Help → Handbook (F1) opens in KHelpCenter,
# doc/index.docbook, built with KDocTools. Optional — without it the build
# has no handbook, and F1 finds none to open.
find_package(KF6DocTools ${KF_MIN_VERSION} QUIET CONFIG)
set_package_properties(KF6DocTools PROPERTIES
    TYPE OPTIONAL
    PURPOSE "The handbook, opened with F1"
)
option(RB_BUILD_HANDBOOK "Build and install the handbook (needs KF6DocTools)" ${KF6DocTools_FOUND})
if(RB_BUILD_HANDBOOK AND NOT KF6DocTools_FOUND)
    message(FATAL_ERROR "RB_BUILD_HANDBOOK is on, but KF6DocTools was not found (kf6-kdoctools-devel / libkf6doctools-dev)")
endif()
find_package(PkgConfig REQUIRED)
pkg_check_modules(PIPEWIRE REQUIRED IMPORTED_TARGET libpipewire-0.3>=${PIPEWIRE_MIN_VERSION})
# **Speech Denoise** (ADR-0016): RNNoise, the distribution's. Optional —
# Fedora packages it (rnnoise-devel) but Kubuntu 26.04 does not, and a build
# without it has every other block and no Speech Denoise in the library.
pkg_check_modules(RNNOISE QUIET IMPORTED_TARGET rnnoise>=0.2)
# Debian's rnnoise.pc says "Version: unknown". Its header is 0.2's, which
# is the first to have rnnoise_model_from_buffer(), so that is checked instead.
if(NOT RNNOISE_FOUND)
    pkg_check_modules(RNNOISE_ANY QUIET rnnoise)
    if(RNNOISE_ANY_FOUND AND RNNOISE_ANY_VERSION STREQUAL "unknown")
        include(CheckCXXSymbolExists)
        set(CMAKE_REQUIRED_INCLUDES ${RNNOISE_ANY_INCLUDE_DIRS})
        set(CMAKE_REQUIRED_LIBRARIES ${RNNOISE_ANY_LINK_LIBRARIES})
        check_cxx_symbol_exists(rnnoise_model_from_buffer "cstdio;rnnoise.h" RB_RNNOISE_HAS_MODEL_FROM_BUFFER)
        unset(CMAKE_REQUIRED_INCLUDES)
        unset(CMAKE_REQUIRED_LIBRARIES)
        if(RB_RNNOISE_HAS_MODEL_FROM_BUFFER)
            pkg_check_modules(RNNOISE QUIET IMPORTED_TARGET rnnoise)
        endif()
    endif()
endif()
option(RB_BUILD_SPEECH_DENOISE "Build the Speech Denoise block (needs RNNoise 0.2)" ${RNNOISE_FOUND})
if(RB_BUILD_SPEECH_DENOISE AND NOT RNNOISE_FOUND)
    message(FATAL_ERROR "RB_BUILD_SPEECH_DENOISE is on, but RNNoise 0.2 was not found (rnnoise-devel on Fedora)")
endif()
add_feature_info(SpeechDenoise RB_BUILD_SPEECH_DENOISE "the Speech Denoise block, through RNNoise (rnnoise-devel on Fedora; not packaged for Kubuntu 26.04)")
if(NOT RNNOISE_FOUND)
    message(STATUS "Speech Denoise will not be built: RNNoise 0.2 was not found. Every other block is; see ADR-0016.")
elseif(NOT RB_BUILD_SPEECH_DENOISE)
    message(STATUS "Speech Denoise will not be built: RB_BUILD_SPEECH_DENOISE is off.")
endif()
# **The Model block** (ADR-0031): ONNX Runtime, the distribution's, linked by
# the block's host and nothing else. Optional, as for RNNoise: a build without
# it has every other block and no Model in the library.
pkg_check_modules(ONNXRUNTIME QUIET IMPORTED_TARGET libonnxruntime>=1.20)
option(RB_BUILD_MODEL_BLOCK "Build the Model block and its host (needs ONNX Runtime 1.20)" ${ONNXRUNTIME_FOUND})
if(RB_BUILD_MODEL_BLOCK AND NOT ONNXRUNTIME_FOUND)
    message(FATAL_ERROR "RB_BUILD_MODEL_BLOCK is on, but ONNX Runtime 1.20 was not found (onnxruntime-devel on Fedora)")
endif()
add_feature_info(ModelBlock RB_BUILD_MODEL_BLOCK "the Model block, through ONNX Runtime (onnxruntime-devel on Fedora)")
if(NOT ONNXRUNTIME_FOUND)
    message(STATUS "The Model block will not be built: ONNX Runtime 1.20 was not found. Every other block is; see ADR-0031.")
elseif(NOT RB_BUILD_MODEL_BLOCK)
    message(STATUS "The Model block will not be built: RB_BUILD_MODEL_BLOCK is off.")
endif()
# **CLAP plugins**: the CLAP SDK's headers, the distribution's. Optional
# for the same reason as RNNoise — Fedora packages them (clap-devel) and
# Kubuntu 26.04 does not — and a build without them has no CLAP block and
# does not look for CLAP plugins.
pkg_check_modules(CLAP QUIET IMPORTED_TARGET clap>=1.2)
option(RB_BUILD_CLAP "Host CLAP plugins (needs the CLAP SDK 1.2)" ${CLAP_FOUND})
if(RB_BUILD_CLAP AND NOT CLAP_FOUND)
    message(FATAL_ERROR "RB_BUILD_CLAP is on, but the CLAP SDK 1.2 was not found (clap-devel on Fedora)")
endif()
add_feature_info(ClapPlugins RB_BUILD_CLAP "CLAP plugins in the plugin host (clap-devel on Fedora; not packaged for Kubuntu 26.04)")
if(NOT CLAP_FOUND)
    message(STATUS "CLAP plugins will not be hosted: the CLAP SDK 1.2 was not found. LV2 plugins are.")
elseif(NOT RB_BUILD_CLAP)
    message(STATUS "CLAP plugins will not be hosted: RB_BUILD_CLAP is off.")
endif()
# **VST3 plugins** (ADR-0028): the VST3 SDK's interface headers, the
# distribution's, and nothing else of it. Only 3.8 and later, which are
# MIT-licensed; earlier releases were not. Optional for the same reason as
# CLAP — Fedora packages 3.8 (vst3sdk-devel) and Kubuntu 26.04 only 3.7 —
# and a build without it has no VST3 block and does not look for VST3
# plugins.
find_path(VST3SDK_INCLUDE_DIR pluginterfaces/vst/ivstaudioprocessor.h PATH_SUFFIXES vst3sdk)
set(VST3SDK_FOUND FALSE)
if(VST3SDK_INCLUDE_DIR)
    file(STRINGS "${VST3SDK_INCLUDE_DIR}/pluginterfaces/vst/vsttypes.h" _rb_vst3_lines
         REGEX "^#define[ \t]+kVstVersion(Major|Minor|Sub)[ \t]")
    set(VST3SDK_VERSION "")
    foreach(_rb_part Major Minor Sub)
        string(REGEX MATCH "kVstVersion${_rb_part}[ \t]+([0-9]+)" _rb_match "${_rb_vst3_lines}")
        list(APPEND VST3SDK_VERSION "${CMAKE_MATCH_1}")
    endforeach()
    list(JOIN VST3SDK_VERSION "." VST3SDK_VERSION)
    if(VST3SDK_VERSION VERSION_GREATER_EQUAL 3.8)
        set(VST3SDK_FOUND TRUE)
        add_library(Vst3Sdk::Interfaces INTERFACE IMPORTED)
        target_include_directories(Vst3Sdk::Interfaces INTERFACE "${VST3SDK_INCLUDE_DIR}")
    endif()
endif()
option(RB_BUILD_VST3 "Host VST3 plugins (needs the VST3 SDK 3.8)" ${VST3SDK_FOUND})
if(RB_BUILD_VST3 AND NOT VST3SDK_FOUND)
    message(FATAL_ERROR "RB_BUILD_VST3 is on, but the VST3 SDK 3.8 was not found (vst3sdk-devel on Fedora)")
endif()
add_feature_info(Vst3Plugins RB_BUILD_VST3 "VST3 plugins in the plugin host (vst3sdk-devel on Fedora; Kubuntu 26.04 packages only 3.7)")
if(NOT VST3SDK_FOUND)
    message(STATUS "VST3 plugins will not be hosted: the VST3 SDK 3.8 was not found. LV2 plugins are.")
elseif(NOT RB_BUILD_VST3)
    message(STATUS "VST3 plugins will not be hosted: RB_BUILD_VST3 is off.")
endif()

# **The Broadcast block** (ADR-0026): its password is kept in the
# desktop's secret store (KWallet on Plasma, the Secret Service elsewhere)
# through QtKeychain, in the engine. Optional — a build without QtKeychain
# has every other block and no Broadcast block, since a stream with nowhere
# safe to keep its password is not one to offer.
find_package(Qt6Keychain 0.14 QUIET CONFIG)
set_package_properties(Qt6Keychain PROPERTIES
    TYPE OPTIONAL
    PURPOSE "The Broadcast block's password, in the desktop's secret store"
)
option(RB_BUILD_BROADCAST "Build the Broadcast block (needs QtKeychain for Qt 6)" ${Qt6Keychain_FOUND})
if(RB_BUILD_BROADCAST AND NOT Qt6Keychain_FOUND)
    message(FATAL_ERROR "RB_BUILD_BROADCAST is on, but QtKeychain for Qt 6 was not found (qtkeychain-qt6-devel / qtkeychain-qt6-dev)")
endif()
add_feature_info(Broadcast RB_BUILD_BROADCAST "the Broadcast block, its password kept through QtKeychain (qtkeychain-qt6-devel on Fedora, qtkeychain-qt6-dev on Kubuntu)")
if(NOT Qt6Keychain_FOUND)
    message(STATUS "The Broadcast block will not be built: QtKeychain for Qt 6 was not found. Every other block is; see ADR-0026.")
elseif(NOT RB_BUILD_BROADCAST)
    message(STATUS "The Broadcast block will not be built: RB_BUILD_BROADCAST is off.")
endif()

# **The Live Stream block** (ADR-0027): a session's sound with a picture
# made for it, over RTMP. Its stream key is kept where the Broadcast
# block's password is, so it needs that block's QtKeychain; the picture is
# drawn with FreeType, HarfBuzz and fontconfig, the desktop's own text
# stack, because the engine has no GUI toolkit; FFmpeg's libswscale turns
# it into video. Optional, like Broadcast.
pkg_check_modules(LIVESTREAM_DRAWING QUIET IMPORTED_TARGET freetype2 harfbuzz fontconfig libswscale>=7)
set(_rb_livestream_possible OFF)
if(RB_BUILD_BROADCAST AND LIVESTREAM_DRAWING_FOUND)
    set(_rb_livestream_possible ON)
endif()
option(RB_BUILD_LIVESTREAM "Build the Live Stream block (needs QtKeychain, FreeType, HarfBuzz, fontconfig and libswscale)" ${_rb_livestream_possible})
if(RB_BUILD_LIVESTREAM AND NOT _rb_livestream_possible)
    message(FATAL_ERROR "RB_BUILD_LIVESTREAM is on, but it needs the Broadcast block's QtKeychain and FreeType, HarfBuzz, fontconfig and libswscale (freetype-devel harfbuzz-devel fontconfig-devel libswscale-free-devel / libfreetype-dev libharfbuzz-dev libfontconfig-dev libswscale-dev)")
endif()
add_feature_info(LiveStream RB_BUILD_LIVESTREAM "the Live Stream block: RTMP with a generated picture (QtKeychain, and freetype-devel harfbuzz-devel fontconfig-devel libswscale-free-devel on Fedora)")
if(NOT _rb_livestream_possible)
    message(STATUS "The Live Stream block will not be built: it needs QtKeychain, FreeType, HarfBuzz, fontconfig and libswscale. Every other block is; see ADR-0027.")
elseif(NOT RB_BUILD_LIVESTREAM)
    message(STATUS "The Live Stream block will not be built: RB_BUILD_LIVESTREAM is off.")
endif()

# **The hosts in the build tree** (ADR-0014, ADR-0031): a build that is run
# where it stands, before it is installed, starts the plugin host and the
# model host it built when no installed one is there. A package turns this
# off: its build folder is gone, or is a temporary folder any user can write
# to, so a packaged program carries no build path and starts only the
# installed hosts (or the ones REVERBLABR_PLUGIN_HOST and
# REVERBLABR_MODEL_HOST name).
option(RB_BUILD_TREE_HOSTS "Let a build that is not installed start the plugin and model hosts from its build tree (turn off for packages)" ON)
add_feature_info(BuildTreeHosts RB_BUILD_TREE_HOSTS "the plugin and model hosts are also looked for in the build tree (off in packages)")

if(BUILD_TESTING)
    find_package(Qt6 ${QT_MIN_VERSION} REQUIRED COMPONENTS Test QuickTest)
    find_package(GTest REQUIRED)
endif()

qt_policy(SET QTP0001 NEW)

# Fail the build on API that the minimum versions already deprecate.
ecm_set_disabled_deprecation_versions(QT ${QT_MIN_VERSION} KF ${KF_MIN_VERSION})

add_subdirectory(version)
add_subdirectory(dbus)
add_subdirectory(engine)
add_subdirectory(helper)
add_subdirectory(pluginhost)
if(RB_BUILD_MODEL_BLOCK)
    add_subdirectory(modelhost)
endif()
add_subdirectory(notify)
add_subdirectory(daemon)
add_subdirectory(ctl)
add_subdirectory(app)
# **The panel widget** (ADR-0024). Nothing of Plasma is needed to build it,
# only to show it, so it is built by default; a build for a desktop that is
# not Plasma can leave it out.
option(RB_BUILD_PLASMOID "Build the Plasma panel widget, Reverblabr Sessions" ON)
add_feature_info(PlasmaWidget RB_BUILD_PLASMOID "the Plasma panel widget, Reverblabr Sessions")
if(RB_BUILD_PLASMOID)
    add_subdirectory(plasmoid)
endif()
if(RB_BUILD_HANDBOOK)
    add_subdirectory(doc)
endif()

# Translations: every po/<language>/reverblabr.po is compiled and installed, so
# adding a language needs no code change. The template is regenerated with
# the extract-messages target and is not committed.
ki18n_install(po)
add_custom_target(extract-messages
    COMMAND ${PROJECT_SOURCE_DIR}/tools/extract-messages.sh ${PROJECT_SOURCE_DIR}/po
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Extracting translatable strings into po/reverblabr.pot"
    VERBATIM
)

if(BUILD_TESTING)
    add_subdirectory(tests)
endif()

# Test hook: tests/cmake configures the project with one of these values to
# prove that the layering check below catches the violation.
set(RB_LAYERING_SELFTEST "" CACHE STRING "Test only: inject a layering violation (rt-qt, dsp-qt, dsp-pipewire, engine-kf)")
mark_as_advanced(RB_LAYERING_SELFTEST)
if(RB_LAYERING_SELFTEST STREQUAL "rt-qt")
    target_link_libraries(reverblabr-rt PRIVATE Qt6::Core)
elseif(RB_LAYERING_SELFTEST STREQUAL "dsp-qt")
    target_link_libraries(reverblabr-dsp PRIVATE Qt6::Core)
elseif(RB_LAYERING_SELFTEST STREQUAL "dsp-pipewire")
    target_link_libraries(reverblabr-dsp PRIVATE PkgConfig::PIPEWIRE)
elseif(RB_LAYERING_SELFTEST STREQUAL "engine-kf")
    target_link_libraries(reverblabr-engine PRIVATE KF6::CoreAddons)
elseif(RB_LAYERING_SELFTEST)
    message(FATAL_ERROR "Unknown RB_LAYERING_SELFTEST value: ${RB_LAYERING_SELFTEST}")
endif()

# The layer rules; see docs/architecture.md.
include(RbLayering)
rb_check_layering(
    TARGETS reverblabr-rt reverblabr-dsp reverblabr-blocks reverblabr-graph reverblabr-record reverblabr-pluginproto
    FORBID qt kf pipewire
    REASON "The real-time, DSP, block, graph and recording layers are plain C++23, so they can run on the real-time thread (or beside it) and be tested offline."
)
if(RB_BUILD_LIVESTREAM)
    rb_check_layering(
        TARGETS reverblabr-livestream
        FORBID qt kf pipewire
        REASON "A live stream's picture is drawn on its own thread with FreeType, HarfBuzz and fontconfig, and encoded with FFmpeg: plain C++23, inside an engine that has no GUI toolkit (ADR-0027)."
    )
endif()
rb_check_layering(
    TARGETS reverblabr-telemetry reverblabr-pwconf reverblabr-pw reverblabr-mpris reverblabr-engine reverblabr-enginebus reverblabr-daemon-core reverblabrd
    FORBID kf qt-gui
    REASON "The engine uses only QtCore, QtDBus, QtSql and PipeWire, so it can later run as a headless daemon."
)
rb_check_layering(
    TARGETS reverblabr-notify
    FORBID kf qt-gui pipewire
    REASON "What is worth a notification, and its words, is shared with the daemon, which has no KDE Frameworks and no GUI (ADR-0017)."
)
rb_check_layering(
    TARGETS reverblabr-ctl reverblabr-ctl-core
    FORBID kf qt-gui pipewire
    REASON "reverblabr-ctl is a client of the public D-Bus API: QtCore and QtDBus, so it runs from a terminal, a script or cron, with nothing of the engine or the window in it."
)
if(RB_BUILD_PLASMOID)
    rb_check_layering(
        TARGETS reverblabr-plasmoidplugin
        FORBID kf pipewire
        REASON "The panel widget's plugin runs inside the desktop shell: it talks to the engine over the bus and reads the levels from the engine's memory, with QtCore, QtDBus and QtQml, and takes in nothing of the engine or the window."
    )
endif()
rb_check_layering(
    TARGETS reverblabr-plugin-host
    FORBID qt kf
    REASON "A plugin host starts with every plugin instance: the plugin, PipeWire and the protocol, and nothing else."
)
if(RB_BUILD_MODEL_BLOCK)
    rb_check_layering(
        TARGETS reverblabr-modelproto reverblabr-model-host
        FORBID qt kf pipewire
        REASON "A model host runs one model and reaches the block through shared memory: ONNX Runtime and the protocol, and neither the desktop nor the audio system (ADR-0031)."
    )
endif()
rb_check_layering(
    TARGETS reverblabr-helper-action
    FORBID kf qt-gui pipewire
    REASON "The all-users helper runs as root: it reads its arguments and writes one file with QtCore and the drop-in code, and loads nothing else."
)

feature_summary(WHAT ALL INCLUDE_QUIET_PACKAGES FATAL_ON_MISSING_REQUIRED_PACKAGES)
