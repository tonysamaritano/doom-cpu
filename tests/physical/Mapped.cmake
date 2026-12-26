# Use the synthesis product directly. OpenROAD, placement and media are downstream.
function(add_mapped_core_test synthesis)
    get_target_property(config ${synthesis} DOOM_CPU_CONFIG)
    get_target_property(netlist ${synthesis} DOOM_CPU_MAPPED_NETLIST)
    get_target_property(platform ${synthesis} DOOM_CPU_PLATFORM)
    string(TOUPPER "${platform}" key)
    set(liberty "${DOOM_CPU_${key}_LIBERTY}")
    set(target "mapped-${config}-${platform}")
    set(out "${PROJECT_BINARY_DIR}/targets/${target}")
    file(MAKE_DIRECTORY "${out}")
    file(
        CONFIGURE
        OUTPUT "${out}/cells.ys"
        CONTENT
            [[
read_liberty -ignore_miss_func "@liberty@"
write_verilog -noattr cells.v
]]
        @ONLY
    )
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(yosys_bin "${INSTALL_DIR}/bin/yosys")
    add_custom_command(
        OUTPUT "${out}/cells.v"
        COMMAND "${yosys_bin}" -Q -q -s cells.ys
        WORKING_DIRECTORY "${out}"
        DEPENDS yosys "${yosys_bin}" "${out}/cells.ys" "${liberty}"
        VERBATIM
    )

    ExternalProject_Get_Property(verilator INSTALL_DIR)
    add_custom_target(
        ${target}
        COMMAND
            "${CMAKE_COMMAND}" -S "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/mapped" -B "${out}" -G
            "${CMAKE_GENERATOR}" "-Dverilator_DIR:PATH=${INSTALL_DIR}"
            "-DCMAKE_CXX_COMPILER:FILEPATH=${CMAKE_CXX_COMPILER}"
            "-DCMAKE_OSX_SYSROOT:STRING=${CMAKE_OSX_SYSROOT}" -DCMAKE_BUILD_TYPE=Release
            "-DDOOM_CPU_MAPPED_MODEL:FILEPATH=${netlist}" "-DDOOM_CPU_SIM_CONFIG:STRING=${config}"
        COMMAND "${CMAKE_COMMAND}" --build "${out}"
        COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${out}" --no-tests=error --output-on-failure
        DEPENDS verilator "${netlist}" "${out}/cells.v"
        USES_TERMINAL
        VERBATIM
    )
    add_dependencies(check-mapped-cores ${target})
endfunction()

add_custom_target(check-mapped-cores)
add_mapped_core_test(risc-doom-core-nangate45-synth)
add_mapped_core_test(risc-doom-core-rd32imd-nangate45-synth)
