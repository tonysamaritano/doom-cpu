set(constraints "${CMAKE_CURRENT_LIST_DIR}/rd32i-rev1-chip.sdc")
set(floorplan "${CMAKE_CURRENT_LIST_DIR}/rd32i-rev1-chip-floorplan.tcl")
set(die_area "0 0 800 800")
set(core_area "140 140 660 660")
set(placement_density 0.60)
set(route_threads 4)
set(macro_master fakeram45_1024x32)
if(CONFIG STREQUAL "rd32i-rev1-chip")
    set(plaque rd32i-revision-1.0)
else()
    string(REGEX REPLACE "-chip$" "" plaque "${CONFIG}")
endif()
set(silicon_art
    --logo
    "${PROJECT_SOURCE_DIR}/cmake/platforms/nangate45/artwork/${plaque}.svg"
    --width-px
    184
)
