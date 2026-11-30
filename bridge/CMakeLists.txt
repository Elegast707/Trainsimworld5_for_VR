cmake_minimum_required(VERSION 3.20)
project(tsw_bridge CXX)

# Windows x64 only (UEVR plugins are DLLs loaded into the game).
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Path to a checkout of https://github.com/praydog/UEVR (we only use its
# include/ folder: uevr/API.h, uevr/API.hpp, uevr/Plugin.hpp).
# The headers are NOT copied into this repo; see docs/DESIGN.md "Licensing".
set(UEVR_DIR "" CACHE PATH "Path to a praydog/UEVR checkout")
if(NOT UEVR_DIR)
    message(FATAL_ERROR "Set -DUEVR_DIR=<path to UEVR checkout>")
endif()

add_library(tsw_bridge SHARED src/tsw_bridge.cpp)
target_include_directories(tsw_bridge PRIVATE "${UEVR_DIR}/include")
target_compile_definitions(tsw_bridge PRIVATE WIN32_LEAN_AND_MEAN NOMINMAX UNICODE _UNICODE)
target_link_libraries(tsw_bridge PRIVATE winhttp shell32 ole32)
