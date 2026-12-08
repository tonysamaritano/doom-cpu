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

doom_cpu_add_core_profile(rd32i CONFIG_ALIASES default)
doom_cpu_add_core_profile(rd32im EXTENSIONS m)
doom_cpu_add_core_profile(rd32imd EXTENSIONS m dfix dspot dlbux)
doom_cpu_add_core_profile(rd32im-dfix EXTENSIONS m dfix)
doom_cpu_add_core_profile(rd32im-dspot EXTENSIONS m dspot)
doom_cpu_add_core_profile(rd32im-dlbux EXTENSIONS m dlbux)
doom_cpu_add_core_profile(rd32im-icache EXTENSIONS m BLOCKS instruction_cache PARAMETERS ICACHE_INDEX_BITS=9)
