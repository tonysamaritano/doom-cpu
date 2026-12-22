include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/Platform.cmake")

function(doom_cpu_nangate45)
    doom_cpu_add_platform(nangate45 "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/nangate45/assets.cmake")
    return(
        PROPAGATE
            DOOM_CPU_NANGATE45_LIBERTY
            DOOM_CPU_NANGATE45_TECH_LEF
            DOOM_CPU_NANGATE45_CELL_LEF
            DOOM_CPU_NANGATE45_LEFS
            DOOM_CPU_NANGATE45_ASSETS
    )
endfunction()
