# Reference operating point shared by the cached system, simulator and board.
# The board wrapper alone derives PLL settings.
include_guard(GLOBAL)
set(CACHED_BAUD 500000)
set(CACHED_CONSOLE_RX_DEPTH 64)
set(CACHED_STREAM_RX_DEPTH 256)
set(CACHED_CONSOLE_RX_TRIGGER 16)
set(CACHED_CONSOLE_TX_DEPTH 32)
set(CACHED_CONSOLE_TX_TRIGGER 8)
set(CACHED_CPU_MHZ 65)
math(EXPR CACHED_CPU_HZ "${CACHED_CPU_MHZ} * 1000000")
math(EXPR CACHED_UART_CLKS_PER_BIT "(${CACHED_CPU_HZ} + ${CACHED_BAUD} / 2) / ${CACHED_BAUD}")
set(CACHED_GFX_MHZ 25)
set(CACHED_MEMORY_PERIOD_NS 12)
