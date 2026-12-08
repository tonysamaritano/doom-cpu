include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/OpenRoadHandoff.cmake")

set_property(GLOBAL APPEND PROPERTY JOB_POOLS doom_cpu_routing=1)

function(doom_cpu_add_physical target)
    cmake_parse_arguments(PARSE_ARGV 1 PHYSICAL "" "SYNTHESIS;SETTINGS" "")
    if(DEFINED PHYSICAL_UNPARSED_ARGUMENTS OR DEFINED PHYSICAL_KEYWORDS_MISSING_VALUES
        OR NOT TARGET "${PHYSICAL_SYNTHESIS}" OR NOT EXISTS "${PHYSICAL_SETTINGS}")
        message(FATAL_ERROR "Invalid physical design declaration for '${target}'")
    endif()
    foreach(field IN ITEMS DESIGN CONFIG PLATFORM TOP MAPPED_NETLIST OPENROAD_LINK_REPORT)
        get_property(${field} TARGET "${PHYSICAL_SYNTHESIS}" PROPERTY "DOOM_CPU_${field}")
        if("${${field}}" STREQUAL "")
            message(FATAL_ERROR "Synthesis target '${PHYSICAL_SYNTHESIS}' is missing ${field}")
        endif()
    endforeach()

    set(scripts "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/openroad")
    set(platform_settings "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/../platforms/${PLATFORM}/physical.tcl")
    string(TOUPPER "${PLATFORM}" platform_prefix)
    set(liberty "${DOOM_CPU_${platform_prefix}_LIBERTY}")
    get_property(macro_lib TARGET "${PHYSICAL_SYNTHESIS}" PROPERTY DOOM_CPU_MACRO_LIBERTY)
    get_property(macro_lef TARGET "${PHYSICAL_SYNTHESIS}" PROPERTY DOOM_CPU_MACRO_LEF)
    include("${PHYSICAL_SETTINGS}")
    set(lefs ${DOOM_CPU_${platform_prefix}_LEFS} ${macro_lef})
    if("${liberty}" STREQUAL "" OR "${lefs}" STREQUAL "" OR NOT EXISTS "${platform_settings}")
        message(FATAL_ERROR "No physical design settings for platform '${PLATFORM}'")
    endif()

    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    doom_cpu_openroad_runner_args(runner_args)
    doom_cpu_openroad_runner_files(runner_dependencies)
    if(DOOM_CPU_OPENROAD_EXECUTABLE)
        list(APPEND runner_dependencies "${DOOM_CPU_OPENROAD_EXECUTABLE}")
    endif()
    set(output_dir "${PROJECT_BINARY_DIR}/targets/${target}")
    set(work_dir "${output_dir}/work")
    if(fixture_source)
        set(fixture_netlist fixture.v)
        set(stage_fixture COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${fixture_source}" "${work_dir}/fixture.v")
    endif()
    if(macro_lib)
        set(stage_macro COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${macro_lib}" "${work_dir}/macro.lib")
    endif()
    set(viewer_dir "${work_dir}/viewer")
    set(route_log "${output_dir}/openroad-route.log")
    set(verify_log "${output_dir}/openroad-verify.log")
    set(viewer_zip "${output_dir}/${target}-viewer.zip")
    set(provenance "${output_dir}/physical-provenance.txt")

    set(layout_lefs "")
    set(viewer_files "${TOP}.def")
    set(viewer_lefs "")
    set(stage_lefs "")
    foreach(lef IN LISTS lefs)
        cmake_path(GET lef FILENAME filename)
        string(APPEND layout_lefs " {viewer/${filename}}")
        list(APPEND viewer_files "${filename}")
        list(APPEND viewer_lefs "${viewer_dir}/${filename}")
        list(APPEND stage_lefs COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${lef}" "${viewer_dir}/${filename}")
    endforeach()
    set(inputs "${PROJECT_BINARY_DIR}/CMakeFiles/physical/${target}/inputs.tcl")
    configure_file("${scripts}/physical-inputs.tcl.in" "${inputs}" @ONLY)

    set(route_stamp "${work_dir}/routed.stamp")
    add_custom_command(
        OUTPUT "${route_stamp}"
        BYPRODUCTS "${viewer_dir}/${TOP}.def" ${viewer_lefs} "${work_dir}/layout.odb" "${work_dir}/drc.rpt"
            "${work_dir}/platform.tcl" "${work_dir}/inputs.tcl" "${route_log}"
        COMMAND "${CMAKE_COMMAND}" -E make_directory "${viewer_dir}"
        COMMAND "${CMAKE_COMMAND}" -E rm -f "${route_stamp}"
        ${stage_lefs}
        ${stage_macro}
        ${stage_fixture}
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${liberty}" "${work_dir}/library.lib"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${MAPPED_NETLIST}" "${work_dir}/mapped.v"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${constraints}" "${work_dir}/constraints.sdc"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${platform_settings}" "${work_dir}/platform.tcl"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${scripts}/route.tcl" "${work_dir}/route.tcl"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${inputs}" "${work_dir}/inputs.tcl"
        COMMAND "${Python3_EXECUTABLE}" -B "${scripts}/run.py" ${runner_args}
            --work-dir "${work_dir}" --script "${work_dir}/route.tcl" --threads 2 --log "${route_log}"
        COMMAND "${CMAKE_COMMAND}" -E touch "${route_stamp}"
        DEPENDS "${PHYSICAL_SYNTHESIS}" "${MAPPED_NETLIST}" "${OPENROAD_LINK_REPORT}"
            "${liberty}" ${macro_lib} ${lefs} ${fixture_source} "${PHYSICAL_SETTINGS}" "${constraints}" "${platform_settings}"
            "${inputs}" "${scripts}/route.tcl" ${runner_dependencies}
        JOB_POOL doom_cpu_routing
        COMMENT "Placing and routing ${target} in OpenROAD"
        VERBATIM
    )

    set(provenance_inputs "${MAPPED_NETLIST}" "${liberty}" ${macro_lib} ${lefs} ${fixture_source} "${PHYSICAL_SETTINGS}" "${constraints}"
        "${platform_settings}" "${scripts}/route.tcl" "${scripts}/verify-route.tcl" "${inputs}"
        "${output_dir}/${TOP}.def" "${output_dir}/${TOP}.odb" "${output_dir}/drc.rpt")
    set(package_stamp "${work_dir}/packaged.stamp")
    add_custom_command(
        OUTPUT "${package_stamp}" "${viewer_zip}" "${output_dir}/${TOP}.def" "${output_dir}/${TOP}.odb" "${output_dir}/drc.rpt"
            "${verify_log}" "${provenance}"
        # A failed attempt may recreate every other output while leaving the old ZIP in place.
        COMMAND "${CMAKE_COMMAND}" -E rm -f "${package_stamp}"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${scripts}/verify-route.tcl" "${work_dir}/verify-route.tcl"
        COMMAND "${Python3_EXECUTABLE}" -B "${scripts}/run.py" ${runner_args}
            --work-dir "${work_dir}" --script "${work_dir}/verify-route.tcl" --threads 2 --log "${verify_log}"
        COMMAND "${CMAKE_COMMAND}" -E chdir "${viewer_dir}" "${CMAKE_COMMAND}" -E tar cf "${viewer_zip}.tmp"
            --format=zip -- ${viewer_files}
        COMMAND "${CMAKE_COMMAND}" -E copy "${viewer_dir}/${TOP}.def" "${output_dir}/${TOP}.def"
        COMMAND "${CMAKE_COMMAND}" -E copy "${work_dir}/layout.odb" "${output_dir}/${TOP}.odb"
        COMMAND "${CMAKE_COMMAND}" -E copy "${work_dir}/drc.rpt" "${output_dir}/drc.rpt"
        COMMAND "${CMAKE_COMMAND}" "-DREPORT=${provenance}" "-DROUTE_LOG=${route_log}"
            "-DDESIGN=${DESIGN}" "-DCONFIG=${CONFIG}" "-DPLATFORM=${PLATFORM}" "-DINPUTS=${provenance_inputs}"
            -P "${scripts}/Provenance.cmake"
        COMMAND "${CMAKE_COMMAND}" -E rename "${viewer_zip}.tmp" "${viewer_zip}"
        COMMAND "${CMAKE_COMMAND}" -E touch "${package_stamp}"
        DEPENDS "${route_stamp}" "${scripts}/verify-route.tcl" "${scripts}/Provenance.cmake" ${runner_dependencies}
        JOB_POOL doom_cpu_routing
        COMMENT "Reopening and verifying the ${target} DEF and packaging matching LEFs"
        VERBATIM
    )
    if(extraction_rules)
        set(timing_log "${output_dir}/timing.log")
        set(timing_spef "${work_dir}/design.spef")
        set(timing_receipt "${output_dir}/timing-receipt.json")
        set(timing_stamp "${work_dir}/timing.stamp")
        set(timing_script "${scripts}/core-characterization.tcl")
        set(closure_script "${scripts}/timing-closure.tcl")
        add_custom_command(
            OUTPUT "${timing_stamp}" "${timing_log}" "${timing_spef}" "${timing_receipt}"
            BYPRODUCTS "${work_dir}/rcx_patterns.rules" "${work_dir}/timing.tcl"
            COMMAND "${CMAKE_COMMAND}" -E rm -f "${timing_stamp}"
            COMMAND "${Python3_EXECUTABLE}" -B "${scripts}/timing.py" ${runner_args}
                --target "${target}" --top "${TOP}" --output-dir "${output_dir}"
                --liberty "${liberty}" --macro-liberty "${macro_lib}" --constraints "${constraints}"
                --rcx-rules "${extraction_rules}" --script "${timing_script}" --checks "${closure_script}"
            COMMAND "${CMAKE_COMMAND}" -E touch "${timing_stamp}"
            DEPENDS "${package_stamp}" "${provenance}" "${output_dir}/${TOP}.def" "${output_dir}/${TOP}.odb"
                "${output_dir}/drc.rpt" "${verify_log}" "${liberty}" "${macro_lib}" "${constraints}"
                "${extraction_rules}" "${timing_script}" "${closure_script}" "${scripts}/timing.py" ${runner_dependencies}
            JOB_POOL doom_cpu_routing
            COMMENT "Extracting routed core and SRAM interface timing for ${target}"
            VERBATIM)
    endif()
    add_custom_target("${target}" DEPENDS "${package_stamp}" ${timing_stamp})
    set_target_properties("${target}" PROPERTIES
        DOOM_CPU_VIEWER_BUNDLE "${viewer_zip}" DOOM_CPU_PHYSICAL_PROVENANCE "${provenance}")
endfunction()
