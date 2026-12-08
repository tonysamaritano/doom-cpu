add_executable(risc_doom_core_test core_test.cpp)
target_link_libraries(risc_doom_core_test PRIVATE risc_doom_core_model)

add_executable(risc_doom_core_random_test random_test.cpp)
target_link_libraries(risc_doom_core_random_test PRIVATE risc_doom_core_model)

get_property(knobs GLOBAL PROPERTY DOOM_CPU_CORE_MICROARCH)
foreach(knob IN LISTS knobs)
    get_property(macro GLOBAL PROPERTY "DOOM_CPU_CORE_MICROARCH.${knob}.DEFINE")
    foreach(define IN LISTS design_DEFINES)
        if(define MATCHES "^${macro}=([0-9]+)$")
            string(TOUPPER "${knob}" test_knob)
            foreach(target IN ITEMS risc_doom_core_test risc_doom_core_random_test)
                target_compile_definitions(${target} PRIVATE "TEST_UARCH_${test_knob}=${CMAKE_MATCH_1}")
            endforeach()
        endif()
    endforeach()
endforeach()
set(test_prefix risc_doom.core)
if(NOT DOOM_CPU_SIM_CONFIG STREQUAL default)
    set(test_prefix risc_doom.core.${DOOM_CPU_SIM_CONFIG})
endif()
foreach(feature IN ITEMS MULDIV DFIX DSPOT DLBUX)
    target_compile_definitions(risc_doom_core_test PRIVATE
        "TEST_${feature}=$<IN_LIST:RISC_DOOM_ENABLE_${feature},${design_DEFINES}>")
endforeach()
set(coverage_dir "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage_dir}")
add_test(NAME ${test_prefix}.programs
    COMMAND risc_doom_core_test "${coverage_dir}/programs.dat")
add_test(NAME ${test_prefix}.random
    COMMAND risc_doom_core_random_test "${coverage_dir}/random.dat")

# The end-to-end programs check control flow. Report raw datapath toggles as
# well, including bits constrained by instruction alignment and the test ROM.
find_package(Python3 REQUIRED COMPONENTS Interpreter)
get_property(core_sources GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.risc_doom_core.SOURCES)
if(NOT RISC_DOOM_ENABLE_MULDIV IN_LIST design_DEFINES
    AND NOT RISC_DOOM_ENABLE_DFIX IN_LIST design_DEFINES)
    # The controller proof establishes that extension issue and held state stay low.
    set(controller ${core_sources})
    list(FILTER controller INCLUDE REGEX "/risc_doom_core[.]v$")
    set(unreachable_points
        --unreachable-point "${controller}" "wire m_can_issue =" expr "(m_issued==1) => 0"
        --unreachable-point "${controller}" "wire ext_accepted =" expr "(ext_valid==1 && ext_ready==1) => 1"
        --unreachable-point "${controller}" "else if (ext_accepted)" branch "if")
endif()
set_tests_properties(${test_prefix}.programs ${test_prefix}.random
    PROPERTIES FIXTURES_SETUP ${test_prefix}.data)
add_test(NAME ${test_prefix}.coverage
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/../../check_coverage.py"
        "${coverage_dir}" "${coverage_dir}/programs.dat" "${coverage_dir}/random.dat"
        --rtl-sources ${core_sources} --report-only-toggle ${unreachable_points})
set_tests_properties(${test_prefix}.coverage PROPERTIES FIXTURES_REQUIRED ${test_prefix}.data)
