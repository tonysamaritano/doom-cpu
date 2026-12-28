include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/../CoreProfiles.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomAlu.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomDecode.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomFetch.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomLsu.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomMulDiv.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomRegfile.cmake")

doom_cpu_add_rtl_block(
    NAME risc_doom_core
    SOURCES
        "../../rtl/cores/risc_doom/risc_doom_core.v"
        "../../rtl/cores/risc_doom/risc_doom_core_ex.v"
        "../../rtl/cores/risc_doom/risc_doom_commit.v"
    DEPENDS risc_doom_alu risc_doom_decode risc_doom_fetch risc_doom_lsu risc_doom_regfile
)
doom_cpu_add_design(
    NAME risc_doom_core
    ROOT risc_doom_core
    TOP risc_doom_core
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/risc_doom/core"
)
doom_cpu_add_rtl_block(
    NAME risc_doom_d_decode
    SOURCES "../../rtl/cores/risc_doom/risc_doom_d_decode.v"
    DEPENDS risc_doom_decode risc_doom_muldiv
)
include("${CMAKE_CURRENT_LIST_DIR}/InstructionCache.cmake")

doom_cpu_add_core_extension(
    m
    MATTR m
    DEFINE RISC_DOOM_ENABLE_MULDIV
    BLOCKS risc_doom_muldiv_decode
    INTERPRETER_FIELD multiply
)
doom_cpu_add_core_extension(
    dfix
    MATTR dfix
    DEFINE RISC_DOOM_ENABLE_DFIX
    BLOCKS risc_doom_d_decode
    INTERPRETER_FIELD dfix
)
doom_cpu_add_core_extension(
    dspot
    MATTR dspot
    DEFINE RISC_DOOM_ENABLE_DSPOT
    BLOCKS risc_doom_d_decode
    INTERPRETER_FIELD dspot
)
doom_cpu_add_core_extension(
    dlbux
    MATTR dlbux
    DEFINE RISC_DOOM_ENABLE_DLBUX
    BLOCKS risc_doom_d_decode
    INTERPRETER_FIELD dlbux
)

doom_cpu_add_core_microarch(
    fetch
    DEFINE RISC_DOOM_UARCH_FETCH
    VALUES serial pipelined
    DEFAULT pipelined
)
doom_cpu_add_core_microarch(
    fetch_depth
    DEFINE RISC_DOOM_UARCH_FETCH_DEPTH
    VALUES 2 ${RISC_DOOM_EXTENDED_FETCH_DEPTHS}
    DEFAULT 2
    REQUIRES fetch=pipelined
)
doom_cpu_add_core_microarch(
    fetch_skid
    DEFINE RISC_DOOM_UARCH_FETCH_SKID
    VALUES direct buffered
    DEFAULT direct
    REQUIRES fetch=pipelined
)
doom_cpu_add_core_microarch(
    forwarding
    DEFINE RISC_DOOM_UARCH_FORWARDING
    VALUES none full
    DEFAULT full
)
doom_cpu_add_core_microarch(
    load_bypass
    DEFINE RISC_DOOM_UARCH_LOAD_BYPASS
    VALUES registered response-edge
    DEFAULT response-edge
)
doom_cpu_add_core_microarch(
    load_use
    DEFINE RISC_DOOM_UARCH_LOAD_USE
    VALUES interlocked deferred
    DEFAULT deferred
)
doom_cpu_add_core_microarch(
    lsu_offer
    DEFINE RISC_DOOM_UARCH_LSU_OFFER
    VALUES registered issue-edge
    DEFAULT issue-edge
)
doom_cpu_add_core_microarch(
    redirect_offer
    DEFINE RISC_DOOM_UARCH_REDIRECT_OFFER
    VALUES next-cycle same-edge
    DEFAULT same-edge
)
doom_cpu_add_core_microarch(
    multiplier
    DEFINE RISC_DOOM_UARCH_MULTIPLIER
    VALUES radix2 booth4 pipelined-final
    DEFAULT booth4
)
doom_cpu_add_core_microarch(
    divider
    DEFINE RISC_DOOM_UARCH_DIVIDER
    VALUES radix2 pipe19
    DEFAULT radix2
)
doom_cpu_add_core_microarch(
    branch_predict
    DEFINE RISC_DOOM_UARCH_BRANCH_PREDICT
    VALUES none backward
    DEFAULT backward
)
doom_cpu_add_rtl_block(NAME risc_doom_btb SOURCES "../../rtl/cores/risc_doom/risc_doom_btb.v")
doom_cpu_add_memory_macro(risc_doom_btb_bank BLOCK risc_doom_btb)
doom_cpu_add_core_microarch(
    branch_target_buffer
    DEFINE RISC_DOOM_UARCH_BRANCH_TARGET_BUFFER
    VALUES 0 64 256
    DEFAULT 0
    REQUIRES branch_predict=backward fetch=pipelined
    BLOCKS 64=risc_doom_btb 256=risc_doom_btb
)

doom_cpu_add_core_microarch(
    data_outstanding
    DEFINE RISC_DOOM_UARCH_DATA_OUTSTANDING
    VALUES 1 2
    DEFAULT 2
)
doom_cpu_add_core_microarch(
    icache_index_bits
    DEFINE RISC_DOOM_UARCH_ICACHE_INDEX_BITS
    VALUES 0 9
    DEFAULT 0
    BLOCKS 9=instruction_cache
)

doom_cpu_add_core_profile(rd32i CONFIG_ALIASES default)
doom_cpu_add_core_profile(rd32im EXTENSIONS m)
doom_cpu_add_core_profile(rd32imd EXTENSIONS m dfix dspot dlbux)
doom_cpu_add_core_profile(rd32im-dfix EXTENSIONS m dfix)
doom_cpu_add_core_profile(rd32im-dspot EXTENSIONS m dspot)
doom_cpu_add_core_profile(rd32im-dlbux EXTENSIONS m dlbux)
doom_cpu_add_core_profile(
    rd32im-icache
    EXTENSIONS m
    BLOCKS instruction_cache
    MICROARCH icache_index_bits=9
)
# Regress each knob mode against the full RD32IMD core.
doom_cpu_add_core_ablations(rd32imd)
doom_cpu_add_derived_core_profile(
    rd32imd-arty-ddr
    rd32imd-load-use-interlocked
    MICROARCH fetch_depth=5
)
foreach(size IN ITEMS 64 256)
    doom_cpu_add_derived_core_profile(
        rd32imd-arty-ddr-btb${size}
        rd32imd-arty-ddr
        MICROARCH branch_target_buffer=${size}
    )
endforeach()
doom_cpu_add_derived_core_profile(
    rd32imd-arty-ddr-btb64-skid
    rd32imd-arty-ddr-btb64
    MICROARCH fetch_skid=buffered
)
foreach(base IN ITEMS rd32imd-arty-ddr rd32imd-arty-ddr-btb64)
    doom_cpu_add_derived_core_profile(
        ${base}-pipelined-final
        ${base}
        MICROARCH multiplier=pipelined-final
    )
endforeach()
doom_cpu_add_derived_core_profile(
    rd32imd-pipelined-final-div19
    rd32imd
    MICROARCH multiplier=pipelined-final divider=pipe19
)

include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomLadders.cmake")

# Both RTL regressions and mapped-netlist capture build the core test harness.
function(doom_cpu_core_test_defines defines microarch_out extension_out)
    set(microarch)
    get_property(knobs GLOBAL PROPERTY DOOM_CPU_CORE_MICROARCH)
    foreach(knob IN LISTS knobs)
        get_property(macro GLOBAL PROPERTY "DOOM_CPU_CORE_MICROARCH.${knob}.DEFINE")
        foreach(define IN LISTS defines)
            if(define MATCHES "^${macro}=([0-9]+)$")
                string(TOUPPER "${knob}" test_knob)
                list(APPEND microarch "TEST_UARCH_${test_knob}=${CMAKE_MATCH_1}")
            endif()
        endforeach()
    endforeach()
    set(extensions)
    get_property(registered GLOBAL PROPERTY DOOM_CPU_CORE_EXTENSIONS)
    foreach(extension IN LISTS registered)
        get_property(macro GLOBAL PROPERTY "DOOM_CPU_CORE_EXTENSION.${extension}.DEFINE")
        string(REGEX REPLACE "^RISC_DOOM_ENABLE_" "" test_extension "${macro}")
        set(enabled 0)
        if(macro IN_LIST defines)
            set(enabled 1)
        endif()
        list(APPEND extensions "TEST_${test_extension}=${enabled}")
    endforeach()
    set(${microarch_out} "${microarch}" PARENT_SCOPE)
    set(${extension_out} "${extensions}" PARENT_SCOPE)
endfunction()
