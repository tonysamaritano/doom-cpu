cmake_minimum_required(VERSION 3.28)
project(test_mapped_memory_declarations NONE)
set(cmake_dir "${CMAKE_CURRENT_LIST_DIR}/../../../cmake")
include("${cmake_dir}/Design.cmake")
include("${cmake_dir}/designs/InstructionCache.cmake")
include("${cmake_dir}/designs/TexelColormapCache.cmake")
include("${cmake_dir}/flows/OpenRoadHandoff.cmake")

if(CASE STREQUAL "unbound")
    doom_cpu_add_synthesis(
        unbound-bank
        DESIGN texel_colormap_cache
        CONFIG default
        PLATFORM nangate45
    )
elseif(CASE STREQUAL "unbound-second")
    set(platform_dir "${cmake_dir}/platforms/nangate45")
    include("${cmake_dir}/platforms/Platform.cmake")
    doom_cpu_bind_memory_macro(
        nangate45
        instruction_cache_bank
        MAP "${platform_dir}/cache-bank.v"
        LIBERTY unused.lib
        LEF unused.lef
    )
    doom_cpu_add_design_config(DESIGN instruction_cache NAME dual DEPENDS texel_colormap_cache)
    doom_cpu_add_synthesis(dual-bank DESIGN instruction_cache CONFIG dual PLATFORM nangate45)
else()
    message(FATAL_ERROR "Unknown declaration test '${CASE}'")
endif()
