include_guard(GLOBAL)

function(doom_cpu_verilator_options design output)
    if(NOT ${design}_HDL STREQUAL "verilog-2005")
        message(FATAL_ERROR "Unsupported Verilator design language '${${design}_HDL}'")
    endif()

    list(TRANSFORM ${design}_DEFINES PREPEND "-D" OUTPUT_VARIABLE define_args)
    list(TRANSFORM ${design}_PARAMETERS PREPEND "-G" OUTPUT_VARIABLE parameter_args)
    list(TRANSFORM ${design}_INCLUDE_DIRS PREPEND "-I" OUTPUT_VARIABLE include_args)
    set(${output}
        --language
        1364-2005
        ${include_args}
        ${define_args}
        ${parameter_args}
        PARENT_SCOPE
    )
endfunction()

function(doom_cpu_verilator_lint_command design verilator work output)
    doom_cpu_verilator_options("${design}" options)
    set(${output}
        "${verilator}"
        --lint-only
        --Mdir
        "${work}"
        --top-module
        "${${design}_TOP}"
        ${options}
        ${${design}_SOURCES}
        PARENT_SCOPE
    )
endfunction()
