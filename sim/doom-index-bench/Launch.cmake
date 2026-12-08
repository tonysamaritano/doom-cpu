set(doom_display_runner rd32imd-tp-index-bench-sim)
set(doom_display_image doom-index-uncompressed-rd32imd-tp)
if(NOT TARGET doomgeneric_index_reference)
    # The fallback image target reports the missing DoomGeneric submodule.
    add_custom_target(view-doom-index-rd32imd-tp DEPENDS ${doom_display_image})
    add_custom_target(capture-doom-index-rd32imd-tp DEPENDS ${doom_display_image})
    return()
endif()
if(NOT EXISTS "${PROJECT_SOURCE_DIR}/toolchain/llvm-project/llvm/CMakeLists.txt")
    foreach(display_target IN ITEMS view-doom-index-rd32imd-tp capture-doom-index-rd32imd-tp)
        add_custom_target(${display_target}
            COMMAND "${CMAKE_COMMAND}" -E echo "Run git submodule update --init toolchain/llvm-project and reconfigure"
            COMMAND "${CMAKE_COMMAND}" -E false VERBATIM)
    endforeach()
    return()
endif()

find_package(Python3 REQUIRED COMPONENTS Interpreter)
get_target_property(doom_display_sim ${doom_display_runner} DOOM_CPU_RUNNER_EXECUTABLE)
set(doom_display_command "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/launch.py"
    --sim "${doom_display_sim}"
    --objdump "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump" --wad "${doomgeneric_wad}")
set(doom_display_inputs ${doom_display_runner} doomgeneric-wad llvm-objdump)

set(doom_live_image doom-index-live-rd32imd-tp)
add_custom_target(view-doom-index-rd32imd-tp
    COMMAND ${doom_display_command}
        --rom "$<TARGET_PROPERTY:${doom_live_image},DOOM_CPU_FIRMWARE_ROM>"
        --elf "$<TARGET_PROPERTY:${doom_live_image},DOOM_CPU_FIRMWARE_ELF>" --framebuffer-window
    DEPENDS ${doom_display_inputs} ${doom_live_image} USES_TERMINAL VERBATIM)
add_custom_target(capture-doom-index-rd32imd-tp
    COMMAND ${doom_display_command}
        --rom "$<TARGET_PROPERTY:${doom_display_image},DOOM_CPU_FIRMWARE_ROM>"
        --elf "$<TARGET_PROPERTY:${doom_display_image},DOOM_CPU_FIRMWARE_ELF>"
        --framebuffer-out "${PROJECT_BINARY_DIR}/targets/${doom_display_runner}/doom-frame.ppm"
    DEPENDS ${doom_display_inputs} ${doom_display_image} USES_TERMINAL VERBATIM)
