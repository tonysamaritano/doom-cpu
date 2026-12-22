include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/Synthesis.cmake")

set(DOOM_CPU_OPENROAD_EXECUTABLE
    ""
    CACHE FILEPATH
    "Use this native OpenROAD executable instead of the cached LibreLane image"
)

function(doom_cpu_openroad_runner_files output)
    set(scripts "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/openroad")
    set(${output}
        "${scripts}/run.py"
        "${scripts}/runner.py"
        "${scripts}/container/Dockerfile"
        "${scripts}/container/group"
        PARENT_SCOPE
    )
endfunction()

function(doom_cpu_openroad_runner_args output)
    set(args "")
    if(DOOM_CPU_OPENROAD_EXECUTABLE)
        set(args --openroad "${DOOM_CPU_OPENROAD_EXECUTABLE}")
    endif()
    set(${output} "${args}" PARENT_SCOPE)
endfunction()

function(doom_cpu_add_synthesis target)
    cmake_parse_arguments(
        PARSE_ARGV 1
        SYNTH
        ""
        "DESIGN;CONFIG;PLATFORM;MACRO_LIBERTY;MACRO_LEF;MEMORY_MAP"
        ""
    )
    set(arguments ${ARGN})
    doom_cpu_design_memory_macros("${SYNTH_DESIGN}" "${SYNTH_CONFIG}" macros)
    # Each memory macro the design declares binds to one platform RAM; a design
    # may use several (for example data SRAM and texel colormap banks).
    if(macros AND NOT SYNTH_MEMORY_MAP)
        set(SYNTH_MACRO_LIBERTY "")
        set(SYNTH_MACRO_LEF "")
        set(maps "")
        foreach(macro IN LISTS macros)
            set(key "DOOM_CPU_PLATFORM.${SYNTH_PLATFORM}.MEMORY_MACRO.${macro}")
            foreach(field IN ITEMS MAP LIBERTY LEF)
                get_property(binding_${field} GLOBAL PROPERTY "${key}.${field}")
            endforeach()
            if(NOT binding_MAP)
                message(
                    FATAL_ERROR
                    "Platform '${SYNTH_PLATFORM}' has no binding for memory macro '${macro}' in '${target}'"
                )
            endif()
            list(APPEND SYNTH_MACRO_LIBERTY "${binding_LIBERTY}")
            list(APPEND SYNTH_MACRO_LEF "${binding_LEF}")
            list(APPEND maps "${binding_MAP}")
        endforeach()
        list(REMOVE_DUPLICATES SYNTH_MACRO_LIBERTY)
        list(REMOVE_DUPLICATES SYNTH_MACRO_LEF)
        list(
            APPEND arguments
            MACRO_LIBERTY
            ${SYNTH_MACRO_LIBERTY}
            MACRO_LEF
            ${SYNTH_MACRO_LEF}
            MEMORY_MAP
            ${maps}
        )
    endif()
    doom_cpu_design_pad_cells("${SYNTH_DESIGN}" "${SYNTH_CONFIG}" pad_blocks)
    list(LENGTH pad_blocks pad_count)
    set(pad_liberty "")
    set(pad_lef "")
    if(pad_count GREATER 1)
        message(
            FATAL_ERROR
            "Mapped synthesis of '${target}' supports one pad cell block, found: ${pad_blocks}"
        )
    elseif(pad_count EQUAL 1)
        set(key "DOOM_CPU_PLATFORM.${SYNTH_PLATFORM}.PAD_CELLS.${pad_blocks}")
        foreach(field IN ITEMS MAP LIBERTY LEF)
            get_property(pad_${field} GLOBAL PROPERTY "${key}.${field}")
        endforeach()
        if(NOT pad_MAP)
            message(
                FATAL_ERROR
                "Platform '${SYNTH_PLATFORM}' has no binding for pad cells '${pad_blocks}' in '${target}'"
            )
        endif()
        set(pad_liberty "${pad_LIBERTY}")
        set(pad_lef "${pad_LEF}")
        list(APPEND arguments PAD_LIBERTY "${pad_LIBERTY}" PAD_MAP "${pad_MAP}")
    endif()
    doom_cpu_add_mapped_netlist("${target}" ${arguments})
    string(TOUPPER "${SYNTH_PLATFORM}" platform)
    set(liberty "${DOOM_CPU_${platform}_LIBERTY}")
    set(lefs ${DOOM_CPU_${platform}_LEFS} ${SYNTH_MACRO_LEF} ${pad_lef})
    if(NOT liberty OR NOT lefs)
        message(FATAL_ERROR "Platform '${SYNTH_PLATFORM}' must provide Liberty and ordered LEFs")
    endif()

    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    set(scripts "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/openroad")
    set(report "${${target}_OUTPUT_DIR}/openroad-link.log")
    doom_cpu_openroad_runner_args(runner_args)
    doom_cpu_openroad_runner_files(runner_files)
    add_custom_command(
        OUTPUT "${report}"
        COMMAND
            "${Python3_EXECUTABLE}" -B "${scripts}/link.py" --top "${${target}_TOP}" --netlist
            "${${target}_NETLIST}" --liberty "${liberty}" ${SYNTH_MACRO_LIBERTY} ${pad_liberty}
            --lefs ${lefs} --log "${report}" ${runner_args}
        DEPENDS
            "${${target}_NETLIST}"
            "${liberty}"
            ${SYNTH_MACRO_LIBERTY}
            ${pad_liberty}
            ${lefs}
            ${DOOM_CPU_OPENROAD_EXECUTABLE}
            "${scripts}/link.py"
            "${scripts}/link.tcl"
            ${runner_files}
        COMMENT "Checking the mapped ${target} netlist in OpenROAD"
        VERBATIM
    )
    add_custom_target("${target}" DEPENDS "${report}")
    set_target_properties(
        "${target}"
        PROPERTIES
            DOOM_CPU_MACRO_LIBERTY "${SYNTH_MACRO_LIBERTY}"
            DOOM_CPU_MACRO_LEF "${SYNTH_MACRO_LEF}"
            DOOM_CPU_PAD_LIBERTY "${pad_liberty}"
            DOOM_CPU_PAD_LEF "${pad_lef}"
            DOOM_CPU_DESIGN "${SYNTH_DESIGN}"
            DOOM_CPU_CONFIG "${SYNTH_CONFIG}"
            DOOM_CPU_PLATFORM "${SYNTH_PLATFORM}"
            DOOM_CPU_TOP "${${target}_TOP}"
            DOOM_CPU_MAPPED_NETLIST "${${target}_NETLIST}"
            DOOM_CPU_SYNTHESIS_STATS "${${target}_STATS}"
            DOOM_CPU_OPENROAD_LINK_REPORT "${report}"
    )
endfunction()
