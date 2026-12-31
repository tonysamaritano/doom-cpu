include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/Synthesis.cmake")

# Use the same linked image at the board pins and in the mapped netlist.
function(doom_cpu_add_fpga_rom target firmware profile)
    get_target_property(image ${firmware} DOOM_CPU_FIRMWARE_ROM)
    get_target_property(image_profile ${firmware} DOOM_CPU_FIRMWARE_PROFILE)
    if(NOT image_profile STREQUAL profile)
        message(FATAL_ERROR "${firmware} targets ${image_profile}, expected ${profile}")
    endif()
    get_property(size GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.ROM_SIZE")
    set(convert "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/xc7/rom.cmake")
    set(mem "${PROJECT_BINARY_DIR}/targets/${target}/boot.mem")
    add_custom_command(
        OUTPUT "${mem}"
        COMMAND
            "${CMAKE_COMMAND}" "-DINPUT=${image}" "-DOUTPUT=${mem}" "-DSIZE=${size}" -P "${convert}"
        DEPENDS ${firmware} "${image}" "${convert}"
        VERBATIM
    )
    add_custom_target(${target} DEPENDS "${mem}")
    set_target_properties(${target} PROPERTIES DOOM_CPU_MEM "${mem}" DOOM_CPU_CONFIG "${profile}")
endfunction()

function(doom_cpu_add_xc7_synthesis target)
    cmake_parse_arguments(PARSE_ARGV 1 SYNTH "ABC9" "DESIGN;CONFIG;ROM;ABC9_WIRE_PS" "PARTITIONS")
    if(DEFINED SYNTH_UNPARSED_ARGUMENTS OR DEFINED SYNTH_KEYWORDS_MISSING_VALUES)
        message(FATAL_ERROR "Invalid xc7 synthesis declaration for '${target}'")
    endif()
    doom_cpu_resolve_design("${SYNTH_DESIGN}" "${SYNTH_CONFIG}" design)
    set(out "${PROJECT_BINARY_DIR}/targets/${target}")
    doom_cpu_prepare_yosys_sources("${out}" design "${SYNTH_ROM}")
    if(SYNTH_ABC9)
        set(mapping " -abc9")
    endif()
    if(DEFINED SYNTH_ABC9_WIRE_PS)
        if(NOT SYNTH_ABC9 OR NOT SYNTH_ABC9_WIRE_PS MATCHES "^[1-9][0-9]*$")
            message(FATAL_ERROR "ABC9_WIRE_PS needs ABC9 and a positive integer wire delay")
        endif()
        set(wire_cost "scratchpad -set synth_xilinx.abc9.W ${SYNTH_ABC9_WIRE_PS}\n")
    endif()
    # Map unrelated clock domains independently. Otherwise ABC9 can spend
    # the slowest domain's timing budget on every path in the design.
    set(flatten "flatten -noscopeinfo ${design_TOP}")
    set(rejoin "")
    if(SYNTH_PARTITIONS)
        list(TRANSFORM SYNTH_PARTITIONS PREPEND "t:*")
        list(JOIN SYNTH_PARTITIONS " " partitions)
        string(
            CONCAT flatten
            "setattr -set keep_hierarchy 1 ${partitions}\n"
            "flatten -noscopeinfo\n"
            "setattr -unset keep_hierarchy ${partitions}"
        )
        set(rejoin "\nflatten -noscopeinfo ${design_TOP}\nopt_clean")
    endif()
    set(script "${out}/synth.ys")
    configure_file("${CMAKE_CURRENT_FUNCTION_LIST_DIR}/xc7/synth.ys.in" "${script}" @ONLY)
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(netlist "${out}/netlist.json")
    add_custom_command(
        OUTPUT
            "${netlist}"
            "${out}/synthesis.stat.json"
            "${out}/synthesis.log"
            ${rom_output}
            ${prepare_inputs}
        COMMAND "${INSTALL_DIR}/bin/yosys" -Q -q -l synthesis.log -s "${script}"
        WORKING_DIRECTORY "${out}"
        DEPENDS
            yosys
            "${INSTALL_DIR}/bin/yosys"
            "${INSTALL_DIR}/bin/yosys-abc"
            "${script}"
            "${design_MANIFEST}"
            ${design_SOURCES}
            ${design_HEADERS}
            ${config_inputs}
        VERBATIM
    )
    add_custom_target(${target} DEPENDS "${netlist}")
    set_property(TARGET ${target} PROPERTY DOOM_CPU_NETLIST "${netlist}")
endfunction()

function(
    doom_cpu_add_xc7_bitstream
    target
    synthesis
    part
    xdc
    mhz
)
    if(NOT TARGET openxc7)
        add_custom_target(
            ${target}
            COMMAND "${CMAKE_COMMAND}" -E echo "openXC7 requires Apple Silicon or x86-64 Linux"
            COMMAND "${CMAKE_COMMAND}" -E false
        )
        return()
    endif()
    ExternalProject_Get_Property(openxc7 SOURCE_DIR)
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    set(route "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/xc7/route.py")
    set(verify "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/xc7/verify.py")
    set(package "${PROJECT_SOURCE_DIR}/tools/arty/bitstream.py")
    set(bin "${SOURCE_DIR}/bin")
    set(db "${SOURCE_DIR}/share/nextpnr/external/prjxray-db/artix7")
    set(out "${PROJECT_BINARY_DIR}/targets/${target}")
    file(MAKE_DIRECTORY "${out}")
    get_target_property(netlist ${synthesis} DOOM_CPU_NETLIST)
    cmake_path(ABSOLUTE_PATH xdc)
    cmake_parse_arguments(
        PARSE_ARGV 5
        ROUTE
        "ALT_ROUTER_WEIGHTS;TIMING_RIPUP"
        "CONFIGURE_PADS;VERIFY_IO;SEED;TIMING_WEIGHT;CRITICALITY_EXPONENT"
        "CLOCKS;EXTRA_XDC"
    )
    if(ROUTE_UNPARSED_ARGUMENTS OR ROUTE_KEYWORDS_MISSING_VALUES)
        message(FATAL_ERROR "Invalid XC7 route declaration for '${target}'")
    endif()
    set(placement "")
    if(DEFINED ROUTE_SEED)
        list(APPEND placement --seed "${ROUTE_SEED}")
    else()
        set(ROUTE_SEED default)
    endif()
    if(DEFINED ROUTE_TIMING_WEIGHT)
        list(APPEND placement --placer-heap-timingweight "${ROUTE_TIMING_WEIGHT}")
    endif()
    if(DEFINED ROUTE_CRITICALITY_EXPONENT)
        list(APPEND placement --placer-heap-critexp "${ROUTE_CRITICALITY_EXPONENT}")
    endif()
    if(ROUTE_ALT_ROUTER_WEIGHTS)
        list(APPEND placement --router2-alt-weights)
    endif()
    if(ROUTE_TIMING_RIPUP)
        list(APPEND placement --tmg-ripup)
    endif()
    set(clock_args "${mhz}")
    if(ROUTE_CLOCKS)
        set(clock_args ${ROUTE_CLOCKS})
    endif()
    if(ROUTE_VERIFY_IO)
        cmake_path(ABSOLUTE_PATH ROUTE_VERIFY_IO)
        set(verify_io
            COMMAND
            "${Python3_EXECUTABLE}"
            -B
            "${ROUTE_VERIFY_IO}"
            ${ROUTE_CLOCKS}
        )
    endif()
    if(ROUTE_EXTRA_XDC)
        set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${xdc}")
        file(READ "${xdc}" base)
        set(extra "")
        foreach(path IN LISTS ROUTE_EXTRA_XDC)
            cmake_path(ABSOLUTE_PATH path)
            set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${path}")
            file(READ "${path}" constraints)
            if(extra)
                string(APPEND extra "\n")
            endif()
            string(APPEND extra "${constraints}")
        endforeach()
        set(xdc "${out}/combined.xdc")
        file(CONFIGURE OUTPUT "${xdc}" CONTENT "@base@\n@extra@" @ONLY)
    endif()
    add_custom_command(
        OUTPUT "${out}/design.fasm" "${out}/route.json" "${out}/route.log"
        COMMAND
            "${Python3_EXECUTABLE}" -B "${route}" "${bin}/nextpnr-xilinx" ${placement} --device
            "${part}" --json "${netlist}" --freq "${mhz}" -o "xdc=${xdc}" -o fasm=design.fasm
            --report route.json --log route.log --quiet
        WORKING_DIRECTORY "${out}"
        DEPENDS
            openxc7
            ${synthesis}
            "${route}"
            "${netlist}"
            "${xdc}"
            "${SOURCE_DIR}/BUILD-INFO.json"
        VERBATIM
    )
    set(frames design.frames)
    if(ROUTE_CONFIGURE_PADS)
        cmake_path(ABSOLUTE_PATH ROUTE_CONFIGURE_PADS)
        set(frames digital.frames)
        set(pad_frames "${out}/digital.frames")
        set(configure_pads
            COMMAND
            "${Python3_EXECUTABLE}"
            -B
            "${ROUTE_CONFIGURE_PADS}"
            "${db}"
        )
    endif()
    add_custom_command(
        OUTPUT "${out}/${target}.bit" "${out}/image.json"
        BYPRODUCTS "${out}/design.frames" "${out}/decoded.frames" ${pad_frames} ${verify_io}
        COMMAND
            "${bin}/fasm2frames" --part "${part}" --db-root "${db}" design.fasm "${frames}"
            ${configure_pads}
        COMMAND
            "${bin}/xc7frames2bit" --part_file "${db}/${part}/part.yaml" --part_name "${part}"
            --frm_file design.frames --output_file "${target}.tmp.bit"
        COMMAND
            "${bin}/bitread" --part_file "${db}/${part}/part.yaml" -o decoded.frames
            "${target}.tmp.bit"
        COMMAND "${Python3_EXECUTABLE}" -B "${verify}" ${clock_args}
        COMMAND
            "${Python3_EXECUTABLE}" -B "${package}" "${target}.tmp.bit" "${target}" "${part}"
            "${ROUTE_SEED}" "${netlist}"
        COMMAND "${CMAKE_COMMAND}" -E rename "${target}.tmp.bit" "${target}.bit"
        WORKING_DIRECTORY "${out}"
        DEPENDS
            openxc7
            "${out}/design.fasm"
            "${out}/route.json"
            "${verify}"
            "${package}"
            ${ROUTE_VERIFY_IO}
            ${ROUTE_CONFIGURE_PADS}
            "${SOURCE_DIR}/BUILD-INFO.json"
        VERBATIM
    )
    add_custom_target(${target} DEPENDS "${out}/${target}.bit" "${out}/image.json")
endfunction()
