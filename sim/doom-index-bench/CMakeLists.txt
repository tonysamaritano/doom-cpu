set(profile "DOOM_CPU_SOC.${DOOM_CPU_SIM_CONFIG}")
get_property(rom_size GLOBAL PROPERTY "${profile}.ROM_SIZE")
get_property(sram_base GLOBAL PROPERTY "${profile}.WINDOW.SRAM0.BASE")
get_property(sram_size GLOBAL PROPERTY "${profile}.WINDOW.SRAM0.SIZE")
get_property(texel_size GLOBAL PROPERTY "${profile}.WINDOW.TP0.SIZE")

add_subdirectory(../common common)
add_executable(doom_index_bench main.cpp)
target_compile_definitions(
    doom_index_bench
    PRIVATE
        "RD32I_ROM_SIZE=${rom_size}"
        "RD32I_SRAM_BASE=${sram_base}"
        "RD32I_SRAM_SIZE=${sram_size}"
)
get_property(tp1_size GLOBAL PROPERTY "${profile}.WINDOW.TP1.SIZE")
if(tp1_size)
    target_compile_definitions(doom_index_bench PRIVATE DOOM_INDEX_TP1_METRICS)
endif()
if(texel_size OR tp1_size)
    target_compile_definitions(doom_index_bench PRIVATE DOOM_INDEX_TEXEL_METRICS)
endif()
target_link_libraries(
    doom_index_bench
    PRIVATE ${model_target} $<TARGET_NAME_IF_EXISTS:rd32-sim-window> rd32-sim-io
)
