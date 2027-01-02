# The pinned NuttX ROMFS rule invokes both tools by name. Check the same
# PATH as the build, only for the opt-in NuttX launcher test lane.
if(TARGET nuttx-test-inputs)
    find_program(NUTTX_GENROMFS genromfs PATHS ENV PATH NO_DEFAULT_PATH NO_CACHE REQUIRED)
    find_program(NUTTX_XXD xxd PATHS ENV PATH NO_DEFAULT_PATH NO_CACHE REQUIRED)
endif()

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
    SECTIONS ${engine_sections}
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
        shell
        large
        fence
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
        load-named
    DEPENDS ${name} arty-storage-tft-sim arty-console-preload-rom
)
if(UNIX)
    foreach(program IN ITEMS tbt-transfer-test tbt-transfer-limits)
        add_executable(
            ${program}
            EXCLUDE_FROM_ALL
            "${ui}/transfer.c"
            "${tests}/tbt_host/transfer.c"
        )
        target_include_directories(
            ${program}
            PRIVATE "${ui}" "${CMAKE_CURRENT_SOURCE_DIR}" "${PROJECT_SOURCE_DIR}/src/doom-stream"
        )
        target_compile_definitions(
            ${program}
            PRIVATE CONFIG_NETINIT_IPADDR=0x7f000001 TRANSFER_PORT=0
        )
        if(APPLE)
            target_compile_definitions(${program} PRIVATE SOCK_NONBLOCK=0)
        endif()
        set_target_properties(${program} PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${out}")
        add_dependencies(${program} doomgeneric-wad)
    endforeach()
    target_compile_definitions(tbt-transfer-test PRIVATE TRANSFER_PEER=0x7f000001)
    # The other address on the simulated /30 is intentionally not the client.
    target_compile_definitions(tbt-transfer-limits PRIVATE TRANSFER_SECONDS=2)
    nuttx_game_check(
        check-nuttx-library-ftp
        nuttx-rtl
        540
        CI
        COMMAND
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${tests}/check_tbt_transfer.py"
            "$<TARGET_FILE:tbt-transfer-test>"
            "${doomgeneric_wad}"
            "$<TARGET_FILE:tbt-transfer-limits>"
        DEPENDS tbt-transfer-test tbt-transfer-limits
    )
endif()

nuttx_game_check(
    check-nuttx-library-catalog-rtl
    nuttx-rtl
    600
    CI
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_catalog.py"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${name}.bin"
        "${doomgeneric_wad}"
    DEPENDS ${name} arty-storage-tft-sim arty-console-preload-rom
)

nuttx_game_check(
    check-nuttx-library-cold-rtl
    nuttx-rtl
    1800
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_cold.py"
        --library
        "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        "${PROJECT_BINARY_DIR}/targets"
        "${cold}/slot.bin"
        "${doomgeneric_wad}"
    DEPENDS ${slot} arty-storage-tft-sim arty-flash-rom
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
    check-nuttx-library-viewer-rtl
    nuttx-rtl
    2400
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_rejoin.py"
        "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${name}.bin"
        "${doomgeneric_wad}"
        "${CACHED_CPU_HZ}"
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
        "${CACHED_CPU_HZ}"
    DEPENDS ${name} arty-storage-tft-sim arty-console-preload-rom
)

# Both simulated producers use one full file chunk plus a tail.
set(short_reference --wrap=__doom_wad_end --defsym=__wrap___doom_wad_end=__doom_wad_start+17921)
# This fixture replaces the network with an in-memory producer.
set(install_test "${name}-install")
doom_cpu_compile_source(
    "${install_test}"
    "${tests}/tbt_install.c"
    "${out}"
    Os
    OPTIONS ${ui_options}
    DEPENDS ${provider} "${FLAGS}"
)
doom_cpu_link_rom(
    "${install_test}"
    "${out}"
    "${SCRIPT}"
    INPUTS "${out}/${install_test}.o" ${objects} ${inputs}
    OPTIONS
        ${LINK_OPTIONS}
        --wrap=nsh_initialize
        --wrap=launcher_wait
        --wrap=transfer_receive
        --wrap=clock_gettime
        ${short_reference}
    SECTIONS ${engine_sections}
)
add_custom_target(${install_test} DEPENDS ${name} "${out}/${install_test}.bin")
nuttx_game_check(
    check-nuttx-library-install-rtl
    nuttx-rtl
    900
    CI
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_storage.py"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${name}.bin"
        install
        duplicate
        conflict
        install-lower
        install-broken
        install-read
        install-slow
        install-corrupt
    DEPENDS ${install_test} arty-storage-tft-sim arty-console-preload-rom
)

# A generated second edition exercises the retail path without a retail IWAD.
set(edition_test "${name}-edition")
doom_cpu_compile_source(
    "${edition_test}"
    "${tests}/tbt_edition.c"
    "${out}"
    Os
    OPTIONS ${ui_options}
    DEPENDS ${provider} "${FLAGS}"
)
doom_cpu_link_rom(
    "${edition_test}"
    "${out}"
    "${SCRIPT}"
    INPUTS "${out}/${edition_test}.o" ${objects} ${inputs}
    OPTIONS
        ${LINK_OPTIONS}
        --wrap=nsh_initialize
        --wrap=transfer_receive
        --wrap=edition_info
        --wrap=heretic_run
        --wrap=session_begin
        ${short_reference}
    SECTIONS ${engine_sections}
)
add_custom_target(${edition_test} DEPENDS ${name} "${out}/${edition_test}.bin")
nuttx_game_check(
    check-nuttx-library-edition-rtl
    nuttx-rtl
    600
    CI
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_storage.py"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${name}.bin"
        edition
        edition-bad
        edition-heretic
        edition-full
    DEPENDS ${edition_test} arty-storage-tft-sim arty-console-preload-rom
)

# The real network stack receives a short reference through MII. Unlike the
# install fixture, no receiver or supervisor function is replaced.
set(network "${name}-network")
doom_cpu_link_rom(
    "${network}"
    "${out}"
    "${SCRIPT}"
    INPUTS ${objects} ${inputs}
    OPTIONS ${LINK_OPTIONS} --wrap=nsh_initialize ${short_reference}
    SECTIONS ${engine_sections}
)
add_custom_target(${network} DEPENDS ${name} "${out}/${network}.bin")
nuttx_game_check(
    check-nuttx-library-network-rtl
    nuttx-rtl
    600
    CI
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_network.py"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${network}.bin"
        "${doomgeneric_wad}"
    DEPENDS ${network} arty-storage-tft-sim arty-console-preload-rom
)

set(whole "${name}-whole")
doom_cpu_link_rom(
    "${whole}"
    "${out}"
    "${SCRIPT}"
    INPUTS "${out}/${install_test}.o" ${objects} ${inputs}
    OPTIONS
        ${LINK_OPTIONS}
        --wrap=nsh_initialize
        --wrap=launcher_wait
        --wrap=transfer_receive
        --wrap=clock_gettime
    SECTIONS ${engine_sections}
)
add_custom_target(${whole} DEPENDS ${name} "${out}/${whole}.bin")
nuttx_game_check(
    check-nuttx-library-whole-rtl
    nuttx-rtl
    4200
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_storage.py"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${name}.bin"
        whole
    DEPENDS ${whole} arty-storage-tft-sim arty-console-preload-rom
)

nuttx_game_check(
    check-nuttx-library-cuts-rtl
    nuttx-rtl
    3600
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_storage.py"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${name}.bin"
        cuts
    DEPENDS ${check} arty-storage-tft-sim arty-console-preload-rom
)

nuttx_game_check(
    check-nuttx-library-saves-rtl
    nuttx-rtl
    1800
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_saves.py"
        "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${name}.bin"
    DEPENDS ${name} arty-storage-tft-sim arty-console-preload-rom
)

# This fixture exercises card removal and short writes on synthetic FAT media.
set(slot_test "${name}-slots")
doom_cpu_compile_source(
    "${slot_test}"
    "${tests}/tbt_saves.c"
    "${out}"
    Os
    OPTIONS ${ui_options}
    DEPENDS ${provider} "${FLAGS}"
)
doom_cpu_link_rom(
    "${slot_test}"
    "${out}"
    "${SCRIPT}"
    INPUTS "${out}/${slot_test}.o" ${objects} ${inputs}
    OPTIONS
        ${LINK_OPTIONS}
        --wrap=nsh_initialize
        --wrap=doom_run
        --wrap=session_image
        --wrap=volume_save
    SECTIONS ${engine_sections}
)
add_custom_target(${slot_test} DEPENDS ${name} "${out}/${slot_test}.bin")
nuttx_game_check(
    check-nuttx-library-slots-rtl
    nuttx-rtl
    1200
    CI
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_saves.py"
        "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${slot_test}.bin"
    DEPENDS ${slot_test} arty-storage-tft-sim arty-console-preload-rom
)

nuttx_game_check(
    check-nuttx-library-save-cuts-rtl
    nuttx-rtl
    3600
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_saves.py"
        "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${slot_test}.bin"
        --cuts
    DEPENDS ${slot_test} arty-storage-tft-sim arty-console-preload-rom
)

# Register a second, independent keyboard only in the simulated guest.
set(key_test "${name}-keyboard")
doom_cpu_compile_source(
    "${key_test}"
    "${tests}/tbt_keyboard.c"
    "${out}"
    Os
    OPTIONS ${ui_options}
    DEPENDS ${provider} "${FLAGS}"
)
doom_cpu_link_rom(
    "${key_test}"
    "${out}"
    "${SCRIPT}"
    INPUTS "${out}/${key_test}.o" ${objects} ${inputs}
    OPTIONS
        ${LINK_OPTIONS}
        --wrap=nsh_initialize
        --wrap=doom_run
        --wrap=remote_command
        --wrap=volume_save
    SECTIONS ${engine_sections}
)
add_custom_target(${key_test} DEPENDS ${name} "${out}/${key_test}.bin")
nuttx_game_check(
    check-nuttx-library-keyboard-rtl
    nuttx-rtl
    1800
    CI
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_saves.py"
        "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${key_test}.bin"
    DEPENDS ${key_test} arty-storage-tft-sim arty-console-preload-rom
)

nuttx_game_check(
    check-nuttx-library-keyboard-mii-rtl
    nuttx-rtl
    1800
    COMMAND
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${tests}/check_tbt_keyboard.py"
        "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        "${PROJECT_BINARY_DIR}/targets"
        "${out}/${name}.bin"
    DEPENDS ${name} arty-storage-tft-sim arty-console-preload-rom
)

# The retail IWAD stays outside the source tree and the flash image.
set(DOOM_CPU_HERETIC_WAD "" CACHE FILEPATH "Local Heretic IWAD for the optional lifecycle test")
if(DOOM_CPU_HERETIC_WAD)
    set(lifecycle "${name}-heretic")
    set(test_engine "${out}/test-heretic.deferred.o")
    set(bin "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin")
    # Expose only the state observed or driven by the level-change test.
    add_custom_command(
        OUTPUT "${test_engine}"
        COMMAND
            "${bin}/llvm-objcopy" --globalize-symbol=heretic_players
            --globalize-symbol=heretic_gameaction --globalize-symbol=heretic_commands
            --globalize-symbol=heretic_paused --globalize-symbol=heretic_MenuActive
            "${heretic_object}" "${test_engine}"
        DEPENDS "${heretic_object}" "${bin}/llvm-objcopy"
        VERBATIM
    )
    set(test_objects ${objects})
    list(REMOVE_ITEM test_objects "${heretic_object}")
    doom_cpu_compile_source(
        "${lifecycle}"
        "${tests}/tbt_heretic.c"
        "${out}"
        O2
        OPTIONS ${heretic_test_flags}
        DEPENDS "${out}/heretic/prepared" ${provider} "${FLAGS}" "${output}/soc.h"
    )
    doom_cpu_link_rom(
        "${lifecycle}"
        "${out}"
        "${SCRIPT}"
        INPUTS ${test_objects} "${test_engine}" ${inputs} "${out}/${lifecycle}.o"
        OPTIONS
            ${LINK_OPTIONS}
            --wrap=nsh_initialize
            --wrap=launcher_wait
            --wrap=remote_command
            --wrap=volume_save
            --wrap=console_command
        SECTIONS ${engine_sections}
    )
    nuttx_game_check(
        check-nuttx-library-heretic-rtl
        nuttx-rtl
        1800
        COMMAND
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${tests}/check_tbt_heretic_lifecycle.py"
            "${bin}/llvm-objdump"
            "${PROJECT_BINARY_DIR}/targets"
            "${out}/${lifecycle}.bin"
            "${DOOM_CPU_HERETIC_WAD}"
            "${rom}"
        DEPENDS ${name} "${out}/${lifecycle}.bin" arty-storage-tft-sim arty-console-preload-rom
    )
endif()
