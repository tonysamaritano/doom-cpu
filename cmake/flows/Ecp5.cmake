include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/Synthesis.cmake")

# Exercise the actual memories. An area estimate would blackbox them.
function(doom_cpu_add_ecp5_map target)
    cmake_parse_arguments(PARSE_ARGV 1 MAP "" "DESIGN;CONFIG;ROM" "")
    if(DEFINED MAP_UNPARSED_ARGUMENTS OR DEFINED MAP_KEYWORDS_MISSING_VALUES)
        message(FATAL_ERROR "Invalid ECP5 mapping declaration for '${target}'")
    endif()
    doom_cpu_resolve_design("${MAP_DESIGN}" "${MAP_CONFIG}" design)
    set(dir "${PROJECT_BINARY_DIR}/targets/${target}")
    set(script "${dir}/map.ys")
    doom_cpu_prepare_yosys_sources("${dir}" design "${MAP_ROM}")
    configure_file("${CMAKE_CURRENT_FUNCTION_LIST_DIR}/synthesis/ecp5.ys.in" "${script}" @ONLY)
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(bin "${INSTALL_DIR}/bin")
    add_custom_command(
        OUTPUT
            "${dir}/cells.json"
            "${dir}/memories.il"
            "${dir}/map.log"
            ${rom_output}
            ${prepare_inputs}
        COMMAND "${bin}/yosys" -Q -q -l map.log -s "${script}"
        DEPENDS
            yosys
            "${bin}/yosys"
            "${bin}/yosys-abc"
            "${design_MANIFEST}"
            ${design_SOURCES}
            ${design_HEADERS}
            ${config_inputs}
            "${script}"
        WORKING_DIRECTORY "${dir}"
        COMMENT "Mapping ${MAP_DESIGN} (${MAP_CONFIG}) to ECP5 cells"
        VERBATIM
    )
    add_custom_target("${target}" DEPENDS "${dir}/cells.json")
    set_property(TARGET "${target}" PROPERTY DOOM_CPU_TOP "${design_TOP}")
endfunction()
