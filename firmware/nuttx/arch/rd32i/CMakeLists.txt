target_sources(
    arch
    PRIVATE src/${CONFIG_ARCH_CHIP}/idle.c src/control.S src/context.c src/heap.c src/start.S
)
