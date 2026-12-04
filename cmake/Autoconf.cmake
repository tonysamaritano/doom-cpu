include_guard(GLOBAL)

# Autoconf uses CPPFLAGS for preprocessor-only probes and CFLAGS for linking.
# Both must see the SDK selected for the rest of this build.
set(autoconf_cflags "-O2 ${CMAKE_C_FLAGS}")
set(autoconf_compiler "CC=${CMAKE_C_COMPILER}")
if(CMAKE_OSX_SYSROOT)
    string(APPEND autoconf_cflags " -isysroot ${CMAKE_OSX_SYSROOT}")
    list(APPEND autoconf_compiler "CPPFLAGS=$ENV{CPPFLAGS} -isysroot ${CMAKE_OSX_SYSROOT}")
endif()
list(APPEND autoconf_compiler "CFLAGS=${autoconf_cflags}")
