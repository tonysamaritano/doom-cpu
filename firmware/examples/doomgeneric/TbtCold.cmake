# Keep the UART guest and the ROM unchanged. Put the IWAD after the .data
# load image, so the ROM only has to load the first record before the splash.
string(REPLACE "nuttx-" "arty-" slot "${name}-slot")
set(cold "${PROJECT_BINARY_DIR}/targets/${slot}")
set(cold_guest "${name}-cold")
file(
    CONFIGURE
    OUTPUT "${cold}/memory.ld"
    CONTENT
        [=[
@regions@
SECTIONS {
    .wad : ALIGN(4) {
        KEEP(*(.rodata.doom_wad))
        . = ALIGN(4);
    } > ROM
} INSERT AFTER .data;
ASSERT(__doom_wad_start == __data_load + SIZEOF(.data), "gap before game data")
]=]
    @ONLY
)
get_property(flash_base GLOBAL PROPERTY DOOM_CPU_SOC.rd32imd-flash-boot.WINDOW.FLASH.BASE)
get_property(fields GLOBAL PROPERTY DOOM_CPU_MMIO.flash.SYMBOLS)
list(TRANSFORM fields PREPEND "-D")
set(cold_objects ${objects})
list(REMOVE_ITEM cold_objects "${out}/supervisor.o")
foreach(unit IN ITEMS cold supervisor)
    doom_cpu_compile_source(
        "${unit}"
        "${ui}/${unit}.c"
        "${cold}"
        Os
        OPTIONS ${ui_options} -DTBT_COLD=1 "-DFLASH_BASE=${flash_base}" ${fields}
        DEPENDS ${provider} "${FLAGS}" "${output}/soc.h"
    )
    list(APPEND cold_objects "${cold}/${unit}.o")
endforeach()
doom_cpu_link_rom(
    "${cold_guest}"
    "${cold}"
    "${SCRIPT}"
    INPUTS ${cold_objects} ${inputs}
    OPTIONS ${LINK_OPTIONS} --wrap=nsh_initialize
    SECTIONS .wad ${engine_sections}
)
nuttx_game_image("${cold_guest}" "${cold}" "${provider}" private ${cold_objects} ${inputs})
set(arty_tools "${PROJECT_SOURCE_DIR}/tools/arty")
add_custom_command(
    OUTPUT "${cold}/slot.bin"
    COMMAND
        "${Python3_EXECUTABLE}" -I -B "${ui}/cold_slot.py" "${cold}/${cold_guest}.bin"
        "${doomgeneric_wad}" "${cold}/slot.bin" "${ARTY_FLASH_MAGIC}" "${ARTY_GAME_IMAGE_SIZE}"
    DEPENDS
        "${ui}/cold_slot.py"
        "${cold}/${cold_guest}.bin"
        "${doomgeneric_wad}"
        "${arty_tools}/flash.py"
        "${arty_tools}/pixels.py"
    VERBATIM
)
add_custom_target(${slot} DEPENDS "${cold}/slot.bin" ${cold_guest})
