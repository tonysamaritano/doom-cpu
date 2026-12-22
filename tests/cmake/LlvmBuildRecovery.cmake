cmake_minimum_required(VERSION 3.28)
# A small stand-in for the fork exercises the parent build rules without rebuilding LLVM.
set(source "${WORK}/source")
set(build "${WORK}/build")
file(MAKE_DIRECTORY "${source}/toolchain/llvm-project/llvm")
file(
    WRITE "${source}/CMakeLists.txt"
    "cmake_minimum_required(VERSION 3.28)
project(driver LANGUAGES NONE)
set(DOOM_CPU_TOOLCHAIN_DIR \"\${PROJECT_BINARY_DIR}/toolchain\")
include(\"${MODULE}\")
"
)
file(
    WRITE "${source}/toolchain/llvm-project/llvm/CMakeLists.txt"
    [=[
cmake_minimum_required(VERSION 3.28)
project(compiler LANGUAGES NONE)
file(MAKE_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
file(APPEND "${CMAKE_BINARY_DIR}/configurations" "configure\n")
add_custom_target(llvm-mc COMMAND "${CMAKE_COMMAND}" -E touch "${CMAKE_BINARY_DIR}/bin/llvm-mc")
]=]
)
function(run)
    execute_process(COMMAND ${ARGV} COMMAND_ERROR_IS_FATAL ANY)
endfunction()
run("${CMAKE_COMMAND}"
    -S
    "${source}"
    -B
    "${build}"
    -G
    Ninja
)
set(llvm "${build}/toolchain/llvm")
run("${CMAKE_COMMAND}"
    --build
    "${build}"
    --target
    llvm-mc
)
file(READ "${llvm}/configurations" initial)
# A root cache update unrelated to the compiler should leave LLVM configured.
file(TOUCH "${build}/CMakeCache.txt")
run("${CMAKE_COMMAND}"
    --build
    "${build}"
    --target
    llvm-mc
)
file(READ "${llvm}/configurations" warm)
if(NOT warm STREQUAL initial)
    message(FATAL_ERROR "Root cache timestamp reconfigured LLVM")
endif()
file(REMOVE "${llvm}/build.ninja")
run("${CMAKE_COMMAND}"
    --build
    "${build}"
    --target
    llvm-mc
)
if(NOT EXISTS "${llvm}/build.ninja" OR NOT EXISTS "${llvm}/bin/llvm-mc")
    message(FATAL_ERROR "Missing LLVM build manifest was not recovered")
endif()
