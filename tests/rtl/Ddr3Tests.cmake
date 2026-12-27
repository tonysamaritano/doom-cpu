# Both checks compile the same pinned sources that enter the board bitstream.
# CTest runs them from scratch, without a programmer or an FPGA database.
include("${PROJECT_SOURCE_DIR}/cmake/flows/simulation/VerilatorOptions.cmake")
block()
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    ExternalProject_Get_Property(verilator INSTALL_DIR)
    set(verilator "${INSTALL_DIR}/bin/verilator")
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(cells "${INSTALL_DIR}/share/yosys/xilinx")
    ExternalProject_Get_Property(iverilog INSTALL_DIR)
    ExternalProject_Get_Property(uberddr3 SOURCE_DIR)
    set(sim "${PROJECT_BINARY_DIR}/targets/ddr3-controller-sim")
    set(full "${PROJECT_BINARY_DIR}/targets/check-ddr3-startup")
    set(lint "${PROJECT_BINARY_DIR}/targets/ddr3-lint")
    file(MAKE_DIRECTORY "${sim}" "${full}" "${lint}")
    doom_cpu_resolve_design(arty_a7_ddr3 default board)
    doom_cpu_resolve_design(xc7_ddr3 default controller)
    add_custom_target(ddr3-controller-test-inputs DEPENDS ${controller_SOURCES})
    add_dependencies(ddr3-controller-test-inputs iverilog uberddr3 verilator yosys)
    doom_cpu_verilator_options(board options)
    add_test(
        NAME ddr3_controller.lint
        COMMAND
            "${verilator}" --lint-only -Wall --timescale 1ps/1ps ${options} --top-module
            "${board_TOP}" --Mdir "${lint}" "${CMAKE_CURRENT_LIST_DIR}/ddr3_lint/third_party.vlt" -v
            "${cells}/cells_sim.v" -v "${cells}/cells_xtra.v" ${board_SOURCES}
        WORKING_DIRECTORY "${lint}"
    )
    set(runner "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/ddr3_controller/run.py")
    set(inputs "${INSTALL_DIR}/bin" "${SOURCE_DIR}" ${controller_SOURCES})
    add_test(NAME ddr3_controller.pins COMMAND ${runner} ${inputs} WORKING_DIRECTORY "${sim}")
    set_tests_properties(ddr3_controller.pins ddr3_controller.lint PROPERTIES LABELS ddr3)
    set_property(TEST ddr3_controller.lint APPEND PROPERTY LABELS arty-ci)
    # The pin simulation also builds Icarus from source, outside the CI tool set.
    set_property(TEST ddr3_controller.pins APPEND PROPERTY LABELS local-only)
    set_tests_properties(ddr3_controller.pins PROPERTIES TIMEOUT 120)
    # Simulating all 700 us of DDR3 power-up can take several minutes.
    add_custom_target(
        check-ddr3-startup
        COMMAND ${runner} --full ${inputs}
        DEPENDS iverilog uberddr3 ${controller_SOURCES}
        WORKING_DIRECTORY "${full}"
        VERBATIM
    )
endblock()
