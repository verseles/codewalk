# The program that puts an update in place after CodeWalk closed (#770). It
# also builds on its own, as tool/release/test_windows_updater.ps1 does.
cmake_minimum_required(VERSION 3.15)
project(codewalk_updater LANGUAGES CXX)

add_executable(codewalk_updater WIN32 "updater.cpp" "updater.rc")
target_compile_features(codewalk_updater PRIVATE cxx_std_17)
target_compile_options(codewalk_updater PRIVATE /W4 /WX)
target_compile_definitions(codewalk_updater PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN)
# It runs from outside the installation, without the libraries that are there.
# As part of the app the runtime comes in the flags, whose policy is older.
foreach(config DEBUG PROFILE RELEASE)
  string(REPLACE "/MD" "/MT" CMAKE_CXX_FLAGS_${config} "${CMAKE_CXX_FLAGS_${config}}")
endforeach()
set_property(TARGET codewalk_updater PROPERTY
  MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
target_link_libraries(codewalk_updater PRIVATE advapi32 shell32 user32)
