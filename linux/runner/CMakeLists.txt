cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "main.cc"
  "mpris_service.cc"
  "my_application.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
# Force system libgcc_s.so.1 ahead of libflutter_linux_gtk.so in DT_NEEDED.
# Flutter's Linux engine statically links LLVM's libunwind and exports
# unversioned _Unwind_* symbols except _Unwind_GetCFA; without this, libraries
# loaded via dlopen (such as libmpv -> libluajit) split their DWARF unwind
# calls across both unwinders and crash with SIGSEGV on any LuaJIT trace abort.
target_link_options(${BINARY_NAME} PRIVATE
  "SHELL:-Wl,--push-state,--no-as-needed -lgcc_s -Wl,--pop-state"
)
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
