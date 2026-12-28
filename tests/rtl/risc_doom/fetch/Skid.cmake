# The two sides share every input, including arbitrary memory and decode stalls.
# Connect probes after flattening so proof ports stay out of the RTL.
function(add_fetch_comparison config)
    doom_cpu_resolve_design(risc_doom_fetch "${config}" fetch)
    set(depth 2)
    set(prediction 0)
    foreach(parameter IN LISTS fetch_PARAMETERS)
        if(parameter MATCHES "^DEPTH=([0-9]+)")
            set(depth "${CMAKE_MATCH_1}")
        elseif(parameter STREQUAL "PREDICTION=1")
            set(prediction 1)
        endif()
    endforeach()
    set(n 1)
    while(n LESS depth)
        math(EXPR n "2 * ${n}")
    endwhile()
    math(EXPR last "${n} - 1")
    set(connect "connect -nounset -set held path[1].dut.held\n")
    foreach(i IN ITEMS 0 1)
        set(instance "path[${i}].dut")
        foreach(
            signal
            IN
            ITEMS
                next_pc
                held_pc
                delivery_pc
                held_offer
                stale_offer
                pending
                buffered
                stale
                head
                tail
        )
            string(APPEND connect "connect -nounset -set ${signal}[${i}] ${instance}.${signal}\n")
        endforeach()
        if(prediction)
            string(
                APPEND connect
                "connect -nounset -set prediction_tail[${i}] ${instance}.with_btb.prediction_tail\n"
            )
        endif()
        foreach(k RANGE ${last})
            string(
                APPEND connect
                "connect -nounset -set slot[${k}].words[${i}] ${instance}.words[${k}]\n"
            )
            if(prediction)
                string(
                    APPEND connect
                    "connect -nounset -set slot[${k}].predictions[${i}] ${instance}.with_btb.predictions[${k}]\n"
                )
            endif()
        endforeach()
    endforeach()
    set(target "risc-doom-fetch-${config}-compare")
    set(script "${PROJECT_BINARY_DIR}/targets/${target}/run.ys")
    set(miter "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/skid_compare.sv")
    file(
        CONFIGURE
        OUTPUT "${script}"
        CONTENT
            "read_verilog -formal -sv -defer \"@fetch_SOURCES@\" \"@miter@\"
chparam -set DEPTH @depth@ -set PREDICTION @prediction@ skid_compare
hierarchy -top skid_compare -check
proc
flatten
memory_map
cd skid_compare
@connect@cd ..
async2sync
chformal -lower
opt_clean
check -assert
select -assert-any t:\$assert
sat -verify -set-assumes -prove-asserts -seq 2 -tempinduct -maxsteps 6 -timeout 60
"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        "${target}"
        "risc_doom.fetch.${config}.compare"
        "${script}"
        DEPENDS ${fetch_SOURCES} "${miter}"
        COMMENT "Proving identical fetch timing with and without the skid buffer"
    )
endfunction()
