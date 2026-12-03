include_guard(GLOBAL)

block()
    set(rtl "../../rtl/examples/pong")

    doom_cpu_add_rtl_block(NAME pong
        SOURCES
            "${rtl}/pong.v"
            "${rtl}/pong_timing.v"
            "${rtl}/pong_game.v"
            "${rtl}/pong_render.v"
        HEADERS "${rtl}/pong_geometry.vh"
        INCLUDE_DIRS "${rtl}"
    )
    doom_cpu_add_design(NAME pong
        ROOT pong
        TOP pong
        HDL verilog-2005
        SIM_TESTS "../../tests/rtl/pong"
        SIM_VIEWER "../../src/examples/pong"
    )
    doom_cpu_add_design_config(DESIGN pong NAME default)
endblock()
