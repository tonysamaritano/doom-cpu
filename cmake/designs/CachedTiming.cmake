# Reference operating point shared by the cached system, simulator and board.
# The board wrapper alone derives PLL settings.
include_guard(GLOBAL)
set(CACHED_BAUD 500000)
set(CACHED_CONSOLE_RX_DEPTH 64)
set(CACHED_CPU_MHZ 65)
math(EXPR CACHED_CPU_HZ "${CACHED_CPU_MHZ} * 1000000")
set(CACHED_GFX_MHZ 25)
set(CACHED_MEMORY_PERIOD_NS 12)
