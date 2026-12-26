# NuttX maps the board directory in assertion messages. Cover its sibling too.
get_filename_component(common "${CMAKE_CURRENT_SOURCE_DIR}/../common" ABSOLUTE)
target_compile_options(board PRIVATE "-fmacro-prefix-map=${common}=/boards/common")

if(CONFIG_RD32_CONSOLE_TIMER)
    target_sources(board PRIVATE ../common/irq_controller.c ../common/irq_timer.c ../common/tick.c)
endif()
if(CONFIG_ARCH_LOWPUTC)
    target_sources(board PRIVATE ../common/uart.c)
endif()
if(CONFIG_RD32_CONSOLE_SERIAL)
    target_sources(board PRIVATE initialize.c ../common/serial.c)
endif()
