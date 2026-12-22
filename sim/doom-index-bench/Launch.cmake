function(doom_cpu_add_index_display_target target runner image)
    if(NOT TARGET doomgeneric_index_reference)
        # The fallback image target reports the missing DoomGeneric submodule.
        add_custom_target(${target} DEPENDS ${image})
        return()
    endif()
    if(NOT EXISTS "${PROJECT_SOURCE_DIR}/toolchain/llvm-project/llvm/CMakeLists.txt")
        add_custom_target(
            ${target}
            COMMAND
                "${CMAKE_COMMAND}" -E echo
                "Run git submodule update --init toolchain/llvm-project and reconfigure"
            COMMAND "${CMAKE_COMMAND}" -E false
            VERBATIM
        )
        return()
    endif()

    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    get_target_property(simulator ${runner} DOOM_CPU_RUNNER_EXECUTABLE)
    add_custom_target(
        ${target}
        COMMAND
            "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/launch.py" --sim
            "${simulator}" --objdump "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump" --wad
            "${doomgeneric_wad}" --rom "$<TARGET_PROPERTY:${image},DOOM_CPU_FIRMWARE_ROM>" --elf
            "$<TARGET_PROPERTY:${image},DOOM_CPU_FIRMWARE_ELF>" ${ARGN}
        DEPENDS ${runner} ${image} doomgeneric-wad llvm-objdump
        USES_TERMINAL
        VERBATIM
    )
endfunction()

block()
    set(live_image doom-index-live-rd32imd-tp)
    set(benchmark_image doom-index-uncompressed-rd32imd-tp)
    get_property(profiles GLOBAL PROPERTY DOOM_CPU_INDEX_VIDEO_PROFILES)
    set(runners "")
    foreach(profile IN LISTS profiles)
        string(REGEX REPLACE "-index-bench$" "" suffix "${profile}")
        list(APPEND runners "${profile}-sim")
        doom_cpu_add_index_display_target(
            view-doom-index-${suffix}
            ${profile}-sim
            ${live_image}
            --framebuffer-window
        )
    endforeach()
    doom_cpu_add_index_display_target(
        view-doom-index-rd32imd-tp1
        rd32imd-tp1-index-bench-sim
        doom-index-live-rd32imd-tp1
        --framebuffer-window
    )
    doom_cpu_add_index_display_target(
        capture-doom-index-rd32imd-tp
        rd32imd-tp-index-bench-sim
        ${benchmark_image}
        --framebuffer-out
        "${PROJECT_BINARY_DIR}/targets/rd32imd-tp-index-bench-sim/doom-frame.ppm"
    )

    if(TARGET doomgeneric_index_reference)
        add_custom_target(
            doom-index-video
            DEPENDS ${runners} ${live_image} ${benchmark_image} llvm-objdump
        )
    else()
        add_custom_target(doom-index-video DEPENDS ${live_image})
    endif()
endblock()
