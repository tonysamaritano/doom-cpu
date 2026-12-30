# Keep the write fixture out of the board guest.
set(tests "${PROJECT_SOURCE_DIR}/tests/firmware")
set(check "${name}-volume")
doom_cpu_compile_source(
    "${check}"
    "${tests}/tbt_volume.c"
    "${out}"
    Os
    OPTIONS ${ui_options}
    DEPENDS ${provider} "${FLAGS}"
)
doom_cpu_link_rom(
    "${check}"
    "${out}"
    "${SCRIPT}"
    INPUTS "${out}/${check}.o" ${objects} ${inputs}
    OPTIONS ${LINK_OPTIONS} --wrap=nsh_initialize --wrap=launcher_wait
)
add_custom_target(${check} DEPENDS ${name} "${out}/${check}.bin")
nuttx_game_check(
    check-nuttx-library-volume-rtl
    nuttx-rtl
    600
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_storage.py"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${name}.bin"
        valid
        invalid
        missing
        write
        list
        full
        bad-read
        bad-write
        cut-15
        low
        slow
    DEPENDS ${check} arty-storage-tft-sim arty-console-preload-rom
)
nuttx_game_check(
    check-nuttx-library-load-rtl
    nuttx-rtl
    1800
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_storage.py"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${name}.bin"
        load
    DEPENDS ${name} arty-storage-tft-sim arty-console-preload-rom
)


nuttx_game_check(
    check-nuttx-library-buttons-rtl
    nuttx-rtl
    2400
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_library.py"
        "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${name}.bin"
        "${doomgeneric_wad}"
    DEPENDS ${name} arty-storage-tft-sim arty-console-preload-rom
)

nuttx_game_check(
    check-nuttx-library-pace-rtl
    nuttx-rtl
    720
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_pace.py"
        "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${name}.bin"
    DEPENDS ${name} arty-storage-tft-sim arty-console-preload-rom
)
