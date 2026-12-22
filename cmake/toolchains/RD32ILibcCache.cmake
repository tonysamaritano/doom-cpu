set(fork "${CMAKE_CURRENT_LIST_DIR}/../../toolchain/llvm-project")
include("${fork}/libc/cmake/caches/baremetal_common.cmake")
include("${fork}/cmake/Modules/LLVMVersion.cmake")

# The freestanding target uses the pinned Clang version and ABI. Configure
# the runtime without linking CMake's hosted compiler probes.
foreach(lang IN ITEMS C CXX)
    set(CMAKE_${lang}_COMPILER_FORCED TRUE CACHE BOOL "")
    set(CMAKE_${lang}_COMPILER_ID_RUN TRUE CACHE BOOL "")
    set(CMAKE_${lang}_COMPILER_ID Clang CACHE STRING "")
    set(CMAKE_${lang}_COMPILER_VERSION
        "${LLVM_VERSION_MAJOR}.${LLVM_VERSION_MINOR}.${LLVM_VERSION_PATCH}"
        CACHE STRING
        ""
    )
endforeach()
set(CMAKE_INSTALL_LIBDIR lib CACHE STRING "")
set(CMAKE_C_STANDARD_COMPUTED_DEFAULT 17 CACHE STRING "")
set(CMAKE_CXX_STANDARD_COMPUTED_DEFAULT 17 CACHE STRING "")
set(CMAKE_C_EXTENSIONS_COMPUTED_DEFAULT ON CACHE BOOL "")
set(CMAKE_CXX_EXTENSIONS_COMPUTED_DEFAULT ON CACHE BOOL "")
