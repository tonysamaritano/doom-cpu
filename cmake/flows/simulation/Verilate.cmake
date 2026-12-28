include_guard(GLOBAL)
find_package(verilator REQUIRED CONFIG)

function(doom_cpu_verilate target top)
    cmake_parse_arguments(PARSE_ARGV 2 model "COVERAGE" "" "SOURCES;HEADERS;OPTIONS")
    if(model_UNPARSED_ARGUMENTS OR NOT model_SOURCES)
        message(FATAL_ERROR "Invalid Verilator inputs for ${target}")
    endif()
    # Editing RTL in place can split or join generated C++ files without
    # changing any arguments. Refresh the source list at configure time.
    # VERILATOR_OUTDATED is internal to 5.054. The build.verilator-sources
    # test guards this contract when upgrading the pinned tool.
    set_property(
        DIRECTORY
        APPEND
        PROPERTY CMAKE_CONFIGURE_DEPENDS ${model_SOURCES} ${model_HEADERS}
    )
    set(signatures "")
    foreach(input IN LISTS model_SOURCES model_HEADERS)
        file(SHA256 "${input}" digest)
        string(APPEND signatures "${digest}")
    endforeach()
    string(SHA256 signature "${signatures}")
    set(key "DOOM_CPU_MODEL_${target}")
    if(NOT signature STREQUAL "${${key}}")
        set(VERILATOR_OUTDATED ON)
    endif()
    set(coverage "")
    if(model_COVERAGE)
        set(coverage COVERAGE)
    endif()
    # The tool's own timestamp check can miss two edits in the same second.
    verilate(${target}
        ${coverage}
        TOP_MODULE "${top}"
        PREFIX "V${top}"
        SOURCES ${model_SOURCES}
        VERILATOR_ARGS --no-skip-identical ${model_OPTIONS}
    )
    set("${key}" "${signature}" CACHE INTERNAL "Verilated input digest")
endfunction()
