add_library(doom-poc STATIC doom_poc.c)
target_include_directories(doom-poc PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")
target_compile_features(doom-poc PUBLIC c_std_99)
set_target_properties(
    doom-poc
    PROPERTIES ARCHIVE_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/doom-poc"
)

if(BUILD_TESTING)
    add_executable(doom-poc-test EXCLUDE_FROM_ALL "${PROJECT_SOURCE_DIR}/tests/software/doom_poc.c")
    target_link_libraries(doom-poc-test PRIVATE doom-poc)
    set_target_properties(
        doom-poc-test
        PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/doom-poc-test"
    )
    add_test(NAME doom_poc.wall_column COMMAND doom-poc-test)
    set_property(TEST doom_poc.wall_column PROPERTY LABELS host)
endif()
