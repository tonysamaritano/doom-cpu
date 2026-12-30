include_guard(GLOBAL)
include(ExternalProject)

function(doom_cpu_add_simulation target)
    cmake_parse_arguments(PARSE_ARGV 1 SIM "" "DESIGN;CONFIG;APP;ROM;RTL_CI_EXCLUDE" "")
    if(DEFINED SIM_UNPARSED_ARGUMENTS OR DEFINED SIM_KEYWORDS_MISSING_VALUES)
        message(FATAL_ERROR "Invalid simulation target declaration for '${target}'")
    endif()
    doom_cpu_resolve_design("${SIM_DESIGN}" "${SIM_CONFIG}" design)
    if("RTL_CI_EXCLUDE" IN_LIST ARGN)
        string(STRIP "${SIM_RTL_CI_EXCLUDE}" SIM_RTL_CI_EXCLUDE)
        if(SIM_RTL_CI_EXCLUDE STREQUAL "" OR NOT design_SIM_TESTS)
            message(FATAL_ERROR "${target} needs a test suite and a reason for RTL_CI_EXCLUDE")
        endif()
    endif()
    if(SIM_APP)
        cmake_path(ABSOLUTE_PATH SIM_APP BASE_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}" NORMALIZE)
    endif()
    set(sim_build_dir "${PROJECT_BINARY_DIR}/targets/${target}")

    if(APPLE)
        set(sdk_arg "-DCMAKE_OSX_SYSROOT:STRING=${CMAKE_OSX_SYSROOT}")
    endif()
    if(SIM_ROM)
        get_target_property(rom_profile ${SIM_ROM} DOOM_CPU_CONFIG)
        if(NOT rom_profile STREQUAL design_ROM_PROFILE)
            message(FATAL_ERROR "${SIM_ROM} targets ${rom_profile}, expected ${design_ROM_PROFILE}")
        endif()
        if(BUILD_TESTING AND design_SIM_TESTS)
            get_target_property(mem ${SIM_ROM} DOOM_CPU_MEM)
            cmake_path(GET mem PARENT_PATH rom_dir)
            set(rom_arg "-DDOOM_CPU_SIM_ROM_DIR:PATH=${rom_dir}")
        endif()
    endif()
    ExternalProject_Get_Property(verilator INSTALL_DIR)
    # verilate() runs at configure time, after the pinned Verilator is installed.
    set(model_cache "")
    foreach(setting IN LISTS design_SIM_CACHE)
        list(APPEND model_cache "-D${setting}:STRING=${${setting}}")
    endforeach()
    ExternalProject_Add(
        ${target}
        EXCLUDE_FROM_ALL TRUE
        DEPENDS verilator
        SOURCE_DIR "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/simulation"
        BINARY_DIR "${sim_build_dir}"
        PREFIX "${PROJECT_BINARY_DIR}/sim-bootstrap/${target}"
        CMAKE_ARGS
            ${model_cache} "-DDOOM_CPU_SIM_MANIFEST:FILEPATH=${design_MANIFEST}"
            "-DDOOM_CPU_SIM_DESIGN:STRING=${SIM_DESIGN}"
            "-DDOOM_CPU_SIM_CONFIG:STRING=${SIM_CONFIG}" "-DDOOM_CPU_SIM_APP:PATH=${SIM_APP}"
            "-Dverilator_DIR:PATH=${INSTALL_DIR}" ${rom_arg}
            "-DCMAKE_CXX_COMPILER:FILEPATH=${CMAKE_CXX_COMPILER}" ${sdk_arg}
            "-DCMAKE_BUILD_TYPE:STRING=Release" "-DBUILD_TESTING:BOOL=${BUILD_TESTING}"
        BUILD_ALWAYS TRUE
        INSTALL_COMMAND ""
    )

    set_property(TARGET ${target} PROPERTY DOOM_CPU_SIM_CONFIG "${SIM_CONFIG}")

    # Reconfigure before Ninja tries to regenerate a model with old RTL flags.
    set(model_inputs "${PROJECT_BINARY_DIR}/sim-bootstrap/${target}/model-inputs.txt")
    set(resolved "SIM_CACHE=${model_cache}\n")
    foreach(
        field
        IN
        ITEMS
            TOP
            HDL
            SOURCES
            HEADERS
            INCLUDE_DIRS
            DEFINES
            PARAMETERS
            SIM_TESTS
            SIM_VIEWER
            SIM_APP
            SIM_PROBES
    )
        string(APPEND resolved "${field}=${design_${field}}\n")
    endforeach()
    file(CONFIGURE OUTPUT "${model_inputs}" CONTENT "@resolved@" @ONLY)
    set_property(TARGET ${target} PROPERTY DOOM_CPU_MODEL_INPUTS "${model_inputs}")
    # The sub-build generates its own register headers. When a definition
    # changes in place, refresh them before Verilator sees RTL using it.
    ExternalProject_Add_StepDependencies(${target} configure "${model_inputs}" ${design_HEADERS})

    if(BUILD_TESTING AND SIM_ROM)
        add_dependencies(${target} ${SIM_ROM})
    endif()
    if(BUILD_TESTING AND design_SIM_TESTS)
        if(SIM_ROM)
            set(SIM_RTL_CI_EXCLUDE "requires firmware target ${SIM_ROM}")
        endif()
        if(DEFINED SIM_RTL_CI_EXCLUDE)
            message(STATUS "RTL CI excludes ${target}: ${SIM_RTL_CI_EXCLUDE}")
        else()
            set_property(GLOBAL APPEND PROPERTY DOOM_CPU_RTL_CI_SIMULATIONS "${target}")
        endif()
    endif()
    if(BUILD_TESTING AND APPLE AND design_SIM_VIEWER)
        message(STATUS "RTL CI excludes ${target}/viewer: requires Metal")
    endif()
    # Discover exactly the nested suites that check-project builds. App-only
    # simulators have no CTest subdirectory to import.
    if(BUILD_TESTING AND (design_SIM_TESTS OR (APPLE AND design_SIM_VIEWER)))
        set_property(GLOBAL APPEND PROPERTY DOOM_CPU_TEST_SIMULATIONS "${target}")
        file(RELATIVE_PATH test_subdir "${PROJECT_BINARY_DIR}" "${sim_build_dir}")
        set(test_include "${PROJECT_BINARY_DIR}/sim-bootstrap/${target}/Tests.cmake")
        file(CONFIGURE OUTPUT "${test_include}" CONTENT "subdirs(\"@test_subdir@\")\n" @ONLY)
        set_property(DIRECTORY APPEND PROPERTY TEST_INCLUDE_FILES "${test_include}")
    endif()
endfunction()
