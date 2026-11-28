# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(inkflow LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "inkflow")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# Fix for permission_handler MSVC compiler error
add_definitions(-D_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd"4100")
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")


# Ensure FLUTTER_TARGET_PLATFORM is defined when CMake is invoked directly by
# IDE extensions (such as VS Code CMake Tools) outside of `flutter build windows`,
# so plugins like `printing` don't fail on `string(REPLACE ... ${FLUTTER_TARGET_PLATFORM})`.
if(NOT DEFINED FLUTTER_TARGET_PLATFORM OR "${FLUTTER_TARGET_PLATFORM}" STREQUAL "")
  if(CMAKE_SYSTEM_PROCESSOR MATCHES "ARM64|arm64")
    set(FLUTTER_TARGET_PLATFORM "windows-arm64")
  else()
    set(FLUTTER_TARGET_PLATFORM "windows-x64")
  endif()
endif()

# Workaround for pdfx/printing Windows build failure ("Build step for pdfium failed: 1").
# pdfx sets PDFIUM_URL to https://github.com/bblanchon/pdfium-binaries/releases/download/chromium/4690/pdfium-win-x64.tgz,
# which fails with HTTP 504 Gateway Time-out on GitHub's web tag router due to thousands of "chromium/*"
# tags in that repository. Pre-fetch the SHA256-verified archive via GitHub's REST API asset endpoint into
# %LOCALAPPDATA%/pdfium-cache (persisted across `flutter clean`) and redirect PDFIUM_URL to the local file.
if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/flutter/ephemeral/.plugin_symlinks/pdfx/windows/CMakeLists.txt")
  if(DEFINED ENV{LOCALAPPDATA} AND NOT "$ENV{LOCALAPPDATA}" STREQUAL "")
    file(TO_CMAKE_PATH "$ENV{LOCALAPPDATA}/pdfium-cache" _PDFIUM_CACHE_DIR)
  else()
    set(_PDFIUM_CACHE_DIR "${CMAKE_BINARY_DIR}/pdfium-cache")
  endif()
  file(MAKE_DIRECTORY "${_PDFIUM_CACHE_DIR}")
  set(_INKFLOW_PDFIUM_ARCHIVE "${_PDFIUM_CACHE_DIR}/pdfium-4690-win-x64.tgz")

  file(DOWNLOAD
    "https://api.github.com/repos/bblanchon/pdfium-binaries/releases/assets/48553701"
    "${_INKFLOW_PDFIUM_ARCHIVE}"
    HTTPHEADER "Accept: application/octet-stream"
    HTTPHEADER "User-Agent: inkflow-cmake"
    TLS_VERIFY ON
    EXPECTED_HASH SHA256=dedcdc9f495cb089ed8cf77c54c48378aa438905d089aa8e937198ab9fc4a8bc
    STATUS _PDFIUM_DL_STATUS
  )
  list(GET _PDFIUM_DL_STATUS 0 _PDFIUM_DL_CODE)
  if(_PDFIUM_DL_CODE EQUAL 0)
    macro(_inkflow_override_pdfium_url _var _access _value _list_file _stack)
      if("${_access}" STREQUAL "MODIFIED_ACCESS"
         AND "${_value}" MATCHES "^https://github\\.com/bblanchon/pdfium-binaries/releases/download/chromium/4690/")
        set(${_var} "${_INKFLOW_PDFIUM_ARCHIVE}")
      endif()
    endmacro()
    variable_watch(PDFIUM_URL _inkflow_override_pdfium_url)
  endif()
  unset(_PDFIUM_CACHE_DIR)
  unset(_PDFIUM_DL_STATUS)
  unset(_PDFIUM_DL_CODE)
endif()


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)

# Use a concrete directory for CMAKE_INSTALL_PREFIX so third-party plugins with
# relative install() destinations (such as ggml in whisper_ggml_plus) don't fail
# when CMake attempts to create directories containing generator expressions.
set(CMAKE_INSTALL_PREFIX "${CMAKE_BINARY_DIR}/runner" CACHE PATH "..." FORCE)

set(INSTALL_BUNDLE_DATA_DIR "${BUILD_BUNDLE_DIR}/data")
set(INSTALL_BUNDLE_LIB_DIR "${BUILD_BUNDLE_DIR}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${BUILD_BUNDLE_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime OPTIONAL)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)

# MyScript iink matematik tanıma yardımcı işlemi (bkz. windows/myscript_helper/)
# -- ayrı bir .NET Framework 4.8.1 konsol uygulaması olarak derlenir (CMake
# değil, "dotnet build" ile -- bkz. myscript_helper klasöründeki README).
# Burada sadece ÖNCEDEN DERLENMİŞ çıktısı inkflow.exe'nin yanına "myscript/"
# alt klasörü olarak kopyalanır. OPTIONAL: helper henüz derlenmemişse
# flutter build windows başarısız OLMAZ -- MathRecognizerBackend bu durumda
# UnavailableMathBackend'e düşer (bkz. math_recognition_service.dart).
install(DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/myscript_helper/bin/x64/Release/net481/"
  DESTINATION "${BUILD_BUNDLE_DIR}/myscript"
  COMPONENT Runtime OPTIONAL)
