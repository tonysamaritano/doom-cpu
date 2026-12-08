include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/Platform.cmake")

function(doom_cpu_nangate45)
    doom_cpu_add_platform(nangate45 "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/nangate45/assets.cmake")
    return(PROPAGATE DOOM_CPU_NANGATE45_LIBERTY DOOM_CPU_NANGATE45_TECH_LEF
        DOOM_CPU_NANGATE45_CELL_LEF DOOM_CPU_NANGATE45_LEFS DOOM_CPU_NANGATE45_ASSETS)
endfunction()

function(doom_cpu_add_nangate45_core_synthesis target config)
    doom_cpu_resolve_design(risc_doom_core "${config}" core)
    get_property(cache_sources GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.instruction_cache.SOURCES)
    set(mapping "")
    foreach(source IN LISTS cache_sources)
        if(source IN_LIST core_SOURCES)
            set(mapping
                MACRO_LIBERTY "${DOOM_CPU_CACHE45_MACRO_LIB}"
                MACRO_LEF "${DOOM_CPU_CACHE45_MACRO_LEF}"
                MEMORY_MAP "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/nangate45/cache-bank.v")
            break()
        endif()
    endforeach()
    doom_cpu_add_synthesis("${target}" DESIGN risc_doom_core CONFIG "${config}" PLATFORM nangate45 ${mapping})
endfunction()
