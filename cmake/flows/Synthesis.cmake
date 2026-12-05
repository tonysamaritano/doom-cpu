include_guard(GLOBAL)
include(ExternalProject)

function(doom_cpu_add_mapped_netlist target)
    cmake_parse_arguments(PARSE_ARGV 1 SYNTH "" "DESIGN;CONFIG;PLATFORM;OUTPUT_DIR;MACRO_LIBERTY;MACRO_LEF;MEMORY_MAP" "")
    if(DEFINED SYNTH_UNPARSED_ARGUMENTS OR DEFINED SYNTH_KEYWORDS_MISSING_VALUES)
        message(FATAL_ERROR "Invalid mapped synthesis declaration for '${target}'")
    endif()
    doom_cpu_resolve_design("${SYNTH_DESIGN}" "${SYNTH_CONFIG}" design)
    if(NOT design_HDL STREQUAL "verilog-2005")
        message(FATAL_ERROR "Unsupported Yosys design language '${design_HDL}'")
    endif()

    string(TOUPPER "${SYNTH_PLATFORM}" platform)
    set(liberty "${DOOM_CPU_${platform}_LIBERTY}")
    set(platform_recipe "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/../platforms/${SYNTH_PLATFORM}/map.ys")
    if("${liberty}" STREQUAL "" OR NOT EXISTS "${platform_recipe}")
        message(FATAL_ERROR "No mapped synthesis platform '${SYNTH_PLATFORM}' is registered")
    endif()

    if(DEFINED SYNTH_OUTPUT_DIR)
        cmake_path(ABSOLUTE_PATH SYNTH_OUTPUT_DIR BASE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}"
            NORMALIZE OUTPUT_VARIABLE output_dir)
    else()
        set(output_dir "${PROJECT_BINARY_DIR}/targets/${target}")
    endif()
    set(netlist "${output_dir}/${design_TOP}.v")
    set(log "${output_dir}/synthesis.log")
    set(stats "${output_dir}/synthesis.stat")

    set(verilog_arguments "")
    set(prepare_inputs "")
    set(include_index 0)
    foreach(include_dir IN LISTS design_INCLUDE_DIRS)
        # Yosys leaves quotes in -I values. A local alias keeps spaces in an
        # include directory from changing how the command is tokenized.
        set(include_alias "rtl-include-${include_index}")
        list(APPEND prepare_inputs COMMAND "${CMAKE_COMMAND}" -E create_symlink
            "${include_dir}" "${include_alias}")
        string(APPEND verilog_arguments " -I${include_alias}")
        math(EXPR include_index "${include_index} + 1")
    endforeach()

    set(config_inputs "")
    if(NOT "${design_DEFINES}" STREQUAL "")
        # The native script parser retains quotes in -D arguments. A Verilog
        # source preserves define values containing spaces and quotes.
        set(config_defines "")
        foreach(define IN LISTS design_DEFINES)
            if(define MATCHES "^([^=]+)=(.*)$")
                string(APPEND config_defines "`define ${CMAKE_MATCH_1} ${CMAKE_MATCH_2}\n")
            else()
                string(APPEND config_defines "`define ${define} 1\n")
            endif()
        endforeach()
        file(CONFIGURE OUTPUT "${output_dir}/config-defines.v" CONTENT "@config_defines@" @ONLY)
        list(APPEND config_inputs "${output_dir}/config-defines.v")
        string(APPEND verilog_arguments " config-defines.v")
    endif()
    foreach(source IN LISTS design_SOURCES)
        string(APPEND verilog_arguments " \"${source}\"")
    endforeach()

    set(stat_libraries "-liberty \"${liberty}\"")
    if(SYNTH_MACRO_LIBERTY)
        string(APPEND stat_libraries " -liberty \"${SYNTH_MACRO_LIBERTY}\"")
    endif()
    if(SYNTH_MEMORY_MAP)
        set(read_macro "read_liberty -lib -ignore_miss_func \"${SYNTH_MACRO_LIBERTY}\"")
        set(map_macro "read_verilog -defer -overwrite \"${SYNTH_MEMORY_MAP}\"")
    endif()
    set(parameter_arguments "")
    foreach(parameter IN LISTS design_PARAMETERS)
        string(REGEX REPLACE "^([^=]+)=(.*)$" " -chparam \\1 \\2" parameter_argument "${parameter}")
        string(APPEND parameter_arguments "${parameter_argument}")
    endforeach()

    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(yosys_bin "${INSTALL_DIR}/bin/yosys")
    set(synthesis_script "${output_dir}/synthesize.ys")
    set(synthesis_platform_script "${output_dir}/platform-map.ys")
    configure_file("${platform_recipe}" "${synthesis_platform_script}" COPYONLY)
    configure_file("${CMAKE_CURRENT_FUNCTION_LIST_DIR}/synthesis/map.ys.in" "${synthesis_script}" @ONLY)
    add_custom_command(
        OUTPUT "${netlist}" "${stats}" "${log}"
        COMMAND "${CMAKE_COMMAND}" -E rm -f "${netlist}"
        ${prepare_inputs}
        COMMAND "${yosys_bin}" -Q -q -l "${log}" -s "${synthesis_script}"
        COMMAND "${CMAKE_COMMAND}" -E rename mapped.tmp.v "${netlist}"
        DEPENDS yosys "${yosys_bin}" "${INSTALL_DIR}/bin/yosys-abc"
            "${design_MANIFEST}" ${design_SOURCES} ${design_HEADERS} ${config_inputs} "${SYNTH_MACRO_LIBERTY}" "${SYNTH_MEMORY_MAP}"
            "${synthesis_script}" "${synthesis_platform_script}" "${liberty}"
        WORKING_DIRECTORY "${output_dir}"
        COMMENT "Mapping ${SYNTH_DESIGN} (${SYNTH_CONFIG}) to ${SYNTH_PLATFORM} standard cells"
        VERBATIM
    )

    set(${target}_TOP "${design_TOP}" PARENT_SCOPE)
    set(${target}_OUTPUT_DIR "${output_dir}" PARENT_SCOPE)
    set(${target}_NETLIST "${netlist}" PARENT_SCOPE)
    set(${target}_STATS "${stats}" PARENT_SCOPE)
    set(${target}_LOG "${log}" PARENT_SCOPE)
endfunction()
