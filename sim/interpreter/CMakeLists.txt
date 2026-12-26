# Emit only machine composition. CPU and MMIO semantics are independently
# implemented so the RTL remains a useful differential oracle.
get_property(names GLOBAL PROPERTY DOOM_CPU_SOC_PROFILES)
set(entries "")
set(supported_profiles "")
get_property(extensions GLOBAL PROPERTY DOOM_CPU_CORE_EXTENSIONS)
set(supported_extensions "")
set(supported_defines "")
foreach(extension IN LISTS extensions)
    set(key "DOOM_CPU_CORE_EXTENSION.${extension}")
    get_property(field GLOBAL PROPERTY "${key}.INTERPRETER_FIELD")
    if(field)
        get_property(define GLOBAL PROPERTY "${key}.DEFINE")
        list(APPEND supported_extensions "${extension}")
        list(APPEND supported_defines "${define}")
    endif()
endforeach()
foreach(name IN LISTS names)
    set(key "DOOM_CPU_SOC.${name}")
    get_property(design GLOBAL PROPERTY "${key}.DESIGN")
    if(NOT design STREQUAL "risc_doom_soc")
        continue()
    endif()
    get_property(core GLOBAL PROPERTY "${key}.CORE")
    get_property(rtl_only GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${core}.RTL_ONLY")
    if(rtl_only)
        continue()
    endif()
    get_property(enabled GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${core}.EXTENSIONS")
    get_property(core_parameters GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${core}.PARAMETERS")
    set(unknown_extensions "${enabled}")
    list(REMOVE_ITEM unknown_extensions ${supported_extensions})
    get_property(timing_defines GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${core}.MICROARCH_DEFINES")
    doom_cpu_resolve_design(risc_doom_soc "${name}" rtl)
    set(unknown_defines "${rtl_DEFINES}")
    list(REMOVE_ITEM unknown_defines ${supported_defines} ${timing_defines})
    if(unknown_extensions OR unknown_defines OR core_parameters)
        continue()
    endif()

    set(flags "")
    foreach(extension IN LISTS enabled)
        get_property(field GLOBAL PROPERTY "DOOM_CPU_CORE_EXTENSION.${extension}.INTERPRETER_FIELD")
        string(APPEND flags "flags.${field} = true; ")
    endforeach()
    get_property(instances GLOBAL PROPERTY "${key}.INSTANCES")
    # Only advertise machines whose complete configuration we can execute.
    set(unknown "${instances}")
    list(
        REMOVE_ITEM unknown
        rom0
        sram0
        uart0
        spi0
        dma0
        tp0
        tp1
    )
    if(NOT "${unknown}" STREQUAL "")
        list(JOIN unknown ", " devices)
        message(
            STATUS
            "Skipping interpreter profile ${name} due to unsupported devices (${devices})"
        )
        continue()
    endif()
    if(NOT "rom0" IN_LIST instances)
        continue()
    endif()
    set(texel_id TP0)
    if("tp1" IN_LIST instances)
        set(texel_id TP1)
    endif()
    get_property(texel_size GLOBAL PROPERTY "${key}.WINDOW.${texel_id}.SIZE")
    if(
        "tp1" IN_LIST instances
        AND (NOT texel_size EQUAL 64 OR NOT "sram0" IN_LIST instances OR "tp0" IN_LIST instances)
    )
        continue()
    endif()
    if("tp0" IN_LIST instances AND (NOT texel_size EQUAL 32 OR NOT "sram0" IN_LIST instances))
        continue()
    endif()
    set(windows "")
    foreach(
        id
        IN
        ITEMS ROM0 SRAM0 UART0 SPI0 DMA0 ${texel_id}
    )
        get_property(base GLOBAL PROPERTY "${key}.WINDOW.${id}.BASE")
        get_property(size GLOBAL PROPERTY "${key}.WINDOW.${id}.SIZE")
        # Memory accesses require complete words and Window stores a 32-bit size.
        if(size AND (size LESS 4 OR size GREATER 4294967295))
            set(windows "")
            break()
        endif()
        if(NOT size)
            set(base 0)
            set(size 0)
        endif()
        string(APPEND windows "{${base}u,${size}u},")
    endforeach()
    if(NOT windows)
        continue()
    endif()
    get_property(baud GLOBAL PROPERTY "${key}.UART0_CLKS_PER_BIT")
    get_property(half GLOBAL PROPERTY "${key}.SPI0_HALF_PERIOD")
    if(
        ("uart0" IN_LIST instances AND NOT baud GREATER_EQUAL 4)
        OR ("spi0" IN_LIST instances AND NOT half GREATER 0)
    )
        continue()
    endif()
    if(NOT baud)
        set(baud 0)
    endif()
    if(NOT half)
        set(half 0)
    endif()
    list(APPEND supported_profiles "${name}")
    string(
        APPEND entries
        "{\"${name}\",[]{ Features flags{}; ${flags}return flags; }(),${windows}${baud},${half}},\n"
    )
endforeach()
configure_file(profiles.h.in profiles.h @ONLY)

add_library(rd32-machine STATIC cpu.cpp bus.cpp instruction.cpp texel_v1.cpp)
target_compile_features(rd32-machine PUBLIC cxx_std_20)
target_include_directories(
    rd32-machine
    PUBLIC . "${CMAKE_CURRENT_BINARY_DIR}"
    PRIVATE "${DOOM_CPU_TEXEL_PIPELINE_REG_DIR}" "${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}"
)
target_link_libraries(rd32-machine PRIVATE rd32-sim-io)
target_compile_options(rd32-machine PRIVATE "$<$<CONFIG:>:-O3>")
set(output "${PROJECT_BINARY_DIR}/targets/rd32-interpreter")
set_target_properties(rd32-machine PROPERTIES ARCHIVE_OUTPUT_DIRECTORY "${output}")
add_executable(rd32-interpreter main.cpp)
target_link_libraries(
    rd32-interpreter
    PRIVATE rd32-machine $<TARGET_NAME_IF_EXISTS:rd32-sim-window> rd32-sim-io
)
set_target_properties(rd32-interpreter PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${output}")
set_property(TARGET rd32-interpreter PROPERTY DOOM_CPU_PROFILES "${supported_profiles}")
