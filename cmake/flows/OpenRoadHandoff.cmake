include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/Synthesis.cmake")

set(DOOM_CPU_OPENROAD_EXECUTABLE "" CACHE FILEPATH
    "Use this native OpenROAD executable instead of the cached LibreLane image")

function(doom_cpu_openroad_runner_files output)
    set(scripts "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/openroad")
    set(${output} "${scripts}/run.py" "${scripts}/runner.py"
        "${scripts}/container/Dockerfile" "${scripts}/container/group"
        PARENT_SCOPE)
endfunction()

function(doom_cpu_openroad_runner_args output)
    set(args "")
    if(DOOM_CPU_OPENROAD_EXECUTABLE)
        set(args --openroad "${DOOM_CPU_OPENROAD_EXECUTABLE}")
    endif()
    set(${output} "${args}" PARENT_SCOPE)
endfunction()

function(doom_cpu_add_synthesis target)
    cmake_parse_arguments(PARSE_ARGV 1 SYNTH "" "DESIGN;CONFIG;PLATFORM;MACRO_LIBERTY;MACRO_LEF;MEMORY_MAP" "")
    doom_cpu_add_mapped_netlist("${target}" ${ARGN})
    string(TOUPPER "${SYNTH_PLATFORM}" platform)
    set(liberty "${DOOM_CPU_${platform}_LIBERTY}")
    set(lefs ${DOOM_CPU_${platform}_LEFS} ${SYNTH_MACRO_LEF})
    if(NOT liberty OR NOT lefs)
        message(FATAL_ERROR "Platform '${SYNTH_PLATFORM}' must provide Liberty and ordered LEFs")
    endif()

    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    set(scripts "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/openroad")
    set(report "${${target}_OUTPUT_DIR}/openroad-link.log")
    doom_cpu_openroad_runner_args(runner_args)
    doom_cpu_openroad_runner_files(runner_files)
    add_custom_command(OUTPUT "${report}"
        COMMAND "${Python3_EXECUTABLE}" -B "${scripts}/link.py"
            --top "${${target}_TOP}" --netlist "${${target}_NETLIST}"
            --liberty "${liberty}" ${SYNTH_MACRO_LIBERTY} --lefs ${lefs} --log "${report}" ${runner_args}
        DEPENDS "${${target}_NETLIST}" "${liberty}" ${SYNTH_MACRO_LIBERTY} ${lefs} ${DOOM_CPU_OPENROAD_EXECUTABLE}
            "${scripts}/link.py" "${scripts}/link.tcl" ${runner_files}
        COMMENT "Checking the mapped ${target} netlist in OpenROAD"
        VERBATIM
    )
    add_custom_target("${target}" DEPENDS "${report}")
    set_target_properties("${target}" PROPERTIES
        DOOM_CPU_MACRO_LIBERTY "${SYNTH_MACRO_LIBERTY}" DOOM_CPU_MACRO_LEF "${SYNTH_MACRO_LEF}"
        DOOM_CPU_DESIGN "${SYNTH_DESIGN}"
        DOOM_CPU_CONFIG "${SYNTH_CONFIG}"
        DOOM_CPU_PLATFORM "${SYNTH_PLATFORM}"
        DOOM_CPU_TOP "${${target}_TOP}"
        DOOM_CPU_MAPPED_NETLIST "${${target}_NETLIST}"
        DOOM_CPU_SYNTHESIS_STATS "${${target}_STATS}"
        DOOM_CPU_OPENROAD_LINK_REPORT "${report}"
    )
endfunction()
