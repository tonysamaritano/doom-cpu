include_guard(GLOBAL)
include(ExternalProject)

# Only used after an exact cache hit on the pinned build recipes. Reuse the
# installation, never the other checkout's build paths or completion stamps.
function(doom_cpu_cached_rtl_tool tool)
    set(prefix "${DOOM_CPU_CACHED_RTL_TOOLS}/${tool}/install")
    foreach(file IN LISTS ARGN)
        if(NOT EXISTS "${prefix}/${file}")
            message(FATAL_ERROR "Incomplete ${tool} cache, missing ${prefix}/${file}")
        endif()
    endforeach()
    ExternalProject_Add(
        ${tool}
        EXCLUDE_FROM_ALL TRUE
        PREFIX "${DOOM_CPU_TOOLCHAIN_DIR}/cached-${tool}"
        INSTALL_DIR "${prefix}"
        DOWNLOAD_COMMAND ""
        CONFIGURE_COMMAND ""
        BUILD_COMMAND ""
        INSTALL_COMMAND ""
    )
endfunction()

doom_cpu_cached_rtl_tool(verilator bin/verilator bin/verilator_bin verilator-config.cmake)
doom_cpu_cached_rtl_tool(
    yosys
    bin/yosys
    bin/yosys-abc
    share/yosys/xilinx/cells_sim.v
    share/yosys/xilinx/cells_xtra.v
)
