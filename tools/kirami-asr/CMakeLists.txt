cmake_minimum_required(VERSION 3.20)
project(kirami_asr LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE Release CACHE STRING "" FORCE)
endif()

# Root of the extracted official sherpa-onnx Windows x64 shared MT no-tts package.
# Default is the phase-1 local cache under build/asr_phase1; pass -DSHERPA_ONNX_ROOT=...
# for reproducible CI/packaging builds.
if(NOT DEFINED SHERPA_ONNX_ROOT OR SHERPA_ONNX_ROOT STREQUAL "")
  set(SHERPA_ONNX_ROOT
    "${CMAKE_CURRENT_SOURCE_DIR}/../../build/asr_phase1/runtime_dl/sherpa-onnx-v2.0.4-win-x64-shared-MT-Release-no-tts")
endif()

if(NOT EXISTS "${SHERPA_ONNX_ROOT}/include/sherpa-onnx/c-api/c-api.h")
  message(FATAL_ERROR "SHERPA_ONNX_ROOT does not contain include/sherpa-onnx/c-api/c-api.h: ${SHERPA_ONNX_ROOT}")
endif()

add_subdirectory(
  "${CMAKE_CURRENT_SOURCE_DIR}/../kirami-asr-common"
  "${CMAKE_CURRENT_BINARY_DIR}/kirami-asr-common"
)

add_executable(kirami-asr
  src/main.cpp
  src/asr_engine.cpp
)

target_include_directories(kirami-asr PRIVATE
  src
  "${SHERPA_ONNX_ROOT}/include"
)

if(MSVC)
  target_compile_options(kirami-asr PRIVATE /W4 /EHsc /utf-8)
  # The sidecar is a standalone process; keep it independent of the Flutter build flags.
  target_link_options(kirami-asr PRIVATE /SUBSYSTEM:CONSOLE)
endif()

target_link_libraries(kirami-asr PRIVATE
  kirami-asr-common
  "${SHERPA_ONNX_ROOT}/lib/sherpa-onnx-c-api.lib"
  "${SHERPA_ONNX_ROOT}/lib/onnxruntime.lib"
)

# Copy only the minimal shared libraries required at runtime next to the executable.
foreach(dll onnxruntime.dll onnxruntime_providers_shared.dll sherpa-onnx-c-api.dll)
  add_custom_command(TARGET kirami-asr POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
      "${SHERPA_ONNX_ROOT}/lib/${dll}"
      "$<TARGET_FILE_DIR:kirami-asr>/${dll}"
  )
endforeach()
