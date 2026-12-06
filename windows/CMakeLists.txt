cmake_minimum_required(VERSION 3.14)

set(PROJECT_NAME "fluent_tts")
project(${PROJECT_NAME} LANGUAGES CXX)

set(PLUGIN_NAME "fluent_tts_plugin")

add_library(${PLUGIN_NAME} SHARED
  "fluent_tts_plugin.cpp"
  "include/fluent_tts/fluent_tts_plugin_c_api.h"
)

target_compile_features(${PLUGIN_NAME} PUBLIC cxx_std_17)
target_compile_options(${PLUGIN_NAME} PRIVATE /EHsc)
set_target_properties(${PLUGIN_NAME} PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE
  FLUTTER_PLUGIN_IMPL NOMINMAX UNICODE _UNICODE)

target_include_directories(${PLUGIN_NAME} INTERFACE
  "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter flutter_wrapper_plugin ole32 shell32)

set(fluent_tts_bundled_libraries "" PARENT_SCOPE)
