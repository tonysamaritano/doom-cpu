find_package(Python3 REQUIRED COMPONENTS Interpreter)
include(Release.cmake)
set(kconfig_bin "${DOOM_CPU_TOOLCHAIN_DIR}/nuttx/bin")
set(inputs "${CMAKE_CURRENT_SOURCE_DIR}/Inputs.cmake")
set(archives "${DOOM_CPU_DOWNLOAD_DIR}/${nuttx_os}" "${DOOM_CPU_DOWNLOAD_DIR}/${nuttx_apps}")
set(boot_work "${PROJECT_BINARY_DIR}/targets/nuttx-arty-a7-100t-boot")
# Check even warm cache hits. Ordinary host and RTL builds have no dependency here.
add_custom_target(
    nuttx-inputs
    COMMAND
        "${CMAKE_COMMAND}" "-DCACHE_DIR=${DOOM_CPU_DOWNLOAD_DIR}" "-DBIN_DIR=${kconfig_bin}"
        "-DPYTHON=${Python3_EXECUTABLE}" -P "${inputs}"
    VERBATIM
)
add_custom_target(
    nuttx-stage
    COMMAND
        "${Python3_EXECUTABLE}" -I -B "${CMAKE_CURRENT_SOURCE_DIR}/stage.py" "${boot_work}"
        ${archives}
    DEPENDS nuttx-inputs
    VERBATIM
)
# The root check-project runs every registered CTest. Keep downloads opt-in.
add_custom_target(
    check-nuttx
    COMMAND
        "${Python3_EXECUTABLE}" -I -B "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_inputs.py"
        "${CMAKE_COMMAND}" "${inputs}" "${DOOM_CPU_DOWNLOAD_DIR}"
        "${PROJECT_BINARY_DIR}/targets/nuttx-inputs"
    COMMAND
        "${Python3_EXECUTABLE}" -I -B "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_stage.py"
        "${CMAKE_CURRENT_SOURCE_DIR}" "${boot_work}" "${kconfig_bin}" ${archives}
    DEPENDS nuttx-stage
    VERBATIM
)
