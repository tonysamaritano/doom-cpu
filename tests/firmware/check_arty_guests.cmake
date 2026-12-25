# Hash the unpadded firmware independently of the native frame oracle.
file(READ "${CMAKE_CURRENT_LIST_DIR}/../../firmware/examples/doomgeneric/demo1-pins.json" pins)
foreach(mode IN ITEMS CPU TP1 LCD)
    string(JSON expected GET "${pins}" guests "${mode}")
    file(SHA256 "${${mode}}" actual)
    if(NOT actual STREQUAL expected)
        message(SEND_ERROR "DEMO1 ${mode} guest SHA-256 is ${actual}, expected ${expected}")
    endif()
endforeach()
