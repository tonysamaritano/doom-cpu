# Hash the unpadded DEMO1 firmware, independent of the native frame oracle.
function(check_guest mode expected)
    file(SHA256 "${${mode}}" actual)
    if(NOT actual STREQUAL expected)
        message(SEND_ERROR "DEMO1 ${mode} guest SHA-256 is ${actual}, expected ${expected}")
    endif()
endfunction()

check_guest(CPU 4e5c0ca159108fd98502a6318ada3ee4cb700eb6e82d850fc6479ebce7596c44)
check_guest(TP1 6b784b46ce7bd82c98e5d02425be097b0e0fb12214607d4e639a9be7a681abd9)
check_guest(LCD 11bf401ee8eb089c0ac31f2b60f31eb4f8fc5f33538d1d7197a1d1fe01c61541)
