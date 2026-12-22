set(constraints "${CMAKE_CURRENT_LIST_DIR}/rd32imd-tp1-chip.sdc")
set(floorplan "${CMAKE_CURRENT_LIST_DIR}/rd32imd-tp1-chip-floorplan.tcl")
set(die_area "0 0 2600 2600")
set(core_area "150 150 2450 2450")
set(placement_density 0.60)
set(signal_routing_layers metal2-metal8)
set(route_threads 6)
set(macro_master fakeram45_1024x32)
set(silicon_art
    --logo
    "${PROJECT_SOURCE_DIR}/cmake/platforms/nangate45/artwork/rd32imd-tp1-revision-1.0.svg"
    --width-px
    184
)
