if(CONFIG_RD32_CONSOLE_TIMER)
    target_sources(board PRIVATE ../common/irq_timer.c)
endif()
