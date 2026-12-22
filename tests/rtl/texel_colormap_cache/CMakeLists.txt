find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_executable(texel_colormap_cache_test cache_test.cpp)
target_link_libraries(texel_colormap_cache_test PRIVATE texel_colormap_cache_model)
set(coverage "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage}")
foreach(case IN ITEMS lru snoop stream)
    add_test(
        NAME texel_colormap_cache.${case}
        COMMAND texel_colormap_cache_test ${case} "${coverage}/${case}.dat"
    )
    set_tests_properties(
        texel_colormap_cache.${case}
        PROPERTIES FIXTURES_SETUP texel_colormap_coverage
    )
endforeach()
add_test(
    NAME texel_colormap_cache.coverage
    COMMAND
        "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_LIST_DIR}/../check_coverage.py" "${coverage}"
        "${coverage}/lru.dat" "${coverage}/snoop.dat" "${coverage}/stream.dat" --rtl-sources
        ${design_SOURCES}
        # cache_state_encoding proves that the invalid state has no incoming path.
        --unreachable-point
        "${CMAKE_CURRENT_LIST_DIR}/../../../rtl/peripherals/texel/texel_colormap_cache.v"
        "Defensive recovery for invalid cache state encoding." line case
)
set_tests_properties(
    texel_colormap_cache.coverage
    PROPERTIES FIXTURES_REQUIRED "texel_colormap_coverage;texel_pipeline_proven_coverage"
)
