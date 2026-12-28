include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/flows/Proof.cmake")
block()
    set(dir "${PROJECT_BINARY_DIR}/targets/flash-reader-proof")
    doom_cpu_resolve_design(flash_reader default reader)
    set(test "${CMAKE_CURRENT_LIST_DIR}/flash_reader_contract.sv")
    list(JOIN reader_SOURCES "\" \"" sources)
    # Include the edge after the response and the registered assertions.
    file(
        CONFIGURE
        OUTPUT "${dir}/run.ys"
        CONTENT
            "read_verilog -formal -sv \"@sources@\" \"@test@\"
prep -top flash_reader_contract -flatten
async2sync
chformal -lower
opt
check -assert
select -assert-any t:\$assert
sat -verify -prove-asserts -seq 270 -timeout 240
"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        flash-reader-proof
        flash_reader.transaction
        "${dir}/run.ys"
        DEPENDS ${reader_SOURCES} "${test}"
        COMMENT "Checking serial NOR read framing, response and cancellation"
    )
endblock()
