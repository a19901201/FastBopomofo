cmake_minimum_required(VERSION 3.20)

project(FastBopomofoCandidateUI LANGUAGES CXX RC)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# The helper runs in its own process and never loads into a host application,
# so it needs no TSF, no libIME2, and no COM plumbing -- only Win32 and GDI.
set(APP_ICON "${CMAKE_CURRENT_SOURCE_DIR}/../../pime_module/icon.ico")
if(NOT EXISTS "${APP_ICON}")
    set(APP_ICON "${CMAKE_CURRENT_SOURCE_DIR}/icon.ico")
endif()
configure_file(icon.rc.in "${CMAKE_CURRENT_BINARY_DIR}/icon.rc" @ONLY)
add_executable(FastBopomofoCandidateUI WIN32
    "${CMAKE_CURRENT_BINARY_DIR}/icon.rc"
    src/main.cpp
    src/CandidateRenderer.cpp
    src/ForegroundPolicy.cpp
    src/PipeServer.cpp
    src/TrayIcon.cpp
)

target_compile_definitions(FastBopomofoCandidateUI PRIVATE
    UNICODE
    _UNICODE
    NOMINMAX
    WIN32_LEAN_AND_MEAN
)

# Sources are UTF-8 without a BOM and contain Chinese literals. Without this,
# MSVC decodes them as the system ANSI codepage and mangles the strings.
if(MSVC)
    target_compile_options(FastBopomofoCandidateUI PRIVATE $<$<COMPILE_LANGUAGE:CXX>:/utf-8>)
endif()

target_link_libraries(FastBopomofoCandidateUI PRIVATE user32 gdi32 shell32 shlwapi)
