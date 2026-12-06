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
            "${src}/compose.mjs" "${src}/trace.mjs" "${src}/player.html" "${src}/player.js"
            "${PROJECT_SOURCE_DIR}/tools/html/layout.js" "${PROJECT_SOURCE_DIR}/tools/html/activity-time.js" VERBATIM)
    add_custom_target(core-activity DEPENDS "${out}/program.html")
    add_custom_command(OUTPUT "${out}/program.mp4"
        COMMAND node "${src}/export.mjs" "${out}/program.html" "${out}/program.mp4"
        DEPENDS "${out}/program.html" "${src}/export.mjs" VERBATIM)
    add_custom_target(core-activity-clip DEPENDS "${out}/program.mp4")

    # The die film animates every routed net in the 3D viewer scene.
    set(film_src "${PROJECT_SOURCE_DIR}/tools/film")
    set(film "${PROJECT_BINARY_DIR}/targets/die-film")
    set(viewer_sources "${PROJECT_SOURCE_DIR}/tools/html/index.html" "${PROJECT_SOURCE_DIR}/tools/html/layout.js"
        "${PROJECT_SOURCE_DIR}/tools/html/viewer.js" "${PROJECT_SOURCE_DIR}/tools/html/effects.js"
        "${PROJECT_SOURCE_DIR}/tools/html/io-labels.js" "${PROJECT_SOURCE_DIR}/tools/html/activity-overlay.js")
    add_custom_command(OUTPUT "${film}/activity.json"
        COMMAND "${CMAKE_COMMAND}" -E make_directory "${film}"
        COMMAND node "${film_src}/bake.mjs" "${bundle}" "${out}/capture.vcd" "${film}/activity.json" 0 600
        DEPENDS "${out}/capture.vcd" "${bundle}" "${film_src}/bake.mjs" "${PROJECT_SOURCE_DIR}/tools/html/layout.js" VERBATIM)
    add_custom_command(OUTPUT "${film}/silicon.html"
        COMMAND node "${film_src}/build.mjs" "${bundle}" "${film}/activity.json" "${film_src}/silicon.json" "${film}/silicon.html"
        DEPENDS "${film}/activity.json" "${bundle}" "${film_src}/build.mjs" "${film_src}/film.js"
            "${film_src}/silicon.json" ${viewer_sources} VERBATIM)
    add_custom_target(die-film DEPENDS "${film}/silicon.html")
    add_custom_command(OUTPUT "${film}/silicon.mp4"
        COMMAND "${CMAKE_COMMAND}" -E env CHROME_GPU=1 node "${src}/export.mjs" "${film}/silicon.html" "${film}/silicon.mp4"
        DEPENDS "${film}/silicon.html" "${src}/export.mjs" VERBATIM)
    add_custom_target(die-film-video DEPENDS "${film}/silicon.mp4")
endblock()
