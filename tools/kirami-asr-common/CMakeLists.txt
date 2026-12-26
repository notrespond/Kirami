cmake_minimum_required(VERSION 3.20)

add_library(kirami-asr-common STATIC
  src/json.cpp
  src/text_utils.cpp
  src/wasapi_capture.cpp
  src/mpv_audio_feeder.cpp
  src/sidecar_utils.cpp
)

target_include_directories(kirami-asr-common PUBLIC
  "${CMAKE_CURRENT_SOURCE_DIR}/src"
)

target_compile_features(kirami-asr-common PUBLIC cxx_std_17)

target_compile_definitions(kirami-asr-common PUBLIC
  UNICODE
  _UNICODE
  NOMINMAX
  WIN32_LEAN_AND_MEAN
)

if(MSVC)
  target_compile_options(kirami-asr-common PRIVATE /W4 /EHsc /utf-8)
endif()

target_link_libraries(kirami-asr-common PUBLIC
  ole32
  oleaut32
  uuid
  mmdevapi
)
