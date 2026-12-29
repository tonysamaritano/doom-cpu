include_guard(GLOBAL)

doom_cpu_add_mmio_instance(meter power_meter 0x40000140 64)
block()
    get_property(base GLOBAL PROPERTY DOOM_CPU_MMIO.meter.FIRST)
    set(dir "${PROJECT_BINARY_DIR}/targets/power-meter")
    set(c "#pragma once\n#define METER_BASE ${base}u\n")
    set(hz 10000)
    set(signature 20557)
    string(APPEND c "#define METER_HZ ${hz}u\n#define METER_SIGNATURE ${signature}u\n")
    set(v "localparam integer METER_HZ = ${hz};\n")
    set(id "localparam [15:0] METER_SIGNATURE = 16'd${signature};\n")
    set(asm ".equ METER_BASE, ${base}\n.equ METER_SIGNATURE, ${signature}\n")
    set(names
        EPOCH
        BOARD_LO
        BOARD_HI
        CORE_LO
        CORE_HI
        INPUT
        EXTERNAL
        CORE
        DIE
        COUNT
    )
    foreach(name IN LISTS names)
        list(FIND names "${name}" i)
        math(EXPR offset "${i} * 4")
        string(APPEND asm ".equ METER_${name}, ${offset}\n")
        string(APPEND c "#define METER_${name} ${i}\n")
        string(APPEND v "localparam [3:0] METER_${name} = 4'd${i};\n")
    endforeach()
    set(headers "")
    if(NOT CMAKE_SCRIPT_MODE_FILE)
        file(CONFIGURE OUTPUT "${dir}/meter_regs.inc" CONTENT "@asm@" @ONLY)
        file(CONFIGURE OUTPUT "${dir}/meter_regs.h" CONTENT "@c@" @ONLY)
        file(CONFIGURE OUTPUT "${dir}/meter_regs.vh" CONTENT "@v@" @ONLY)
        file(CONFIGURE OUTPUT "${dir}/meter_id.vh" CONTENT "@id@" @ONLY)
        set(headers
            HEADERS
            "${dir}/meter_regs.vh"
            "${dir}/meter_id.vh"
            INCLUDE_DIRS
            "${dir}"
        )
    endif()
    doom_cpu_add_rtl_block(
        NAME power_meter
        SOURCES "../../rtl/peripherals/power_meter/power_meter.v" ${headers}
    )
endblock()
