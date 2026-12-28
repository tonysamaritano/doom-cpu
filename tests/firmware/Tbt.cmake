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
