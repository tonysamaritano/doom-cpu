find_package(Python3 REQUIRED COMPONENTS Interpreter)
set(kconfig_bin "${DOOM_CPU_TOOLCHAIN_DIR}/nuttx/bin")
set(inputs "${CMAKE_CURRENT_SOURCE_DIR}/Inputs.cmake")
# Check even warm cache hits. Ordinary host and RTL builds have no dependency here.
add_custom_target(
    nuttx-inputs
    COMMAND
        "${CMAKE_COMMAND}" "-DCACHE_DIR=${DOOM_CPU_DOWNLOAD_DIR}" "-DBIN_DIR=${kconfig_bin}"
        "-DPYTHON=${Python3_EXECUTABLE}" -P "${inputs}"
    VERBATIM
)
# The root check-project runs every registered CTest. Keep downloads opt-in.
add_custom_target(
    check-nuttx
    COMMAND
        "${Python3_EXECUTABLE}" -I -B "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_inputs.py"
        "${CMAKE_COMMAND}" "${inputs}" "${DOOM_CPU_DOWNLOAD_DIR}"
        "${PROJECT_BINARY_DIR}/targets/nuttx-inputs"
    DEPENDS nuttx-inputs
    VERBATIM
)
