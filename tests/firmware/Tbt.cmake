# Render the same scene on the host. The pin test drives the production guest.
add_executable(
    tbt-preview
    EXCLUDE_FROM_ALL
    ${lvgl_sources}
    "${ui}/menu.c"
    "${CMAKE_CURRENT_LIST_DIR}/tbt_preview.c"
)
target_include_directories(tbt-preview PRIVATE "${ui}" "${root}")
target_compile_definitions(tbt-preview PRIVATE LV_KCONFIG_IGNORE ${facts})
nuttx_game_check(
    check-nuttx-tbt-rtl
    nuttx-rtl
    1200
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${CMAKE_CURRENT_LIST_DIR}/check_tbt.py"
        "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${name}.bin"
        "$<TARGET_FILE:tbt-preview>"
    DEPENDS ${name} tbt-preview arty-console-stream-tft-sim arty-console-preload-rom
)

# Fault injection is confined to a second link. Production objects are unchanged.
set(stress "${name}-stress")
doom_cpu_compile_source(
    "${stress}"
    "${CMAKE_CURRENT_LIST_DIR}/tbt_stress.c"
    "${out}"
    O2
    OPTIONS ${options} "-I${ui}"
    DEPENDS ${provider} "${FLAGS}" "${output}/soc.h"
)
set(fakes
    launcher_home
    launcher_error
    launcher_wait
    doom_stack_start
    doom_prepare_memory
    doom_run
    waitpid
    doom_release
    game_heap_close
)
list(TRANSFORM fakes PREPEND "--wrap=")
doom_cpu_link_rom(
    "${stress}"
    "${out}"
    "${SCRIPT}"
    INPUTS "${out}/${stress}.o" ${objects} ${inputs}
    OPTIONS ${LINK_OPTIONS} --wrap=nsh_initialize ${fakes}
)
add_custom_target(${stress} DEPENDS ${name} "${out}/${stress}.bin")

foreach(check IN ITEMS sessions stress)
    set(image "${out}/${name}.bin")
    set(extra "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump")
    set(input ${name})
    if(check STREQUAL "stress")
        set(input ${stress})
        set(image "${out}/${stress}.bin")
        set(extra "")
    endif()
    nuttx_game_check(
        check-nuttx-tbt-${check}-rtl
        nuttx-rtl
        1800
        COMMAND
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${CMAKE_CURRENT_LIST_DIR}/check_tbt_${check}.py"
            ${extra}
            "${PROJECT_BINARY_DIR}/targets"
            "${image}"
        DEPENDS ${input} arty-console-stream-tft-sim arty-console-preload-rom
    )
endforeach()
