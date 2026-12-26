include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomSoc.cmake")

# A chip wraps one SoC configuration in bond pads. Physical platforms bind the
# pad cells to their IO library; simulation keeps the plain buffers.
doom_cpu_add_rtl_block(NAME chip_pads SOURCES "../../rtl/chip/chip_pads.v")
doom_cpu_add_pad_cells(BLOCK chip_pads MODULES chip_pad_input chip_pad_output)
doom_cpu_add_rtl_block(
    NAME risc_doom_chip
    SOURCES "../../rtl/chip/risc_doom_chip.v"
    DEPENDS risc_doom_soc chip_pads
)
doom_cpu_add_design(NAME risc_doom_chip ROOT risc_doom_chip TOP risc_doom_chip HDL verilog-2005)

# Reuse a SoC profile's blocks, defines and memory map. The chip top forwards
# only the parameters its fixed pad list can serve, so reject any other.
function(doom_cpu_add_chip_config profile)
    set(soc "DOOM_CPU_DESIGN.risc_doom_soc.CONFIG.${profile}")
    get_property(registered GLOBAL PROPERTY "${soc}.DEFINES" SET)
    if(NOT registered)
        message(FATAL_ERROR "Unknown SoC profile '${profile}' for a chip configuration")
    endif()
    get_property(top_file GLOBAL PROPERTY "DOOM_CPU_RTL_BLOCK.risc_doom_chip.SOURCES")
    file(READ "${top_file}" rtl)
    string(
        REGEX MATCH "module[ \t\r\n]+risc_doom_chip[ \t\r\n]*#[ \t\r\n]*\\([^;]*\\)[ \t\r\n]*\\("
        header
        "${rtl}"
    )
    foreach(field IN ITEMS DEPENDS DEFINES PARAMETERS)
        get_property(${field} GLOBAL PROPERTY "${soc}.${field}")
    endforeach()
    foreach(parameter IN LISTS PARAMETERS)
        string(REGEX REPLACE "=.*$" "" name "${parameter}")
        if(NOT header MATCHES "[ \t\r\n,]${name}[ \t\r\n]*=")
            message(
                FATAL_ERROR
                "Chip top cannot forward SoC parameter '${name}' of profile '${profile}'"
            )
        endif()
    endforeach()
    set(arguments DEPENDS ${DEPENDS})
    if(DEFINES)
        list(APPEND arguments DEFINES ${DEFINES})
    endif()
    if(PARAMETERS)
        list(APPEND arguments PARAMETERS ${PARAMETERS})
    endif()
    doom_cpu_add_design_config(DESIGN risc_doom_chip NAME "${profile}" ${arguments})
    set_property(GLOBAL APPEND PROPERTY DOOM_CPU_CHIP_PROFILES "${profile}")
endfunction()

foreach(
    profile
    IN
    ITEMS
        rd32i-rev1-chip
        rd32im-unoptimized-chip
        rd32imd-unoptimized-chip
        rd32imd-optimized-chip
        rd32imd-tp1-chip
)
    doom_cpu_add_chip_config(${profile})
endforeach()
