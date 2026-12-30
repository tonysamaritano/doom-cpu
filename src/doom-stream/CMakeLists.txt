# The client is optional. Decoder and control tests have no SDL dependency.
find_package(SDL2 QUIET CONFIG)
if(TARGET SDL2::SDL2)
    add_executable(doom-stream EXCLUDE_FROM_ALL client.cpp)
    target_compile_features(doom-stream PRIVATE cxx_std_17)
    target_link_libraries(doom-stream PRIVATE SDL2::SDL2)
endif()

if(BUILD_TESTING)
    add_executable(
        doom-stream-test
        EXCLUDE_FROM_ALL
        "${PROJECT_SOURCE_DIR}/tests/software/stream.cpp"
    )
    target_include_directories(doom-stream-test PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}")
    target_compile_features(doom-stream-test PRIVATE cxx_std_17)
    add_test(NAME doom_stream.protocol COMMAND doom-stream-test)
    set_property(TEST doom_stream.protocol PROPERTY LABELS host)
    find_program(STREAM_NODE node)
    # The hosted media lane requires Node. A missing runtime must fail
    # that lane instead of silently dropping the browser test.
    if(DOOM_CPU_MEDIA OR STREAM_NODE)
        add_test(
            NAME doom_stream.heartbeat
            COMMAND node "${PROJECT_SOURCE_DIR}/tests/software/stream_heartbeat.mjs"
        )
        set_property(TEST doom_stream.heartbeat PROPERTY LABELS host)
    endif()
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    set(viewer_test
        "${Python3_EXECUTABLE}"
        -I
        -B
        "${PROJECT_SOURCE_DIR}/tests/software/stream_viewer.py"
    )
    add_test(NAME doom_stream.relay COMMAND ${viewer_test})
    set_property(TEST doom_stream.relay PROPERTY LABELS host)
    if(TARGET doom-stream)
        add_dependencies(doom-stream-test doom-stream)
        add_test(NAME doom_stream.viewer COMMAND ${viewer_test} "$<TARGET_FILE:doom-stream>")
        set_property(TEST doom_stream.viewer PROPERTY LABELS host)
    endif()
endif()
