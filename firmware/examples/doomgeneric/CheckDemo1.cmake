# Pin the complete stream of little-endian word digests independently of the
# guest. The three uncompressed checkpoints are compared byte by byte on USB.
cmake_minimum_required(VERSION 3.28)
function(check file expected)
    file(SHA256 "pending/${file}" actual)
    if(NOT actual STREQUAL expected)
        message(FATAL_ERROR "Unexpected DEMO1 ${file} SHA-256 ${actual}, expected ${expected}")
    endif()
endfunction()
check(hashes.bin 45559a1c5a3ec91ec44e4045daba462c5feb0598adee3aa76693941cf35b3824)
check(frame-1.idx 222fdda47c5d7d710282e87934d06ac396c0f99377f4d76281bd98a2e302ab0c)
check(frame-40.idx 957749aaa1344acfe38237973d1de739fe1b9d076b9be9d658dd03ca93a6662f)
check(frame-5026.idx 0d12be0dfcb447e7cc77d5e03cd90d88f07ba83b078abb9ba0f7666d79202057)
check(palettes.bin bbb33844a6135d103e45b83019ec6a8e03e874e4634435a8c9ac0db95088b510)
foreach(
    file
    IN
    ITEMS frame-1.idx frame-40.idx frame-5026.idx hashes.bin palettes.bin
)
    file(RENAME "pending/${file}" "${file}")
endforeach()
