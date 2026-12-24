include_guard(GLOBAL)
include(ExternalProject)

function(doom_cpu_prepare_yosys_sources output_dir design rom)
    set(verilog_arguments "")
    set(prepare_inputs "")
    set(include_index 0)
    foreach(include_dir IN LISTS ${design}_INCLUDE_DIRS)
        # Yosys leaves quotes in -I values. A local alias keeps spaces in an
        # include directory from changing how the command is tokenized.
        set(include_alias "rtl-include-${include_index}")
        list(
            APPEND prepare_inputs
            COMMAND
            "${CMAKE_COMMAND}"
            -E
            create_symlink
            "${include_dir}"
            "${include_alias}"
        )
        string(APPEND verilog_arguments " -I${include_alias}")
        math(EXPR include_index "${include_index} + 1")
    endforeach()

    set(config_inputs "")
    if(NOT "${${design}_DEFINES}" STREQUAL "")
        # The native script parser retains quotes in -D arguments. A Verilog
        # source preserves define values containing spaces and quotes.
        set(config_defines "")
        foreach(define IN LISTS ${design}_DEFINES)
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
    foreach(source IN LISTS ${design}_SOURCES)
        string(APPEND verilog_arguments " \"${source}\"")
    endforeach()

    set(parameter_arguments "")
    foreach(parameter IN LISTS ${design}_PARAMETERS)
        string(REGEX REPLACE "^([^=]+)=(.*)$" " -chparam \\1 \\2" parameter_argument "${parameter}")
        string(APPEND parameter_arguments "${parameter_argument}")
    endforeach()

    set(rom_output "")
    if(rom)
        get_target_property(profile ${rom} DOOM_CPU_CONFIG)
        if(NOT profile STREQUAL ${design}_ROM_PROFILE)
            message(FATAL_ERROR "${rom} targets ${profile}, expected ${${design}_ROM_PROFILE}")
        endif()
        get_target_property(mem ${rom} DOOM_CPU_MEM)
        list(
            APPEND prepare_inputs
            COMMAND
            "${CMAKE_COMMAND}"
            -E
            copy_if_different
            "${mem}"
            boot.mem
        )
        list(APPEND config_inputs ${rom} "${mem}")
        set(rom_output BYPRODUCTS "${output_dir}/boot.mem")
    endif()

    foreach(
        field
        IN
        ITEMS prepare_inputs verilog_arguments parameter_arguments config_inputs rom_output
    )
        set(${field} "${${field}}" PARENT_SCOPE)
    endforeach()
endfunction()

function(doom_cpu_add_mapped_netlist target)
    cmake_parse_arguments(
        PARSE_ARGV 1
        SYNTH
        ""
        "DESIGN;CONFIG;PLATFORM;OUTPUT_DIR;PAD_LIBERTY;PAD_MAP"
        "MACRO_LIBERTY;MACRO_LEF;MEMORY_MAP"
    )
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
        cmake_path(
            ABSOLUTE_PATH SYNTH_OUTPUT_DIR
            BASE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}"
            NORMALIZE
            OUTPUT_VARIABLE output_dir
        )
    else()
        set(output_dir "${PROJECT_BINARY_DIR}/targets/${target}")
    endif()
    set(netlist "${output_dir}/${design_TOP}.v")
    set(log "${output_dir}/synthesis.log")
    set(stats "${output_dir}/synthesis.stat")

    doom_cpu_prepare_yosys_sources("${output_dir}" design "")

    set(stat_libraries "-liberty \"${liberty}\"")
    set(read_macro "")
    set(map_macro "")
    foreach(macro_liberty IN LISTS SYNTH_MACRO_LIBERTY)
        string(APPEND stat_libraries " -liberty \"${macro_liberty}\"")
        string(APPEND read_macro "read_liberty -lib -ignore_miss_func \"${macro_liberty}\"\n")
    endforeach()
    foreach(memory_map IN LISTS SYNTH_MEMORY_MAP)
        string(APPEND map_macro "read_verilog -defer -overwrite \"${memory_map}\"\n")
    endforeach()
    if(SYNTH_PAD_MAP)
        string(APPEND stat_libraries " -liberty \"${SYNTH_PAD_LIBERTY}\"")
        set(read_pads "read_liberty -lib -ignore_miss_func \"${SYNTH_PAD_LIBERTY}\"")
        set(map_pads "read_verilog -defer -overwrite \"${SYNTH_PAD_MAP}\"")
        # Each port is one bond pad terminal. Split buses so a pad drives its
        # port bit directly instead of through an alias buffer.
        set(split_pad_ports "splitnets -ports ${design_TOP}")
    endif()
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(yosys_bin "${INSTALL_DIR}/bin/yosys")
    set(synthesis_script "${output_dir}/synthesize.ys")
    set(synthesis_platform_script "${output_dir}/platform-map.ys")
    configure_file("${platform_recipe}" "${synthesis_platform_script}" COPYONLY)
    configure_file(
        "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/synthesis/map.ys.in"
        "${synthesis_script}"
        @ONLY
    )
    add_custom_command(
        OUTPUT "${netlist}" "${stats}" "${log}"
        COMMAND "${CMAKE_COMMAND}" -E rm -f "${netlist}" ${prepare_inputs}
        COMMAND "${yosys_bin}" -Q -q -l "${log}" -s "${synthesis_script}"
        COMMAND "${CMAKE_COMMAND}" -E rename mapped.tmp.v "${netlist}"
        DEPENDS
            yosys
            "${yosys_bin}"
            "${INSTALL_DIR}/bin/yosys-abc"
            "${design_MANIFEST}"
            ${design_SOURCES}
            ${design_HEADERS}
            ${config_inputs}
            ${SYNTH_MACRO_LIBERTY}
            ${SYNTH_MEMORY_MAP}
            ${SYNTH_PAD_LIBERTY}
            ${SYNTH_PAD_MAP}
            "${synthesis_script}"
            "${synthesis_platform_script}"
            "${liberty}"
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

function(doom_cpu_add_synthesis_estimate target)
    cmake_parse_arguments(PARSE_ARGV 1 ESTIMATE "HIERARCHY" "DESIGN;CONFIG;PLATFORM;ROM" "")
    if(DEFINED ESTIMATE_UNPARSED_ARGUMENTS OR DEFINED ESTIMATE_KEYWORDS_MISSING_VALUES)
        message(FATAL_ERROR "Invalid synthesis estimate declaration for '${target}'")
    endif()
    get_property(recipe GLOBAL PROPERTY "DOOM_CPU_PLATFORM.${ESTIMATE_PLATFORM}.ESTIMATE_RECIPE")
    if(NOT recipe)
        message(FATAL_ERROR "No synthesis estimate platform '${ESTIMATE_PLATFORM}' is registered")
    endif()
    doom_cpu_resolve_design("${ESTIMATE_DESIGN}" "${ESTIMATE_CONFIG}" design)
    if(NOT design_HDL STREQUAL "verilog-2005")
        message(FATAL_ERROR "Unsupported Yosys design language '${design_HDL}'")
    endif()

    set(output_dir "${PROJECT_BINARY_DIR}/targets/${target}")
    set(stats "${output_dir}/synthesis.stat.json")
    set(memories "${output_dir}/memories.stat.json")
    # Count logic around hard RAMs, not a behavioural array mapped to flops.
    doom_cpu_design_memory_macros("${ESTIMATE_DESIGN}" "${ESTIMATE_CONFIG}" macros)
    set(macro_commands "")
    set(hierarchy "")
    if(ESTIMATE_HIERARCHY)
        # Retain actual instances and array geometry before blackboxing.
        set(hierarchy "${output_dir}/hierarchy.json")
        string(APPEND macro_commands "proc\nwrite_json hierarchy.json\n")
    endif()
    foreach(macro IN LISTS macros)
        # Parameterized names may contain a digest. Select by the original
        # HDL name, with an exact match for unparameterized modules.
        set(selection "=A:hdlname=${macro} =N:${macro} %u")
        string(APPEND macro_commands "select -assert-min 1 ${selection}\nblackbox ${selection}\n")
    endforeach()
    set(log "${output_dir}/synthesis.log")
    set(script "${output_dir}/estimate.ys")
    set(platform_script "${output_dir}/platform-estimate.ys")
    doom_cpu_prepare_yosys_sources("${output_dir}" design "${ESTIMATE_ROM}")
    configure_file("${CMAKE_CURRENT_FUNCTION_LIST_DIR}/synthesis/estimate.ys.in" "${script}" @ONLY)
    configure_file("${recipe}" "${platform_script}" COPYONLY)

    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(yosys_bin "${INSTALL_DIR}/bin/yosys")
    add_custom_command(
        OUTPUT "${stats}" "${memories}" "${log}" ${hierarchy} ${rom_output} ${prepare_inputs}
        COMMAND "${CMAKE_COMMAND}" -E rm -f estimate.tmp.json memories.tmp.json
        COMMAND "${yosys_bin}" -Q -q -l "${log}" -s "${script}"
        COMMAND "${CMAKE_COMMAND}" -E rename memories.tmp.json "${memories}"
        COMMAND "${CMAKE_COMMAND}" -E rename estimate.tmp.json "${stats}"
        DEPENDS
            yosys
            "${yosys_bin}"
            "${INSTALL_DIR}/bin/yosys-abc"
            "${design_MANIFEST}"
            ${design_SOURCES}
            ${design_HEADERS}
            ${config_inputs}
            "${script}"
            "${platform_script}"
        WORKING_DIRECTORY "${output_dir}"
        COMMENT
            "Estimating ${ESTIMATE_DESIGN} (${ESTIMATE_CONFIG}) on ${ESTIMATE_PLATFORM} with Yosys"
        VERBATIM
    )
    add_custom_target("${target}" DEPENDS "${stats}")
    set_target_properties(
        "${target}"
        PROPERTIES
            DOOM_CPU_ESTIMATE_STATS "${stats}"
            DOOM_CPU_ESTIMATE_MEMORIES "${memories}"
            DOOM_CPU_ESTIMATE_HIERARCHY "${hierarchy}"
            DOOM_CPU_ESTIMATE_MACROS "${macros}"
            DOOM_CPU_TOP "${design_TOP}"
    )
endfunction()
