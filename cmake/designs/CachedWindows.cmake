include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/../Soc.cmake")

# Capacity is a property of the physical port (byte address bits), independent
# of the region assigned to it. Only RAM ports are safe for early loads.
function(_doom_cpu_cached_port id block bits)
    cmake_parse_arguments(
        PARSE_ARGV 3
        PORT
        "NO_FAULT"
        "PREFIX;ENABLED_BY;DISABLED_BY;IMPLEMENTATION"
        ""
    )
    if(PORT_UNPARSED_ARGUMENTS)
        message(FATAL_ERROR "Invalid cached port '${id}'")
    endif()
    set(key "DOOM_CPU_SOC_RTL_INSTANCE.arty_e1m1_soc.${id}")
    set_property(GLOBAL APPEND PROPERTY DOOM_CPU_CACHED_PORTS "${id}")
    set_property(GLOBAL PROPERTY "${key}.BLOCK" "${block}")
    foreach(field IN ITEMS PREFIX ENABLED_BY DISABLED_BY IMPLEMENTATION)
        set_property(GLOBAL PROPERTY "${key}.${field}" "${PORT_${field}}")
    endforeach()
    set_property(GLOBAL PROPERTY "${key}.BITS" "${bits}")
    set_property(GLOBAL PROPERTY "${key}.NO_FAULT" "${PORT_NO_FAULT}")
endfunction()
_doom_cpu_cached_port(rom0 external_rom 14 IMPLEMENTATION arty_e1m1_soc)
_doom_cpu_cached_port(sram0 sram 16 NO_FAULT)
_doom_cpu_cached_port(graphics sram 18 NO_FAULT)
_doom_cpu_cached_port(ddr arty_cache 28 NO_FAULT)
_doom_cpu_cached_port(uart0 uart 3 PREFIX UART)
_doom_cpu_cached_port(tp1 texel_pipeline_v1 6 DISABLED_BY ENABLE_TP1=0)
_doom_cpu_cached_port(perf arty_perf 5)
_doom_cpu_cached_port(lcd pico_lcd 4 ENABLED_BY ENABLE_LCD=1)

# Both cached variants share the same physical layout. The optional LCD
# has a reserved address, which decodes as a hole when disabled.
function(doom_cpu_cached_windows name)
    doom_cpu_validate_windows("${name}" ${ARGN})
    get_property(required GLOBAL PROPERTY DOOM_CPU_CACHED_PORTS)
    set(header "// Generated from the ${name} hardware map.\n")
    foreach(instance IN LISTS ARGN)
        set(key "DOOM_CPU_MMIO.${instance}")
        get_property(port GLOBAL PROPERTY "${key}.RTL_INSTANCE")
        get_property(block GLOBAL PROPERTY "${key}.BLOCK")
        get_property(
            expected
            GLOBAL
            PROPERTY "DOOM_CPU_SOC_RTL_INSTANCE.arty_e1m1_soc.${port}.BLOCK"
        )
        if(NOT expected OR NOT port IN_LIST required)
            message(FATAL_ERROR "Unsupported cached port '${port}' in '${name}'")
        endif()
        if(NOT block STREQUAL expected)
            message(FATAL_ERROR "Cached port '${port}' requires '${expected}', got '${block}'")
        endif()
        list(REMOVE_ITEM required "${port}")
        get_property(bits GLOBAL PROPERTY "DOOM_CPU_SOC_RTL_INSTANCE.arty_e1m1_soc.${port}.BITS")
        get_property(
            safe
            GLOBAL
            PROPERTY "DOOM_CPU_SOC_RTL_INSTANCE.arty_e1m1_soc.${port}.NO_FAULT"
        )
        get_property(first GLOBAL PROPERTY "${key}.FIRST")
        get_property(last GLOBAL PROPERTY "${key}.LAST")
        math(EXPR size "${last} - ${first} + 1")
        math(EXPR capacity "1 << ${bits}")
        if(NOT size EQUAL capacity)
            message(FATAL_ERROR "Cached port '${port}' requires ${capacity} bytes, got ${size}")
        endif()
        string(TOUPPER "${port}" id)
        math(EXPR mask "0xffffffff ^ (${size} - 1)")
        string(
            APPEND header
            "localparam [31:0] ${id}_BASE = 32'd${first}, ${id}_MASK = 32'd${mask};\n"
        )
        if(safe)
            string(APPEND header "localparam ${id}_NO_FAULT = 1'b1;\n")
        endif()
    endforeach()
    if(required)
        message(FATAL_ERROR "Missing cached ports in '${name}': ${required}")
    endif()
    set_property(GLOBAL PROPERTY "DOOM_CPU_MAP.${name}.HEADER" "${header}")
    set_property(GLOBAL PROPERTY "DOOM_CPU_MAP.${name}.WINDOWS" "${ARGN}")
endfunction()

# Slices are linker allocations. They do not subdivide the hardware decode.
function(doom_cpu_add_soc_slice name parent offset size)
    get_property(first GLOBAL PROPERTY "DOOM_CPU_MMIO.${parent}.FIRST")
    get_property(last GLOBAL PROPERTY "DOOM_CPU_MMIO.${parent}.LAST")
    get_property(block GLOBAL PROPERTY "DOOM_CPU_MMIO.${parent}.BLOCK")
    if(NOT block)
        message(FATAL_ERROR "Unknown parent window '${parent}'")
    endif()
    math(EXPR base "${first} + ${offset}")
    math(EXPR end "${base} + ${size} - 1")
    if(base LESS first OR end GREATER last)
        message(FATAL_ERROR "Allocation '${name}' outside '${parent}'")
    endif()
    doom_cpu_add_mmio_instance("${name}" "${block}" "${base}" "${size}" ${ARGN})
    set_property(GLOBAL PROPERTY "DOOM_CPU_MMIO.${name}.PARENT" "${parent}")
    set_property(GLOBAL APPEND PROPERTY "DOOM_CPU_MMIO.${parent}.SLICES" "${name}")
    get_property(children GLOBAL PROPERTY "DOOM_CPU_MMIO.${parent}.SLICES")
    doom_cpu_validate_windows("${parent}" ${children})
endfunction()

function(doom_cpu_add_soc_alias name source id)
    set(key "DOOM_CPU_MMIO.${source}")
    get_property(block GLOBAL PROPERTY "${key}.BLOCK")
    if(NOT block)
        message(FATAL_ERROR "Unknown window '${source}' for '${name}'")
    endif()
    get_property(base GLOBAL PROPERTY "${key}.FIRST")
    get_property(last GLOBAL PROPERTY "${key}.LAST")
    math(EXPR size "${last} - ${base} + 1")
    doom_cpu_add_mmio_instance("${name}" "${block}" ${base} ${size} RTL_INSTANCE "${id}")
    set_property(GLOBAL PROPERTY "DOOM_CPU_MMIO.${name}.PARENT" "${source}")
endfunction()
