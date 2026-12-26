# Optional media targets consume the routed target's public artifacts.
block()
    set(physical risc-doom-core-nangate45)
    get_target_property(bundle ${physical} DOOM_CPU_VIEWER_BUNDLE)
    set(src "${PROJECT_SOURCE_DIR}/tools/activity")
    set(film_src "${PROJECT_SOURCE_DIR}/tools/film")
    set(out "${PROJECT_BINARY_DIR}/targets/core-activity")
    set(harness "${PROJECT_SOURCE_DIR}/tests/rtl/risc_doom/core/core_test.cpp")
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(yosys_bin "${INSTALL_DIR}/bin/yosys")
    ExternalProject_Get_Property(verilator INSTALL_DIR)
    set(verilator_bin "${INSTALL_DIR}/bin/verilator")
    # Every viewer script; the film pages, the player and the offline compilers
    # run them (tools/viewer/modules.js).
    file(
        GLOB_RECURSE viewer_scripts
        CONFIGURE_DEPENDS
        "${PROJECT_SOURCE_DIR}/tools/viewer/*.js"
        "${PROJECT_SOURCE_DIR}/tools/viewer/*.cjs"
    )
    # Physical-only decoration consumes the verified bundle without changing its route.
    set(DOOM_CPU_LAYOUT_PYTHON
        "python3"
        CACHE STRING
        "Python with KLayout for signed layout export"
    )
    set(signed_dir "${PROJECT_BINARY_DIR}/targets/${cache_target}-signed")
    set(DOOM_CPU_SIGNATURE_SVG
        "${PROJECT_SOURCE_DIR}/assets/logos/risc-heavy-v2.svg"
        CACHE FILEPATH
        "Single-path SVG for the signed instruction-cache layout"
    )
    get_target_property(routed_bundle ${cache_target} DOOM_CPU_VIEWER_BUNDLE)
    add_custom_command(
        OUTPUT
            "${signed_dir}/signed-viewer.zip"
            "${signed_dir}/risc_doom_core.def"
            "${signed_dir}/signature.gds"
        COMMAND
            "${DOOM_CPU_LAYOUT_PYTHON}" -B "${PROJECT_SOURCE_DIR}/tools/layout/sign_die.py"
            "${routed_bundle}" "${signed_dir}" "${DOOM_CPU_SIGNATURE_SVG}"
        DEPENDS
            "${routed_bundle}"
            "${DOOM_CPU_SIGNATURE_SVG}"
            "${PROJECT_SOURCE_DIR}/tools/layout/sign_die.py"
            "${PROJECT_SOURCE_DIR}/tools/layout/silicon_art.py"
        VERBATIM
    )
    add_custom_target(${cache_target}-signed DEPENDS "${signed_dir}/signed-viewer.zip")
    add_dependencies(${cache_target}-signed ${cache_target})

    add_custom_target(doom-video-layouts DEPENDS rd32imd-tp1-chip-nangate45)
    foreach(config IN LISTS video_comparison_chips)
        add_dependencies(doom-video-layouts ${config}-nangate45)
    endforeach()

    get_target_property(chip_bundle rd32imd-tp1-chip-nangate45 DOOM_CPU_VIEWER_BUNDLE)
    cmake_path(GET chip_bundle PARENT_PATH chip_output)
    add_custom_command(
        OUTPUT "${chip_output}/viewer-anchors.json"
        COMMAND
            node "${PROJECT_SOURCE_DIR}/tools/viewer/anchors.mjs" "${chip_bundle}"
            "${chip_output}/viewer-anchors.json"
        DEPENDS "${chip_bundle}" "${PROJECT_SOURCE_DIR}/tools/viewer/anchors.mjs" ${viewer_scripts}
        VERBATIM
    )
    add_custom_target(rd32imd-tp1-chip-anchors DEPENDS "${chip_output}/viewer-anchors.json")
    add_dependencies(doom-video-layouts rd32imd-tp1-chip-anchors)

    # The capture harness is the core program regression; build it with the
    # same configuration switches the core simulator uses for this design.
    get_target_property(core_design ${physical}-synth DOOM_CPU_DESIGN)
    get_target_property(core_config ${physical}-synth DOOM_CPU_CONFIG)
    doom_cpu_resolve_design("${core_design}" "${core_config}" core)
    doom_cpu_core_test_defines("${core_DEFINES}" test_microarch test_extensions)
    set(capture_defines)
    foreach(define IN LISTS test_microarch test_extensions)
        list(APPEND capture_defines --define "${define}")
    endforeach()
    function(add_activity_capture physical directory driver)
        cmake_parse_arguments(CAPTURE "" "" "INPUTS;ARGS" ${ARGN})
        get_target_property(bundle ${physical} DOOM_CPU_VIEWER_BUNDLE)
        get_target_property(provenance ${physical} DOOM_CPU_PHYSICAL_PROVENANCE)
        get_target_property(netlist ${physical}-synth DOOM_CPU_MAPPED_NETLIST)
        add_custom_command(
            OUTPUT
                "${directory}/capture.vcd"
                "${directory}/capture-source.json"
                "${directory}/capture.log"
            COMMAND
                "${Python3_EXECUTABLE}" "${src}/capture.py" ${CAPTURE_ARGS} "${bundle}"
                "${provenance}" "${netlist}" "${DOOM_CPU_NANGATE45_LIBERTY}" "${driver}"
                "${directory}" "${yosys_bin}" "${verilator_bin}"
            DEPENDS
                ${physical}
                verilator
                "${bundle}"
                "${provenance}"
                "${netlist}"
                "${driver}"
                "${DOOM_CPU_NANGATE45_LIBERTY}"
                "${yosys_bin}"
                "${verilator_bin}"
                "${src}/capture.py"
                ${CAPTURE_INPUTS}
            VERBATIM
        )
    endfunction()
    add_activity_capture("${physical}" "${out}" "${harness}" ARGS ${capture_defines})

    # Each packaged chip runs the same SRAM/UART program. The separate TP1
    # column target exercises the additional accelerator using its own ROM.
    function(
        add_chip_activity
        target
        chip_physical
        driver
        last_tick
        test_kind
    )
        set(chip_out "${PROJECT_BINARY_DIR}/targets/${target}")
        get_target_property(chip_bundle ${chip_physical} DOOM_CPU_VIEWER_BUNDLE)
        get_target_property(chip_pad_lib ${chip_physical}-synth DOOM_CPU_PAD_LIBERTY)
        get_target_property(chip_macro_libs ${chip_physical}-synth DOOM_CPU_MACRO_LIBERTY)
        set(chip_wrapper "${src}/chip_capture_top.v")
        set(chip_models)
        set(chip_model_args)
        foreach(macro_lib IN LISTS chip_macro_libs)
            cmake_path(GET macro_lib STEM macro)
            set(model "${PROJECT_SOURCE_DIR}/cmake/platforms/nangate45/${macro}-sim.v")
            list(APPEND chip_models "${model}")
            list(APPEND chip_model_args --model-liberty "${macro_lib}" --model "${model}")
        endforeach()
        add_activity_capture(
            "${chip_physical}"
            "${chip_out}"
            "${src}/${driver}"
            INPUTS "${chip_pad_lib}" ${chip_macro_libs} "${chip_wrapper}" ${chip_models}
            ARGS --cell-liberty "${chip_pad_lib}" ${chip_model_args} --wrapper "${chip_wrapper}"
        )
        set(chip_scope TOP.chip_capture_top.risc_doom_chip)
        set(chip_activity "${chip_out}/activity.json")
        set(chip_verified "${chip_out}/trace-verified.stamp")
        set(chip_trace_test "${PROJECT_SOURCE_DIR}/tests/viewer/chip-trace.mjs")
        add_custom_command(
            OUTPUT "${chip_activity}" "${chip_verified}"
            COMMAND
                node "${film_src}/bake.mjs" "${chip_bundle}" "${chip_out}/capture.vcd"
                "${chip_activity}" 0 "${last_tick}" "${chip_scope}"
                "${chip_out}/capture-source.json"
            COMMAND
                node "${chip_trace_test}" "${chip_bundle}" "${chip_out}/capture.vcd"
                "${chip_activity}" "${chip_scope}" "${test_kind}"
            COMMAND "${CMAKE_COMMAND}" -E touch "${chip_verified}"
            DEPENDS
                "${chip_bundle}"
                "${chip_out}/capture.vcd"
                "${chip_out}/capture-source.json"
                "${chip_trace_test}"
                "${film_src}/bake.mjs"
                "${film_src}/stages.mjs"
                "${src}/trace.mjs"
                ${viewer_scripts}
            VERBATIM
        )
        add_custom_target(
            ${target}
            DEPENDS "${chip_activity}" "${chip_verified}" "${chip_out}/capture.log"
        )
        set_target_properties(
            ${target}
            PROPERTIES
                DOOM_CPU_VIEWER_BUNDLE "${chip_bundle}"
                DOOM_CPU_ACTIVITY_OUTPUT "${chip_out}"
                DOOM_CPU_ACTIVITY_SCOPE "${chip_scope}"
                DOOM_CPU_ACTIVITY_LAST_TICK "${last_tick}"
        )
    endfunction()
    add_custom_target(doom-video-activity)
    foreach(chip IN LISTS video_comparison_chips ITEMS rd32imd-tp1-chip)
        add_chip_activity(${chip}-activity ${chip}-nangate45 chip_capture.cpp 79 sram)
        add_dependencies(doom-video-activity ${chip}-activity)
    endforeach()
    add_chip_activity(
        rd32imd-tp1-chip-column-activity
        rd32imd-tp1-chip-nangate45
        chip_column_capture.cpp
        639
        column
    )
    add_dependencies(doom-video-activity rd32imd-tp1-chip-column-activity)

    add_custom_command(
        OUTPUT "${out}/program.html"
        COMMAND
            node "${src}/compose.mjs" "${bundle}" "${out}/capture.vcd" "${src}/program.json"
            "${out}/program.html" "${out}/capture-source.json"
        DEPENDS
            "${out}/capture.vcd"
            "${out}/capture-source.json"
            "${bundle}"
            "${src}/program.json"
            "${src}/compose.mjs"
            "${src}/trace.mjs"
            "${src}/player.html"
            "${src}/player.js"
            "${PROJECT_SOURCE_DIR}/LICENSE"
            ${viewer_scripts}
        VERBATIM
    )
    add_custom_target(core-activity DEPENDS "${out}/program.html")
    add_custom_command(
        OUTPUT "${out}/program.mp4"
        COMMAND node "${src}/export.mjs" "${out}/program.html" "${out}/program.mp4"
        DEPENDS "${out}/program.html" "${src}/export.mjs"
        VERBATIM
    )
    add_custom_target(core-activity-clip DEPENDS "${out}/program.mp4")

    # Die films: every JSON shot in tools/film/shots/ becomes `film-<shot>` (a
    # self-contained HTML page with the director) and `film-<shot>-video` (MP4).
    # Shots select one capture by design and reuse bakes for matching tick windows.
    set(film_root "${PROJECT_BINARY_DIR}/targets/film")
    file(GLOB film_fonts CONFIGURE_DEPENDS "${PROJECT_SOURCE_DIR}/tools/viewer/fonts/*.woff2")
    set(film_scripts
        "${film_src}/build.mjs"
        "${film_src}/defaults.json"
        ${viewer_scripts}
        ${film_fonts}
        "${PROJECT_SOURCE_DIR}/LICENSE"
        "${PROJECT_SOURCE_DIR}/tools/viewer/vendor/LICENSE-three.txt"
        "${PROJECT_SOURCE_DIR}/tools/viewer/fonts/archivo-OFL.txt"
        "${PROJECT_SOURCE_DIR}/tools/viewer/fonts/jetbrainsmono-OFL.txt"
    )
    file(GLOB shots CONFIGURE_DEPENDS "${film_src}/shots/*.json")
    set_property(
        DIRECTORY
        APPEND
        PROPERTY CMAKE_CONFIGURE_DEPENDS "${film_src}/defaults.json" ${shots}
    )
    file(READ "${film_src}/defaults.json" defaults_json)
    string(JSON default_from ERROR_VARIABLE defaults_error GET "${defaults_json}" trace from)
    string(JSON default_to ERROR_VARIABLE defaults_error GET "${defaults_json}" trace to)
    set(windows)
    foreach(shot_file IN LISTS shots)
        get_filename_component(shot "${shot_file}" NAME_WE)
        file(READ "${shot_file}" shot_json)
        set(shot_bundle "${bundle}")
        set(shot_out "${out}")
        set(shot_scope TOP.risc_doom_core)
        set(activity_prefix activity)
        set(chip_last_tick "")
        string(JSON design ERROR_VARIABLE missing GET "${shot_json}" design)
        if(NOT missing)
            set(activity_prefix "${design}-activity")
            if(NOT TARGET ${activity_prefix})
                message(FATAL_ERROR "Unknown film design '${design}' in ${shot_file}")
            endif()
            get_target_property(shot_bundle ${activity_prefix} DOOM_CPU_VIEWER_BUNDLE)
            get_target_property(shot_out ${activity_prefix} DOOM_CPU_ACTIVITY_OUTPUT)
            get_target_property(shot_scope ${activity_prefix} DOOM_CPU_ACTIVITY_SCOPE)
            get_target_property(chip_last_tick ${activity_prefix} DOOM_CPU_ACTIVITY_LAST_TICK)
            if(NOT shot_scope)
                message(FATAL_ERROR "Film design '${design}' has no capture in ${shot_file}")
            endif()
        endif()
        foreach(bound IN ITEMS from to)
            string(JSON ${bound} ERROR_VARIABLE missing GET "${shot_json}" trace ${bound})
            if(missing)
                set(${bound} "${default_${bound}}")
            endif()
        endforeach()
        if(NOT from MATCHES "^[0-9]+$" OR NOT to MATCHES "^[0-9]+$")
            add_custom_target(
                film-${shot}
                COMMAND
                    "${CMAKE_COMMAND}" -E echo
                    "Invalid film trace window in ${shot_file} or defaults.json"
                COMMAND "${CMAKE_COMMAND}" -E false
                VERBATIM
            )
            add_custom_target(film-${shot}-video DEPENDS film-${shot})
            continue()
        endif()
        set(activity "${film_root}/${activity_prefix}-${from}-${to}.json")
        set(activity_validation)
        if(chip_last_tick AND from STREQUAL "0" AND to STREQUAL chip_last_tick)
            set(activity "${shot_out}/activity.json")
            set(activity_validation "${shot_out}/trace-verified.stamp")
        elseif(NOT "${activity}" IN_LIST windows)
            list(APPEND windows "${activity}")
            add_custom_command(
                OUTPUT "${activity}"
                COMMAND "${CMAKE_COMMAND}" -E make_directory "${film_root}"
                COMMAND
                    node "${film_src}/bake.mjs" "${shot_bundle}" "${shot_out}/capture.vcd"
                    "${activity}" ${from} ${to} ${shot_scope} "${shot_out}/capture-source.json"
                DEPENDS
                    "${shot_out}/capture-source.json"
                    "${src}/trace.mjs"
                    "${shot_out}/capture.vcd"
                    "${shot_bundle}"
                    "${film_src}/bake.mjs"
                    "${film_src}/stages.mjs"
                    ${viewer_scripts}
                VERBATIM
            )
        endif()
        add_custom_command(
            OUTPUT "${film_root}/${shot}.html"
            COMMAND
                node "${film_src}/build.mjs" "${shot_bundle}" "${activity}" "${shot_file}"
                "${film_root}/${shot}.html"
            DEPENDS
                "${activity}"
                ${activity_validation}
                "${shot_bundle}"
                "${shot_file}"
                ${film_scripts}
            VERBATIM
        )
        add_custom_target(film-${shot} DEPENDS "${film_root}/${shot}.html")
        add_custom_command(
            OUTPUT "${film_root}/${shot}.mp4"
            COMMAND
                "${CMAKE_COMMAND}" -E env CHROME_GPU=1 node "${src}/export.mjs"
                "${film_root}/${shot}.html" "${film_root}/${shot}.mp4"
            DEPENDS "${film_root}/${shot}.html" "${src}/export.mjs"
            VERBATIM
        )
        add_custom_target(film-${shot}-video DEPENDS "${film_root}/${shot}.mp4")
    endforeach()
    # Original names for the flagship shot.
    add_custom_target(die-film DEPENDS film-silicon)
    add_custom_target(die-film-video DEPENDS film-silicon-video)
endblock()
