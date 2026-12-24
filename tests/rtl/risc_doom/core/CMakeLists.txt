add_executable(risc_doom_core_test core_test.cpp)
target_link_libraries(risc_doom_core_test PRIVATE risc_doom_core_model)

add_executable(risc_doom_core_random_test random_test.cpp)
target_link_libraries(risc_doom_core_random_test PRIVATE risc_doom_core_model)

get_property(knobs GLOBAL PROPERTY DOOM_CPU_CORE_MICROARCH)
foreach(knob IN LISTS knobs)
    get_property(macro GLOBAL PROPERTY "DOOM_CPU_CORE_MICROARCH.${knob}.DEFINE")
    foreach(define IN LISTS design_DEFINES)
        if(define MATCHES "^${macro}=([0-9]+)$")
            string(TOUPPER "${knob}" test_knob)
            foreach(target IN ITEMS risc_doom_core_test risc_doom_core_random_test)
                target_compile_definitions(
                    ${target}
                    PRIVATE "TEST_UARCH_${test_knob}=${CMAKE_MATCH_1}"
                )
            endforeach()
        endif()
    endforeach()
endforeach()
set(test_prefix risc_doom.core)
if(NOT DOOM_CPU_SIM_CONFIG STREQUAL default)
    set(test_prefix risc_doom.core.${DOOM_CPU_SIM_CONFIG})
endif()
foreach(feature IN ITEMS MULDIV DFIX DSPOT DLBUX)
    target_compile_definitions(
        risc_doom_core_test
        PRIVATE "TEST_${feature}=$<IN_LIST:RISC_DOOM_ENABLE_${feature},${design_DEFINES}>"
    )
endforeach()
foreach(feature IN ITEMS MULDIV DFIX)
    target_compile_definitions(
        risc_doom_core_random_test
        PRIVATE "TEST_${feature}=$<IN_LIST:RISC_DOOM_ENABLE_${feature},${design_DEFINES}>"
    )
endforeach()
set(coverage_dir "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage_dir}")
add_test(NAME ${test_prefix}.programs COMMAND risc_doom_core_test "${coverage_dir}/programs.dat")
add_test(NAME ${test_prefix}.random COMMAND risc_doom_core_random_test "${coverage_dir}/random.dat")

# The end-to-end programs check control flow. Report raw datapath toggles as
# well, including bits constrained by instruction alignment and the test ROM.
find_package(Python3 REQUIRED COMPONENTS Interpreter)
get_property(core_sources GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.risc_doom_core.SOURCES)
if(NOT "RISC_DOOM_UARCH_BRANCH_TARGET_BUFFER=0" IN_LIST design_DEFINES)
    get_property(btb_sources GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.risc_doom_btb.SOURCES)
    list(APPEND core_sources ${btb_sources})
endif()
set(controller ${core_sources})
list(FILTER controller INCLUDE REGEX "/risc_doom_core[.]v$")
set(commit ${core_sources})
list(FILTER commit INCLUDE REGEX "/risc_doom_commit[.]v$")
set(has_arithmetic FALSE)
if(RISC_DOOM_ENABLE_MULDIV IN_LIST design_DEFINES OR RISC_DOOM_ENABLE_DFIX IN_LIST design_DEFINES)
    set(has_arithmetic TRUE)
endif()
if(
    NOT has_arithmetic
    OR (
        RISC_DOOM_UARCH_MULTIPLIER=2 IN_LIST design_DEFINES
        AND RISC_DOOM_UARCH_DIVIDER=1 IN_LIST design_DEFINES
    )
)
    # The controller proof establishes that extension issue and held state stay low.
    list(
        APPEND unreachable_points
        --unreachable-point
        "${controller}"
        "wire m_can_issue ="
        expr
        "(m_issued==1) => 0"
        --unreachable-point
        "${controller}"
        "wire ext_accepted ="
        expr
        "(ext_valid==1 && ext_ready==1) => 1"
        --unreachable-point
        "${controller}"
        "else if (ext_accepted)"
        branch
        "if"
    )
endif()
if(NOT RISC_DOOM_UARCH_FORWARDING=0 IN_LIST design_DEFINES)
    if(has_arithmetic AND RISC_DOOM_UARCH_DIVIDER=1 IN_LIST design_DEFINES)
        list(
            APPEND unreachable_points
            --unreachable-point
            "${controller}"
            "if (DEEP_SLOTS != 0 && pending_divide)"
            expr
            "((DEEP_SLOTS != 32'sh0)==0) => 0"
        )
    else()
        list(
            APPEND unreachable_points
            --unreachable-point
            "${controller}"
            "if (DEEP_SLOTS != 0 && pending_divide)"
            expr
            "((DEEP_SLOTS != 32'sh0)==1 && pending_divide==1) => 1"
            --unreachable-point
            "${controller}"
            "if (DEEP_SLOTS != 0 && pending_divide)"
            branch
            "if"
        )
    endif()
endif()
if("RISC_DOOM_UARCH_DATA_OUTSTANDING=1" IN_LIST design_DEFINES)
    # The single-credit queue assertions in controller_properties.svh prove
    # that slot zero contains only a memory packet and blocks new MEM issue.
    list(
        APPEND unreachable_points
        --unreachable-point
        "${controller}"
        "wire q_blocks_issue ="
        expr
        "(q_pending==1 && q_barrier==1) => 1"
        --unreachable-point
        "${controller}"
        "wire q_pop ="
        expr
        "(live==1 && q_busy==1 && q_head_memory==0) => 1"
        --unreachable-point
        "${controller}"
        "next_slot = slot =="
        expr
        "((slot == LAST_SLOT)==0) => 0"
        --unreachable-point
        "${controller}"
        "next_slot = slot =="
        branch
        "cond_else"
        --unreachable-point
        "${controller}"
        "wire issue_valid ="
        expr
        "(q_blocks_issue==1) => 0"
        --unreachable-point
        "${controller}"
        "wire q_push ="
        expr
        "(live==1 && m_done==1 && q_busy==1) => 1"
        --unreachable-point
        "${controller}"
        "wire x_load_ready ="
        expr
        "((q_head == x_load_slot)==0) => 0"
        --unreachable-point
        "${controller}"
        "(m_taken || m_predicted) ||"
        expr
        "((m_class == 4'h0)==1) => 1"
        --unreachable-point
        "${controller}"
        "(m_taken || m_predicted) ||"
        expr
        "((m_class == 4'h8)==1 && (m_op != 4'h0)==1) => 1"
        --unreachable-point
        "${controller}"
        "(m_taken || m_predicted) ||"
        expr
        "(m_predicted==1) => 1"
        --unreachable-point
        "${controller}"
        "(m_taken || m_predicted) ||"
        expr
        "(m_taken==1) => 1"
        --unreachable-point
        "${controller}"
        "w_misaligned <= q_head_memory"
        expr
        "(q_head_memory==0) => 0"
        --unreachable-point
        "${controller}"
        "w_access_fault <= q_head_memory"
        expr
        "(q_head_memory==0) => 0"
        --unreachable-point
        "${controller}"
        "w_value <= q_head_memory"
        expr
        "(q_head_memory==0) => 0"
        --unreachable-point
        "${controller}"
        "w_value <= q_head_memory"
        branch
        "cond_else"
    )
endif()
if(
    "RISC_DOOM_UARCH_DATA_OUTSTANDING=1" IN_LIST design_DEFINES
    AND "RISC_DOOM_UARCH_FORWARDING=1" IN_LIST design_DEFINES
)
    list(
        APPEND unreachable_points
        --unreachable-point
        "${controller}"
        "if (q_memory[slot])"
        branch
        "else"
        --unreachable-point
        "${controller}"
        "!(slot == q_head && q_load_ready)"
        expr
        "((slot == q_head)==0) => 1"
        --unreachable-point
        "${controller}"
        "!q_integer[slot],"
        expr
        "(q_integer[slot+:1]==0) => 1"
        --unreachable-point
        "${controller}"
        "!q_integer[slot],"
        expr
        "(q_integer[slot+:1]==1) => 0"
    )
endif()
if(
    "RISC_DOOM_UARCH_FORWARDING=0" IN_LIST design_DEFINES
    OR "RISC_DOOM_UARCH_LOAD_USE=0" IN_LIST design_DEFINES
)
    # controller_properties.svh proves EX cannot receive a deferred operand
    # without forwarding or with load-use interlocks.
    list(
        APPEND unreachable_points
        --unreachable-point
        "${controller}"
        "wire x_operands_ready ="
        expr
        "(x_defer_a==1 && x_load_ready==0) => 0"
        --unreachable-point
        "${controller}"
        "wire x_operands_ready ="
        expr
        "(x_defer_b==1 && x_load_ready==0) => 0"
        --unreachable-point
        "${controller}"
        "wire x_ready ="
        expr
        "(x_valid==1 && x_operands_ready==0) => 0"
        --unreachable-point
        "${controller}"
        "assign x_operand_a ="
        expr
        "(x_defer_a==1) => 1"
        --unreachable-point
        "${controller}"
        "assign x_operand_a ="
        branch
        "cond_then"
        --unreachable-point
        "${controller}"
        "assign x_operand_b ="
        expr
        "(x_defer_b==1) => 1"
        --unreachable-point
        "${controller}"
        "assign x_operand_b ="
        branch
        "cond_then"
        --unreachable-point
        "${controller}"
        "assign m_input_valid = x_valid && x_operands_ready;"
        expr
        "(x_operands_ready==0) => 0"
    )
endif()
if(
    "RISC_DOOM_UARCH_LOAD_USE=0" IN_LIST design_DEFINES
    AND "RISC_DOOM_UARCH_FORWARDING=1" IN_LIST design_DEFINES
)
    # Interlocked loads never reserve an EX operand, so the forwarding
    # function cannot see a deferred MEM result or a waiting EX producer.
    list(
        APPEND unreachable_points
        --unreachable-point
        "${controller}"
        "!(m_integer_ready || m_defer_load)"
        expr
        "(m_defer_load==1) => 0"
        --unreachable-point
        "${controller}"
        "!(x_early_result && x_operands_ready)"
        expr
        "(x_operands_ready==0) => 1"
    )
endif()
if("RISC_DOOM_UARCH_BRANCH_PREDICT=0" IN_LIST design_DEFINES)
    # The disabled-prediction assertions in controller_properties.svh prove
    # that no prediction reaches commit and all taken instructions flush WB.
    list(
        APPEND unreachable_points
        --unreachable-point
        "${commit}"
        "assign prediction = unit_class"
        expr
        "((unit_class == 4'h6)==1 && predicted==1) => 1"
        --unreachable-point
        "${commit}"
        "wire [31 : 0] repair_pc ="
        expr
        "(prediction==1 && taken==0) => 1"
        --unreachable-point
        "${commit}"
        "wire [31 : 0] repair_pc ="
        branch
        "cond_then"
        --unreachable-point
        "${commit}"
        "live && (taken != prediction) &&"
        expr
        "(live==1 && (taken != prediction)==1 && taken==0) => 1"
        --unreachable-point
        "${commit}"
        "prediction && !taken ? sequential_pc : value"
        branch
        "cond_then"
        --unreachable-point
        "${controller}"
        "assign prediction_redirect ="
        expr
        "(x_prediction_sent==1) => 0"
        --unreachable-point
        "${controller}"
        "assign prediction_redirect ="
        expr
        "(x_valid==1 && x_redirect==1 && x_prediction_sent==0) => 1"
        --unreachable-point
        "${controller}"
        "!x_ready && (x_prediction_sent || prediction_redirect)"
        expr
        "(x_ready==0 && prediction_redirect==1) => 1"
        --unreachable-point
        "${controller}"
        "!x_ready && (x_prediction_sent || prediction_redirect)"
        expr
        "(x_ready==0 && x_prediction_sent==1) => 1"
        --unreachable-point
        "${controller}"
        "(m_taken || m_predicted) ||"
        expr
        "(m_predicted==1) => 1"
        --unreachable-point
        "${controller}"
        "w_pc <= w_taken ?"
        expr
        "(w_taken==1) => 1"
        --unreachable-point
        "${controller}"
        "w_pc <= w_taken ?"
        branch
        "cond_then"
    )
endif()
set_tests_properties(
    ${test_prefix}.programs
    ${test_prefix}.random
    PROPERTIES FIXTURES_SETUP ${test_prefix}.data
)
add_test(
    NAME ${test_prefix}.coverage
    COMMAND
        "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/../../check_coverage.py"
        "${coverage_dir}" "${coverage_dir}/programs.dat" "${coverage_dir}/random.dat" --rtl-sources
        ${core_sources} --report-only-toggle ${unreachable_points}
)
set_tests_properties(${test_prefix}.coverage PROPERTIES FIXTURES_REQUIRED ${test_prefix}.data)
