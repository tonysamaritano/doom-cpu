include_guard(GLOBAL)
include(ExternalProject)

# Pin the controller and its simulation models together. Only the three RTL
# files below enter synthesis. No example constraints or bitstreams are used.
block()
    set(revision 8421f916c76f165d271704ad088f4a0ca7e4e3ca)
    set(source "${DOOM_CPU_TOOLCHAIN_DIR}/uberddr3/src/uberddr3/rtl")
    set(controller "${source}/ddr3_controller.v")
    set(phy "${source}/ddr3_phy.v" "${source}/ddr3_top.v")
    ExternalProject_Add(
        uberddr3
        EXCLUDE_FROM_ALL TRUE
        PREFIX "${DOOM_CPU_TOOLCHAIN_DIR}/uberddr3"
        URL "https://codeload.github.com/AngeloJacobo/UberDDR3/tar.gz/${revision}"
        DOWNLOAD_DIR "${DOOM_CPU_DOWNLOAD_DIR}"
        DOWNLOAD_NAME uberddr3-8421f916.tar.gz
        URL_HASH SHA256=d90c4813643e9934274310f0792c53bdd502d8e822e850c64ab64785b6b75b37
        CONFIGURE_COMMAND ""
        BUILD_COMMAND ""
        BUILD_BYPRODUCTS "${controller}" ${phy}
        INSTALL_COMMAND ""
    )
    # Instruction 21 is just the idle window. The unmodified sequencer
    # issues REF up to 8.196 us apart under mixed traffic. Leave 50 clocks
    # (600 ns) for its other states and check the actual gap at the pins.
    find_program(DOOM_CPU_PATCH patch REQUIRED)
    set(patch "${CMAKE_CURRENT_LIST_DIR}/xc7-ddr3-refresh.patch")
    set(prepared "${PROJECT_BINARY_DIR}/targets/xc7-ddr3/ddr3_controller.v")
    add_custom_command(
        OUTPUT "${prepared}"
        COMMAND "${CMAKE_COMMAND}" -E make_directory "${PROJECT_BINARY_DIR}/targets/xc7-ddr3"
        COMMAND
            "${DOOM_CPU_PATCH}" -f -F 0 -r "${prepared}.rej" -o "${prepared}.tmp" -i "${patch}"
            "${controller}"
        COMMAND "${CMAKE_COMMAND}" -E rename "${prepared}.tmp" "${prepared}"
        DEPENDS uberddr3 "${controller}" "${patch}"
        VERBATIM
    )
    doom_cpu_add_rtl_block(NAME uberddr3 SOURCES "${prepared}" ${phy})
endblock()

doom_cpu_add_rtl_block(NAME xc7_ddr3 SOURCES "../../rtl/boards/xc7_ddr3.v" DEPENDS uberddr3)
doom_cpu_add_design(NAME xc7_ddr3 ROOT xc7_ddr3 TOP xc7_ddr3 HDL verilog-2005)
doom_cpu_add_design_config(DESIGN xc7_ddr3 NAME default)
