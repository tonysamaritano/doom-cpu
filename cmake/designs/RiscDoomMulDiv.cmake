include_guard(GLOBAL)
set(muldiv_rtl_dir "../../rtl/cores/risc_doom")
doom_cpu_add_rtl_block(
    NAME risc_doom_muldiv
    SOURCES "${muldiv_rtl_dir}/risc_doom_muldiv.v"
    HEADERS "${muldiv_rtl_dir}/risc_doom_muldiv_ops.vh"
    INCLUDE_DIRS "${muldiv_rtl_dir}"
)
doom_cpu_add_rtl_block(
    NAME risc_doom_muldiv_decode
    SOURCES "${muldiv_rtl_dir}/risc_doom_muldiv_decode.v"
    DEPENDS risc_doom_muldiv
)
doom_cpu_add_design(
    NAME risc_doom_muldiv
    ROOT risc_doom_muldiv
    TOP risc_doom_muldiv
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/risc_doom/muldiv"
)
doom_cpu_add_design_config(DESIGN risc_doom_muldiv NAME default)
doom_cpu_add_design_config(DESIGN risc_doom_muldiv NAME dfix PARAMETERS ENABLE_DFIX=1)
doom_cpu_add_design_config(DESIGN risc_doom_muldiv NAME radix2 PARAMETERS MULTIPLIER=0)
doom_cpu_add_design_config(
    DESIGN risc_doom_muldiv
    NAME radix2-dfix
    PARAMETERS ENABLE_DFIX=1 MULTIPLIER=0
)
doom_cpu_add_design_config(
    DESIGN risc_doom_muldiv
    NAME pipelined-final-div19-dfix
    PARAMETERS ENABLE_DFIX=1 MULTIPLIER=2 DIVIDER=1
)
unset(muldiv_rtl_dir)
