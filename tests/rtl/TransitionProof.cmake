include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/../../cmake/flows/Proof.cmake")

function(doom_cpu_add_transition_proof module comment)
    string(REPLACE "_" "-" name "${module}")
    set(dir "${PROJECT_BINARY_DIR}/targets/${name}-proof")
    get_property(source GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.${module}.SOURCES)
    get_property(headers GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.${module}.HEADERS)
    get_property(includes GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.${module}.INCLUDE_DIRS)
    list(TRANSFORM includes PREPEND "-I")
    list(JOIN includes " " flags)
    set(properties "${CMAKE_CURRENT_LIST_DIR}/${module}_properties.svh")

    # Inspect internal registers in the proof copy only.
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${source}")
    file(READ "${source}" rtl)
    string(REGEX REPLACE "\nendmodule[ \t\r\n]*$" "" body "${rtl}")
    if(body STREQUAL rtl OR body MATCHES "endmodule")
        message(FATAL_ERROR "Expected a single ${module} module ending in endmodule")
    endif()
    file(
        CONFIGURE
        OUTPUT "${dir}/${module}.sv"
        CONTENT
            "@body@
`include \"@properties@\"
endmodule
"
        @ONLY
    )
    set(check
        "hierarchy -check -top ${module}
proc
async2sync
chformal -lower
memory_map
opt
check -assert
select -assert-any t:\$assert
# Start with arbitrary state, check the next edge, then observe the
# registered assertions produced by async2sync.
sat -verify -prove-asserts -seq 3 -timeout 30
"
    )
    set(script
        "read_verilog -formal -sv ${flags} \"${dir}/${module}.sv\"\ndesign -save rtl\n${check}"
    )
    foreach(variant IN LISTS ARGN)
        string(REPLACE "=" " " setting "${variant}")
        string(APPEND script "design -load rtl\nchparam -set ${setting} ${module}\n${check}")
    endforeach()
    file(CONFIGURE OUTPUT "${dir}/run.ys" CONTENT "@script@" @ONLY)
    doom_cpu_add_yosys_proof(
        "${name}-proof"
        "${module}.proof"
        "${dir}/run.ys"
        DEPENDS "${source}" ${headers} "${dir}/${module}.sv" "${properties}"
        COMMENT "${comment}"
    )
endfunction()
