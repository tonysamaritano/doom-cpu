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
    add_custom_command(OUTPUT "${out}/capture.vcd" "${out}/capture-source.json"
        COMMAND "${Python3_EXECUTABLE}" "${src}/capture.py" "${bundle}" "${provenance}"
            "${netlist}" "${DOOM_CPU_NANGATE45_LIBERTY}" "${harness}" "${out}" "${yosys_bin}" "${verilator_bin}"
        DEPENDS ${physical} verilator "${bundle}" "${provenance}" "${netlist}" "${harness}"
            "${DOOM_CPU_NANGATE45_LIBERTY}" "${yosys_bin}" "${verilator_bin}" "${src}/capture.py" VERBATIM)
    add_custom_command(OUTPUT "${out}/program.html"
        COMMAND node "${src}/compose.mjs" "${bundle}" "${out}/capture.vcd" "${src}/program.json"
            "${out}/program.html" "${out}/capture-source.json"
        DEPENDS "${out}/capture.vcd" "${out}/capture-source.json" "${bundle}" "${src}/program.json"
            "${src}/compose.mjs" "${src}/inputs.mjs" "${src}/trace.mjs" "${src}/player.html" "${src}/player.js"
            "${PROJECT_SOURCE_DIR}/tools/html/layout.js" "${PROJECT_SOURCE_DIR}/tools/html/activity-time.js" VERBATIM)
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
    set(film_scripts "${film_src}/build.mjs" "${src}/inputs.mjs" "${film_src}/shot.js" "${film_src}/nangate45.js" "${film_src}/defaults.json" "${film_src}/scene.js" "${film_src}/film.js"
        "${PROJECT_SOURCE_DIR}/tools/html/layout.js" "${PROJECT_SOURCE_DIR}/tools/html/vendor/three.min.js")
    file(GLOB shots CONFIGURE_DEPENDS "${film_src}/shots/*.json")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${film_src}/defaults.json" ${shots})
    file(READ "${film_src}/defaults.json" defaults_json)
    string(JSON default_from GET "${defaults_json}" trace from)
    string(JSON default_to GET "${defaults_json}" trace to)
    set(windows)
    foreach(shot_file IN LISTS shots)
        get_filename_component(shot "${shot_file}" NAME_WE)
        file(READ "${shot_file}" shot_json)
        foreach(bound IN ITEMS from to)
            string(JSON ${bound} ERROR_VARIABLE missing GET "${shot_json}" trace ${bound})
            if(missing)
                set(${bound} "${default_${bound}}")
            endif()
            if(NOT "${${bound}}" MATCHES "^[0-9]+$")
                message(FATAL_ERROR "Invalid trace.${bound} in ${shot_file}")
            endif()
        endforeach()
        set(activity "${film_root}/activity-${from}-${to}.json")
        if(NOT "${from}-${to}" IN_LIST windows)
            list(APPEND windows "${from}-${to}")
            add_custom_command(OUTPUT "${activity}"
                COMMAND "${CMAKE_COMMAND}" -E make_directory "${film_root}"
                COMMAND node "${film_src}/bake.mjs" "${bundle}" "${out}/capture.vcd" "${activity}" ${from} ${to}
                    TOP.risc_doom_core "${out}/capture-source.json"
                DEPENDS "${out}/capture-source.json" "${src}/inputs.mjs" "${src}/trace.mjs" "${out}/capture.vcd" "${bundle}" "${film_src}/bake.mjs" "${film_src}/stages.mjs"
                    "${PROJECT_SOURCE_DIR}/tools/html/layout.js" VERBATIM)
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
