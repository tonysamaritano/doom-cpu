target_sources(
    arch
    PRIVATE
        src/${CONFIG_ARCH_CHIP}/idle.c
        src/control.S
        src/context.c
        src/dispatch.c
        src/dump.c
        src/exit.S
        src/heap.c
        src/initialize.c
        src/stack.c
        src/start.S
        src/trap.S
)
if(CONFIG_ENABLE_ALL_SIGNALS)
    target_sources(arch PRIVATE src/signal.c)
endif()
