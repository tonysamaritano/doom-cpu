include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/../../cmake/flows/Proof.cmake")

function(doom_cpu_add_transition_proof module comment)
    cmake_parse_arguments(PARSE_ARGV 2 proof "INDUCT" "NAME" "SCOPED_PROPERTIES;PARAMETERS")
    if(NOT proof_NAME)
        set(proof_NAME "${module}")
    endif()
    string(REPLACE "_" "-" name "${proof_NAME}")
    set(dir "${PROJECT_BINARY_DIR}/targets/${name}-proof")
    get_property(sources GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.${module}.SOURCES)
    get_property(headers GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.${module}.HEADERS)
    get_property(includes GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.${module}.INCLUDE_DIRS)
    list(TRANSFORM includes PREPEND "-I")
    list(JOIN includes " " flags)
    # Inspect each module's internal registers in the proof copy only.
    # Check submodule assertions with the actual wiring of every instance.
    # Yosys needs assertions on generate-local state in the owning scope.
    set(properties ${proof_SCOPED_PROPERTIES})
    if(properties)
        list(TRANSFORM properties PREPEND "${CMAKE_CURRENT_LIST_DIR}/")
        string(TOUPPER "${module}" prefix)
        string(APPEND flags " -D${prefix}_FORMAL -I${CMAKE_CURRENT_LIST_DIR}")
    endif()
    set(model "")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS ${sources})
    foreach(source IN LISTS sources)
        cmake_path(GET source STEM unit)
        file(READ "${source}" rtl)
        string(REGEX REPLACE "\nendmodule[ \t\r\n]*$" "" body "${rtl}")
        if(body STREQUAL rtl OR body MATCHES "endmodule")
            message(FATAL_ERROR "Expected a single ${unit} module ending in endmodule")
        endif()
        set(checks "${CMAKE_CURRENT_LIST_DIR}/${unit}_properties.svh")
        list(APPEND properties "${checks}")
        string(APPEND model "${body}\n`include \"${checks}\"\nendmodule\n")
    endforeach()
    file(CONFIGURE OUTPUT "${dir}/${module}.sv" CONTENT "@model@" @ONLY)
    set(check
        "hierarchy -check -top ${module}
proc
flatten
async2sync
chformal -lower
memory_map
opt
check -assert
select -assert-any t:\$assert
# Registers start at their initial value or, if unspecified, in any state.
# Check startup, the next edge and the registered assertions from async2sync.
sat -verify -prove-asserts -seq 3 -timeout 30
"
    )
    if(proof_INDUCT)
        # Induction alone can miss a bad initial bit that recovers on the first edge.
        string(
            APPEND check
            "sat -verify -prove-asserts -seq 3 -tempinduct -maxsteps 4 -timeout 30\n"
        )
    endif()
    set(script "read_verilog -formal -sv ${flags} \"${dir}/${module}.sv\"\n")
    foreach(parameter IN LISTS proof_PARAMETERS)
        string(REPLACE "=" " " setting "${parameter}")
        string(APPEND script "chparam -set ${setting} ${module}\n")
    endforeach()
    string(APPEND script "design -save rtl\n${check}")
    foreach(variant IN LISTS proof_UNPARSED_ARGUMENTS)
        string(REPLACE "=" " " setting "${variant}")
        string(APPEND script "design -load rtl\nchparam -set ${setting} ${module}\n${check}")
    endforeach()
    file(CONFIGURE OUTPUT "${dir}/run.ys" CONTENT "@script@" @ONLY)
    doom_cpu_add_yosys_proof(
        "${name}-proof"
        "${proof_NAME}.proof"
        "${dir}/run.ys"
        DEPENDS ${sources} ${headers} "${dir}/${module}.sv" ${properties}
        COMMENT "${comment}"
    )
endfunction()
