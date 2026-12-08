include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/../CoreProfiles.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomAlu.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomDecode.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomFetch.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomLsu.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomMulDiv.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomRegfile.cmake")

doom_cpu_add_rtl_block(NAME risc_doom_core
    SOURCES "../../rtl/cores/risc_doom/risc_doom_core.v"
        "../../rtl/cores/risc_doom/risc_doom_core_ex.v" "../../rtl/cores/risc_doom/risc_doom_commit.v"
    DEPENDS risc_doom_alu risc_doom_decode risc_doom_fetch risc_doom_lsu risc_doom_regfile
)
doom_cpu_add_design(NAME risc_doom_core
    ROOT risc_doom_core
    TOP risc_doom_core
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/risc_doom/core"
)
doom_cpu_add_rtl_block(NAME risc_doom_d_decode
    SOURCES "../../rtl/cores/risc_doom/risc_doom_d_decode.v"
    DEPENDS risc_doom_decode risc_doom_muldiv)
include("${CMAKE_CURRENT_LIST_DIR}/InstructionCache.cmake")

doom_cpu_add_core_extension(m MATTR m DEFINE RISC_DOOM_ENABLE_MULDIV
    BLOCKS risc_doom_muldiv_decode INTERPRETER_FIELD multiply)
doom_cpu_add_core_extension(dfix MATTR dfix DEFINE RISC_DOOM_ENABLE_DFIX
    BLOCKS risc_doom_d_decode INTERPRETER_FIELD dfix)
doom_cpu_add_core_extension(dspot MATTR dspot DEFINE RISC_DOOM_ENABLE_DSPOT
    BLOCKS risc_doom_d_decode INTERPRETER_FIELD dspot)
doom_cpu_add_core_extension(dlbux MATTR dlbux DEFINE RISC_DOOM_ENABLE_DLBUX
    BLOCKS risc_doom_d_decode INTERPRETER_FIELD dlbux)

doom_cpu_add_core_microarch(fetch DEFINE RISC_DOOM_UARCH_FETCH VALUES serial pipelined DEFAULT pipelined)
doom_cpu_add_core_microarch(forwarding DEFINE RISC_DOOM_UARCH_FORWARDING VALUES none full DEFAULT full)
doom_cpu_add_core_microarch(load_bypass DEFINE RISC_DOOM_UARCH_LOAD_BYPASS
    VALUES registered response-edge DEFAULT response-edge)
doom_cpu_add_core_microarch(lsu_offer DEFINE RISC_DOOM_UARCH_LSU_OFFER
    VALUES registered issue-edge DEFAULT issue-edge)
doom_cpu_add_core_microarch(redirect_offer DEFINE RISC_DOOM_UARCH_REDIRECT_OFFER
    VALUES next-cycle same-edge DEFAULT same-edge)
doom_cpu_add_core_microarch(multiplier DEFINE RISC_DOOM_UARCH_MULTIPLIER VALUES radix2 booth4 DEFAULT booth4)
doom_cpu_add_core_microarch(branch_predict DEFINE RISC_DOOM_UARCH_BRANCH_PREDICT
    VALUES none backward DEFAULT backward)

# Keep passing these through the SoC top parameters until the texel branch merges.
doom_cpu_add_core_microarch(data_outstanding DEFINE RISC_DOOM_UARCH_DATA_OUTSTANDING
    VALUES 1 2 DEFAULT 2 PARAMETER DATA_OUTSTANDING)
doom_cpu_add_core_microarch(icache_index_bits DEFINE RISC_DOOM_UARCH_ICACHE_INDEX_BITS
    VALUES 0 9 DEFAULT 0 BLOCKS 9=instruction_cache PARAMETER ICACHE_INDEX_BITS)

doom_cpu_add_core_profile(rd32i CONFIG_ALIASES default)
doom_cpu_add_core_profile(rd32im EXTENSIONS m)
doom_cpu_add_core_profile(rd32imd EXTENSIONS m dfix dspot dlbux)
doom_cpu_add_core_profile(rd32im-dfix EXTENSIONS m dfix)
doom_cpu_add_core_profile(rd32im-dspot EXTENSIONS m dspot)
doom_cpu_add_core_profile(rd32im-dlbux EXTENSIONS m dlbux)
doom_cpu_add_core_profile(rd32im-icache EXTENSIONS m BLOCKS instruction_cache MICROARCH icache_index_bits=9)
doom_cpu_add_core_profile(rd32imd-no-predict RTL_ONLY EXTENSIONS m dfix dspot dlbux
    MICROARCH branch_predict=none)
doom_cpu_add_core_profile(rd32imd-redirect-next-cycle RTL_ONLY EXTENSIONS m dfix dspot dlbux
    MICROARCH redirect_offer=next-cycle)
doom_cpu_add_core_profile(rd32imd-data-one RTL_ONLY EXTENSIONS m dfix dspot dlbux
    MICROARCH data_outstanding=1)
doom_cpu_add_core_profile(rd32imd-load-registered RTL_ONLY EXTENSIONS m dfix dspot dlbux
    MICROARCH load_bypass=registered)
doom_cpu_add_core_profile(rd32imd-lsu-registered RTL_ONLY EXTENSIONS m dfix dspot dlbux
    MICROARCH lsu_offer=registered)
doom_cpu_add_core_profile(rd32imd-load-lsu-registered RTL_ONLY EXTENSIONS m dfix dspot dlbux
    MICROARCH load_bypass=registered lsu_offer=registered)
doom_cpu_add_core_profile(rd32imd-no-forwarding RTL_ONLY EXTENSIONS m dfix dspot dlbux
    MICROARCH forwarding=none)
doom_cpu_add_core_profile(rd32imd-serial-fetch RTL_ONLY EXTENSIONS m dfix dspot dlbux
    MICROARCH fetch=serial)
doom_cpu_add_core_profile(rd32imd-all-oldest RTL_ONLY EXTENSIONS m dfix dspot dlbux
    MICROARCH fetch=serial forwarding=none load_bypass=registered lsu_offer=registered
        redirect_offer=next-cycle multiplier=radix2 data_outstanding=1 branch_predict=none icache_index_bits=0)
doom_cpu_add_core_profile(rd32imd-fetch-only RTL_ONLY EXTENSIONS m dfix dspot dlbux
    MICROARCH fetch=pipelined forwarding=none load_bypass=registered lsu_offer=registered
        redirect_offer=next-cycle multiplier=radix2 data_outstanding=1 branch_predict=none icache_index_bits=0)
doom_cpu_add_core_profile(rd32imd-radix2 RTL_ONLY EXTENSIONS m dfix dspot dlbux
    MICROARCH multiplier=radix2)
doom_cpu_add_core_profile(rd32imd-icache RTL_ONLY EXTENSIONS m dfix dspot dlbux
    BLOCKS instruction_cache MICROARCH icache_index_bits=9)

include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomLadders.cmake")
