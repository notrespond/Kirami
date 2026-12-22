cmake_minimum_required(VERSION 3.20)
project(kirami_asr_sensevoice LANGUAGES CXX C)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE Release CACHE STRING "" FORCE)
endif()

# Match upstream FunASR windows-x64-vulkan CI: static self-contained binary
# whose only non-OS runtime dependency is the driver-provided vulkan-1.dll.
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded" CACHE STRING "" FORCE)

if(NOT DEFINED LLAMA_CPP_ROOT OR LLAMA_CPP_ROOT STREQUAL "")
  set(LLAMA_CPP_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../build/sensevoice-deps/llama.cpp")
endif()

if(NOT EXISTS "${LLAMA_CPP_ROOT}/ggml/CMakeLists.txt")
  message(FATAL_ERROR "LLAMA_CPP_ROOT does not contain ggml/CMakeLists.txt: ${LLAMA_CPP_ROOT}")
endif()

option(KIRAMI_SV_VULKAN "Enable ggml-vulkan GPU backend" ON)

set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
set(GGML_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(GGML_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(GGML_BACKEND_DL OFF CACHE BOOL "" FORCE)
set(GGML_VULKAN ${KIRAMI_SV_VULKAN} CACHE BOOL "" FORCE)
# Keep x86 SIMD baseline portable across consumer CPUs (match FunASR CI).
set(GGML_AVX OFF CACHE BOOL "" FORCE)
set(GGML_AVX2 OFF CACHE BOOL "" FORCE)
set(GGML_AVX_VNNI OFF CACHE BOOL "" FORCE)
set(GGML_AVX512 OFF CACHE BOOL "" FORCE)
set(GGML_AVX512_VBMI OFF CACHE BOOL "" FORCE)
set(GGML_AVX512_VNNI OFF CACHE BOOL "" FORCE)
set(GGML_AVX512_BF16 OFF CACHE BOOL "" FORCE)
set(GGML_FMA OFF CACHE BOOL "" FORCE)
set(GGML_F16C OFF CACHE BOOL "" FORCE)
set(GGML_BMI2 OFF CACHE BOOL "" FORCE)

add_subdirectory("${LLAMA_CPP_ROOT}/ggml" "${CMAKE_CURRENT_BINARY_DIR}/ggml")

add_subdirectory(
  "${CMAKE_CURRENT_SOURCE_DIR}/../kirami-asr-common"
  "${CMAKE_CURRENT_BINARY_DIR}/kirami-asr-common"
)

add_executable(kirami-asr-sensevoice
  src/main.cpp
  src/sv_text_utils.cpp
  src/fsmn_vad_stream.cpp
  src/sensevoice_engine.cpp
)

target_include_directories(kirami-asr-sensevoice PRIVATE
  src
  "${LLAMA_CPP_ROOT}/ggml/include"
)

if(MSVC)
  target_compile_options(kirami-asr-sensevoice PRIVATE /W3 /EHsc /utf-8)
  target_link_options(kirami-asr-sensevoice PRIVATE /SUBSYSTEM:CONSOLE)
endif()

target_link_libraries(kirami-asr-sensevoice PRIVATE
  kirami-asr-common
  ggml
)
