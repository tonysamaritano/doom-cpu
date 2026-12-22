# The default standalone setup instance addresses 0x10000000 through
# 0x1007ffff. All read addresses are word-aligned. A bounds scan's end
# sentinel or a tagged fixed-light address can calculate the next word above
# the window without offering a read, so read_addr[19] remains covered.
foreach(
    bit
    IN
    ITEMS 1 20 21 22 23 24 25 26 27 29 30 31
)
    list(APPEND exclusions --stable-bit "${setup}" "read_addr[${bit}]")
endforeach()

# PLANE_GO queues only aligned 64-byte descriptors wholly in SRAM.
foreach(
    bit
    IN
    ITEMS 0 1 19 20 21 22 23 24 25 26 27 29 30 31
)
    list(APPEND exclusions --stable-bit "${setup}" "descriptor_addr[${bit}]")
endforeach()

# The scanner latches tags only for SRAM words within the validated bounds
# slices. The tags contain the byte address shifted right by two bits.
foreach(
    bit
    IN
    ITEMS 17 18 19 20 21 22 23 24 25 27 28 29
)
    foreach(tag IN ITEMS cached_top_addr cached_bottom_addr)
        list(APPEND exclusions --stable-bit "${setup}" "${tag}[${bit}]")
    endforeach()
endforeach()
# Each latched address gets its fixed high bit on first assignment and
# retains it across reset and all subsequent assignments.
list(
    APPEND exclusions
    --unreachable-point
    "${setup}"
    "reg [31 : 0] descriptor_addr;"
    toggle
    "descriptor_addr[28]:1->0"
    --unreachable-point
    "${setup}"
    "reg [29 : 0] cached_top_addr, cached_bottom_addr;"
    toggle
    "cached_top_addr[26]:1->0"
    --unreachable-point
    "${setup}"
    "reg [29 : 0] cached_top_addr, cached_bottom_addr;"
    toggle
    "cached_bottom_addr[26]:1->0"
)

# The largest directory has 2^15 four-byte entries, with a last byte of
# 0x1ffff. The byte endpoint always has its two low bits set.
list(
    APPEND exclusions
    --stable-bit
    "${setup}"
    "column_mask[15]"
    --stable-bit
    "${setup}"
    "directory_index[15]"
    --unreachable-point
    "${setup}"
    "wire [31 : 0] directory_last ="
    toggle
    "directory_last[0]:1->0"
    --unreachable-point
    "${setup}"
    "wire [31 : 0] directory_last ="
    toggle
    "directory_last[1]:1->0"
)
foreach(bit RANGE 17 31)
    list(APPEND exclusions --stable-bit "${setup}" "directory_last[${bit}]")
endforeach()

# With the fixed dividend 0xffffffff the committed remainder is bounded
# by 0x7fffffff. The combinational half_remainder can exceed that bound
# once division has completed and still needs both toggle directions.
list(APPEND exclusions --stable-bit "${setup}" "remainder[31]")
