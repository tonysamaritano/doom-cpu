include_guard(GLOBAL)
doom_cpu_add_rtl_block(NAME tx_dma SOURCES "../../rtl/peripherals/dma/tx_dma.v")
doom_cpu_add_rtl_block(NAME tx_mmio_arbiter SOURCES "../../rtl/peripherals/dma/tx_mmio_arbiter.v")
doom_cpu_add_design(
    NAME tx_dma
    ROOT tx_dma
    TOP tx_dma
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/dma"
)
doom_cpu_add_design_config(DESIGN tx_dma NAME default)
doom_cpu_add_rtl_block(NAME dma_controller DEPENDS tx_dma tx_mmio_arbiter)
doom_cpu_add_design(
    NAME tx_mmio_arbiter
    ROOT tx_mmio_arbiter
    TOP tx_mmio_arbiter
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/tx_arbiter"
)
doom_cpu_add_design_config(DESIGN tx_mmio_arbiter NAME default)
doom_cpu_add_design_config(DESIGN tx_mmio_arbiter NAME next-cycle PARAMETERS FIXED_RESPONSE=1)
