include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/CoreProfiles.cmake")

function(
    _doom_cpu_add_core_ladder_rung
    ladder
    base
    index
    label
    kind
    commit
    delta
    selections
)
    _doom_cpu_check_name("ladder rung" "${label}")
    set(rung "${base}-${ladder}-${index}-${label}")
    doom_cpu_add_derived_core_profile("${rung}" "${base}" MICROARCH ${selections})

    set(prefix "DOOM_CPU_CORE_LADDERS.${ladder}")
    set_property(GLOBAL APPEND PROPERTY "${prefix}.RUNGS" "${rung}")
    foreach(
        field
        IN
        ITEMS index label kind commit delta
    )
        string(TOUPPER "${field}" key)
        set_property(GLOBAL PROPERTY "${prefix}.${rung}.${key}" "${${field}}")
    endforeach()
    if(NOT kind STREQUAL "branch")
        set_property(GLOBAL PROPERTY "${prefix}.FINAL" "${rung}")
    endif()
endfunction()

# START takes the initial settings. STEPs change the cumulative selection;
# BRANCHes each begin from the final cumulative selection.
function(doom_cpu_add_core_ladder name)
    _doom_cpu_check_name("core ladder" "${name}")
    set(prefix "DOOM_CPU_CORE_LADDERS.${name}")
    get_property(registered GLOBAL PROPERTY "${prefix}.BASE" SET)
    if(registered)
        message(FATAL_ERROR "Duplicate core ladder '${name}'")
    endif()
    set(tokens "${ARGN}")
    list(POP_FRONT tokens base_keyword base)
    get_property(defines GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${base}.DEFINES")
    get_property(parameters GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${base}.PARAMETERS")
    get_property(selections GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${base}.MICROARCH")
    if(NOT base_keyword STREQUAL "BASE" OR NOT selections)
        message(FATAL_ERROR "Ladder '${name}' needs BASE followed by a core profile")
    endif()
    set_property(GLOBAL APPEND PROPERTY DOOM_CPU_CORE_LADDERS "${name}")
    set_property(GLOBAL PROPERTY "${prefix}.BASE" "${base}")

    set(index 0)
    set(seen_branch FALSE)
    set(labels "")
    while(tokens)
        list(POP_FRONT tokens action)
        if(index EQUAL 0 AND action STREQUAL "START")
            set(label base)
            set(kind start)
        elseif(index GREATER 0 AND action STREQUAL "STEP" AND NOT seen_branch)
            list(POP_FRONT tokens label)
            set(kind step)
        elseif(index GREATER 1 AND action STREQUAL "BRANCH")
            list(POP_FRONT tokens label)
            set(kind branch)
            set(seen_branch TRUE)
        else()
            message(FATAL_ERROR "Unexpected '${action}' in ladder '${name}'")
        endif()
        if(label IN_LIST labels)
            message(FATAL_ERROR "Duplicate label '${label}' in ladder '${name}'")
        endif()
        list(APPEND labels "${label}")
        set(delta "")
        while(tokens)
            list(GET tokens 0 token)
            if(NOT token MATCHES "=")
                break()
            endif()
            list(POP_FRONT tokens setting)
            list(APPEND delta "${setting}")
        endwhile()
        if(NOT delta)
            message(FATAL_ERROR "Ladder '${name}' rung '${label}' requires a knob delta")
        endif()

        set(commit "")
        if(tokens AND token STREQUAL "COMMIT")
            list(POP_FRONT tokens keyword commit)
            string(LENGTH "${commit}" commit_length)
            if(NOT commit MATCHES "^[0-9a-f]+$" OR commit_length LESS 7 OR commit_length GREATER 40)
                message(FATAL_ERROR "Invalid commit '${commit}' in ladder '${name}'")
            endif()
        elseif(NOT kind STREQUAL "start")
            message(FATAL_ERROR "Ladder '${name}' rung '${label}' requires COMMIT")
        endif()
        _doom_cpu_apply_microarch("${selections}" "${delta}" selected)
        _doom_cpu_add_core_ladder_rung(
            "${name}"
            "${base}"
            "${index}"
            "${label}"
            "${kind}"
            "${commit}"
            "${delta}"
            "${selected}"
        )
        if(NOT seen_branch)
            set(selections "${selected}")
        endif()
        math(EXPR index "${index} + 1")
    endwhile()
    if(index LESS 2)
        message(FATAL_ERROR "Ladder '${name}' needs START followed by at least one STEP")
    endif()
    get_property(final GLOBAL PROPERTY "${prefix}.FINAL")
    get_property(final_defines GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${final}.DEFINES")
    get_property(final_parameters GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${final}.PARAMETERS")
    if(NOT final_defines STREQUAL defines OR NOT final_parameters STREQUAL parameters)
        message(FATAL_ERROR "Final cumulative rung '${final}' differs from core profile '${base}'")
    endif()
endfunction()
