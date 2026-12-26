include_guard(GLOBAL)

# The peripheral receives a word index. Software uses byte offsets.
block()
    set(headers "")
    set(registers
        COUNT_LO
        COUNT_HI
        COMPARE_LO
        COMPARE_HI
        PENDING
        ENABLE
    )
    set(rtl_header "")
    set(c_header "#pragma once\n")
    foreach(name IN LISTS registers)
        list(FIND registers "${name}" word)
        math(EXPR offset "4 * ${word}")
        set_property(
            GLOBAL
            APPEND
            PROPERTY DOOM_CPU_RTL_BLOCK.irq_timer.REGISTERS "${name}=${offset}"
        )
        string(APPEND c_header "#define IRQ_TIMER_${name} ${offset}\n")
        string(APPEND rtl_header "localparam [2:0] ${name} = 3'd${word};\n")
    endforeach()
    if(NOT CMAKE_SCRIPT_MODE_FILE)
        set(dir "${PROJECT_BINARY_DIR}/targets/irq-timer")
        file(CONFIGURE OUTPUT "${dir}/irq_timer_regs.h" CONTENT "@c_header@" @ONLY)
        file(CONFIGURE OUTPUT "${dir}/irq_timer_regs.vh" CONTENT "@rtl_header@" @ONLY)
        set(headers HEADERS "${dir}/irq_timer_regs.vh" INCLUDE_DIRS "${dir}")
    endif()
    doom_cpu_add_rtl_block(
        NAME irq_timer
        SOURCES "../../rtl/peripherals/irq_timer/irq_timer.v" ${headers}
    )
endblock()
doom_cpu_add_design(
    NAME irq_timer
    ROOT irq_timer
    TOP irq_timer
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/irq_timer"
)
doom_cpu_add_design_config(DESIGN irq_timer NAME default)
