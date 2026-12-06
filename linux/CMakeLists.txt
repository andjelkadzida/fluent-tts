cmake_minimum_required(VERSION 3.10)

set(PROJECT_NAME "fluent_tts")
project(${PROJECT_NAME} LANGUAGES CXX)

set(PLUGIN_NAME "fluent_tts_plugin")

# Speech Dispatcher client library. Install the headers with
#   sudo apt install libspeechd-dev      (Debian, Ubuntu)
#   sudo dnf install speech-dispatcher-devel   (Fedora)
find_package(PkgConfig REQUIRED)
pkg_check_modules(SPEECHD REQUIRED IMPORTED_TARGET speech-dispatcher)

add_library(${PLUGIN_NAME} SHARED
  "fluent_tts_plugin.cc"
)

target_compile_features(${PLUGIN_NAME} PUBLIC cxx_std_14)
set_target_properties(${PLUGIN_NAME} PROPERTIES CXX_VISIBILITY_PRESET hidden)
target_compile_definitions(${PLUGIN_NAME} PRIVATE FLUTTER_PLUGIN_IMPL)

target_include_directories(${PLUGIN_NAME} INTERFACE
  "${CMAKE_CURRENT_SOURCE_DIR}/include")
target_link_libraries(${PLUGIN_NAME} PRIVATE flutter)
target_link_libraries(${PLUGIN_NAME} PRIVATE PkgConfig::GTK PkgConfig::SPEECHD)

set(fluent_tts_bundled_libraries "" PARENT_SCOPE)
