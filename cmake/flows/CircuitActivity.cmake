# Optional media targets consume the routed target's public artifacts.
block()
    set(physical risc-doom-core-nangate45)
    get_target_property(bundle ${physical} DOOM_CPU_VIEWER_BUNDLE)
    get_target_property(provenance ${physical} DOOM_CPU_PHYSICAL_PROVENANCE)
    get_target_property(netlist ${physical}-synth DOOM_CPU_MAPPED_NETLIST)
    set(src "${PROJECT_SOURCE_DIR}/tools/activity")
    set(out "${PROJECT_BINARY_DIR}/targets/core-activity")
    set(harness "${PROJECT_SOURCE_DIR}/tests/rtl/risc_doom/core/core_test.cpp")
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(yosys_bin "${INSTALL_DIR}/bin/yosys")
    ExternalProject_Get_Property(verilator INSTALL_DIR)
    set(verilator_bin "${INSTALL_DIR}/bin/verilator")
    # Every viewer script; the film pages, the player and the offline compilers
    # run them (tools/viewer/modules.js).
    file(GLOB_RECURSE viewer_scripts CONFIGURE_DEPENDS "${PROJECT_SOURCE_DIR}/tools/viewer/*.js"
        "${PROJECT_SOURCE_DIR}/tools/viewer/*.cjs")
    # The capture harness is the core program regression; build it with the
    # same configuration switches the core simulator uses for this design.
    get_target_property(core_design ${physical}-synth DOOM_CPU_DESIGN)
    get_target_property(core_config ${physical}-synth DOOM_CPU_CONFIG)
    if(NOT core_design OR NOT core_config)
        set(core_design risc_doom_core)
        set(core_config default)
    endif()
    doom_cpu_resolve_design("${core_design}" "${core_config}" core)
    set(capture_defines)
    get_property(knobs GLOBAL PROPERTY DOOM_CPU_CORE_MICROARCH)
    foreach(knob IN LISTS knobs)
        get_property(macro GLOBAL PROPERTY "DOOM_CPU_CORE_MICROARCH.${knob}.DEFINE")
        foreach(define IN LISTS core_DEFINES)
            if(define MATCHES "^${macro}=([0-9]+)$")
                string(TOUPPER "${knob}" test_knob)
                list(APPEND capture_defines --define "TEST_UARCH_${test_knob}=${CMAKE_MATCH_1}")
            endif()
        endforeach()
    endforeach()
    foreach(feature IN ITEMS MULDIV DFIX DSPOT DLBUX)
        set(enabled 0)
        if("RISC_DOOM_ENABLE_${feature}" IN_LIST core_DEFINES)
            set(enabled 1)
        endif()
        list(APPEND capture_defines --define "TEST_${feature}=${enabled}")
    endforeach()
    function(add_activity_capture directory driver)
        cmake_parse_arguments(CAPTURE "" "" "INPUTS;ARGS" ${ARGN})
        add_custom_command(OUTPUT "${directory}/capture.vcd" "${directory}/capture-source.json" "${directory}/capture.log"
            COMMAND "${Python3_EXECUTABLE}" "${src}/capture.py" ${capture_defines} "${bundle}" "${provenance}"
                "${netlist}" "${DOOM_CPU_NANGATE45_LIBERTY}" "${driver}" "${directory}"
                "${yosys_bin}" "${verilator_bin}" ${CAPTURE_ARGS}
            DEPENDS ${physical} verilator "${bundle}" "${provenance}" "${netlist}" "${driver}"
                "${DOOM_CPU_NANGATE45_LIBERTY}" "${yosys_bin}" "${verilator_bin}" "${src}/capture.py"
                ${CAPTURE_INPUTS} VERBATIM)
    endfunction()
    add_activity_capture("${out}" "${harness}")
    add_custom_command(OUTPUT "${out}/program.html"
        COMMAND node "${src}/compose.mjs" "${bundle}" "${out}/capture.vcd" "${src}/program.json"
            "${out}/program.html" "${out}/capture-source.json"
        DEPENDS "${out}/capture.vcd" "${out}/capture-source.json" "${bundle}" "${src}/program.json"
            "${src}/compose.mjs" "${src}/trace.mjs" "${src}/player.html" "${src}/player.js" ${viewer_scripts} VERBATIM)
    add_custom_target(core-activity DEPENDS "${out}/program.html")
    add_custom_command(OUTPUT "${out}/program.mp4"
        COMMAND node "${src}/export.mjs" "${out}/program.html" "${out}/program.mp4"
        DEPENDS "${out}/program.html" "${src}/export.mjs" VERBATIM)
    add_custom_target(core-activity-clip DEPENDS "${out}/program.mp4")

    # Die films: every JSON shot in tools/film/shots/ becomes `film-<shot>` (a
    # self-contained HTML page with the director) and `film-<shot>-video` (MP4).
    # A shot's `trace` window (or the one in defaults.json) selects the baked ticks; shots that share a window
    # share one bake.
    set(film_src "${PROJECT_SOURCE_DIR}/tools/film")
    set(film_root "${PROJECT_BINARY_DIR}/targets/film")
    set(film_scripts "${film_src}/build.mjs" "${film_src}/defaults.json" ${viewer_scripts})
    file(GLOB shots CONFIGURE_DEPENDS "${film_src}/shots/*.json")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${film_src}/defaults.json" ${shots})
    file(READ "${film_src}/defaults.json" defaults_json)
    string(JSON default_from ERROR_VARIABLE defaults_error GET "${defaults_json}" trace from)
    string(JSON default_to ERROR_VARIABLE defaults_error GET "${defaults_json}" trace to)
    set(windows)
    foreach(shot_file IN LISTS shots)
        get_filename_component(shot "${shot_file}" NAME_WE)
        file(READ "${shot_file}" shot_json)
        foreach(bound IN ITEMS from to)
            string(JSON ${bound} ERROR_VARIABLE missing GET "${shot_json}" trace ${bound})
            if(missing)
                set(${bound} "${default_${bound}}")
            endif()
        endforeach()
        if(NOT from MATCHES "^[0-9]+$" OR NOT to MATCHES "^[0-9]+$")
            add_custom_target(film-${shot}
                COMMAND "${CMAKE_COMMAND}" -E echo "Invalid film trace window in ${shot_file} or defaults.json"
                COMMAND "${CMAKE_COMMAND}" -E false VERBATIM)
            add_custom_target(film-${shot}-video DEPENDS film-${shot})
            continue()
        endif()
        set(activity "${film_root}/activity-${from}-${to}.json")
        if(NOT "${activity}" IN_LIST windows)
            list(APPEND windows "${activity}")
            add_custom_command(OUTPUT "${activity}"
                COMMAND "${CMAKE_COMMAND}" -E make_directory "${film_root}"
                COMMAND node "${film_src}/bake.mjs" "${bundle}" "${out}/capture.vcd" "${activity}" ${from} ${to}
                    TOP.risc_doom_core "${out}/capture-source.json"
                DEPENDS "${out}/capture-source.json" "${src}/trace.mjs" "${out}/capture.vcd" "${bundle}" "${film_src}/bake.mjs" "${film_src}/stages.mjs"
                    ${viewer_scripts} VERBATIM)
        endif()
        add_custom_command(OUTPUT "${film_root}/${shot}.html"
            COMMAND node "${film_src}/build.mjs" "${bundle}" "${activity}" "${shot_file}" "${film_root}/${shot}.html"
            DEPENDS "${activity}" "${bundle}" "${shot_file}" ${film_scripts} VERBATIM)
        add_custom_target(film-${shot} DEPENDS "${film_root}/${shot}.html")
        add_custom_command(OUTPUT "${film_root}/${shot}.mp4"
            COMMAND "${CMAKE_COMMAND}" -E env CHROME_GPU=1
                node "${src}/export.mjs" "${film_root}/${shot}.html" "${film_root}/${shot}.mp4"
            DEPENDS "${film_root}/${shot}.html" "${src}/export.mjs" VERBATIM)
        add_custom_target(film-${shot}-video DEPENDS "${film_root}/${shot}.mp4")
    endforeach()
    # Original names for the flagship shot.
    add_custom_target(die-film DEPENDS film-silicon)
    add_custom_target(die-film-video DEPENDS film-silicon-video)
endblock()
