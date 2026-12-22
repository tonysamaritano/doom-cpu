include_guard(GLOBAL)
set(rtl_decode_dir "../../rtl/cores/risc_doom")
doom_cpu_add_rtl_block(
    NAME risc_doom_decode
    SOURCES "${rtl_decode_dir}/risc_doom_base_decode.v" "${rtl_decode_dir}/risc_doom_decode.v"
    INCLUDE_DIRS "${rtl_decode_dir}"
    HEADERS
        "${rtl_decode_dir}/risc_doom_decode.vh"
        "${rtl_decode_dir}/risc_doom_alu_ops.vh"
        "${rtl_decode_dir}/risc_doom_lsu_ops.vh"
)
doom_cpu_add_design(
    NAME risc_doom_decode
    ROOT risc_doom_decode
    TOP risc_doom_decode
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/risc_doom/decode"
)
doom_cpu_add_design_config(DESIGN risc_doom_decode NAME default)
doom_cpu_add_design_config(
    DESIGN risc_doom_decode
    NAME extension-port
    PARAMETERS ENABLE_EXTENSION=1
)
unset(rtl_decode_dir)
