include_guard(GLOBAL)
include(ExternalProject)

# verilate() runs its compiler at configure time. Configure the consumer only
# after the locally built toolchain has finished installing.
block()
    ExternalProject_Get_Property(verilator INSTALL_DIR)
    set(example_build_dir "${PROJECT_BINARY_DIR}/examples/pong")
    if(APPLE)
        set(native_viewer_args
            "-DCMAKE_OBJCXX_COMPILER:FILEPATH=${CMAKE_CXX_COMPILER}"
            "-DCMAKE_OSX_SYSROOT:STRING=${CMAKE_OSX_SYSROOT}"
        )
    endif()
    ExternalProject_Add(pong
        DEPENDS verilator
        SOURCE_DIR "${PROJECT_SOURCE_DIR}/cmake/examples/pong"
        BINARY_DIR "${example_build_dir}"
        PREFIX "${PROJECT_BINARY_DIR}/examples/pong-bootstrap"
        CMAKE_ARGS
            "-DDOOM_CPU_SOURCE_DIR:PATH=${PROJECT_SOURCE_DIR}"
            "-Dverilator_DIR:PATH=${INSTALL_DIR}"
            "-DCMAKE_CXX_COMPILER:FILEPATH=${CMAKE_CXX_COMPILER}"
            ${native_viewer_args}
            "-DCMAKE_BUILD_TYPE:STRING=Release"
            "-DBUILD_TESTING:BOOL=${BUILD_TESTING}"
        BUILD_ALWAYS TRUE
        INSTALL_COMMAND ""
    )
    if(BUILD_TESTING)
        file(WRITE "${PROJECT_BINARY_DIR}/PongTests.cmake" "subdirs(\"examples/pong\")\n")
        set_property(DIRECTORY APPEND PROPERTY TEST_INCLUDE_FILES "${PROJECT_BINARY_DIR}/PongTests.cmake")
    endif()
endblock()
