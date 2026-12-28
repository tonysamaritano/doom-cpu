include_guard(GLOBAL)

doom_cpu_add_rtl_block(NAME risc_doom_fetch SOURCES "../../rtl/cores/risc_doom/risc_doom_fetch.v")
doom_cpu_add_design(
    NAME risc_doom_fetch
    ROOT risc_doom_fetch
    TOP risc_doom_fetch
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/risc_doom/fetch"
)
doom_cpu_add_design_config(DESIGN risc_doom_fetch NAME default)
set(RISC_DOOM_EXTENDED_FETCH_DEPTHS 3 4 5)
foreach(depth IN LISTS RISC_DOOM_EXTENDED_FETCH_DEPTHS)
    doom_cpu_add_design_config(DESIGN risc_doom_fetch NAME depth-${depth} PARAMETERS DEPTH=${depth})
endforeach()
foreach(depth IN ITEMS 2 5)
    doom_cpu_add_design_config(
        DESIGN risc_doom_fetch
        NAME btb-depth-${depth}
        PARAMETERS DEPTH=${depth} PREDICTION=1
    )
endforeach()
doom_cpu_add_design_config(
    DESIGN risc_doom_fetch
    NAME redirect-next-cycle
    PARAMETERS REDIRECT_OFFER=0
)
doom_cpu_add_design_config(DESIGN risc_doom_fetch NAME skid PARAMETERS SKID=1)
doom_cpu_add_design_config(
    DESIGN risc_doom_fetch
    NAME skid-btb
    PARAMETERS DEPTH=5 PREDICTION=1 SKID=1
)
doom_cpu_add_design_config(DESIGN risc_doom_fetch NAME serial PARAMETERS PIPELINED=0)
doom_cpu_add_design_config(
    DESIGN risc_doom_fetch
    NAME serial-next-cycle
    PARAMETERS PIPELINED=0 REDIRECT_OFFER=0
)
