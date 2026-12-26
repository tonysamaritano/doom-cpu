if(NOT RD32_MARCH)
    message(FATAL_ERROR "Configure through the root NuttX target to select the SoC ISA")
endif()
# CMake's Release flags define NDEBUG regardless of the NuttX configuration.
if(NOT CONFIG_NDEBUG)
    add_compile_options(-UNDEBUG)
endif()
# NuttX readline promotes a plain char to int. Keep all byte values
# distinct from EOF throughout the kernel, port and applications.
set(rd32_options
    "-march=${RD32_MARCH}"
    "-I${RD32_GENERATED}"
    -funsigned-char
    -ffreestanding
    -fno-builtin
    -fno-stack-protector
    -fdata-sections
    -ffunction-sections
)
add_compile_options(${rd32_options})

# The outer build compiles application objects only after configuration.
# Export the same ABI and public headers without kernel-private definitions.
set(rd32_app_options
    -D__NuttX__
    -nostdlibinc
    -isystem
    "${NUTTX_DIR}/include"
    -isystem
    "${NUTTX_BINARY_DIR}/include"
    ${rd32_options}
)
list(JOIN rd32_app_options "\"\n\"" app_flags)
file(CONFIGURE OUTPUT "${NUTTX_BINARY_DIR}/application.rsp" CONTENT "\"@app_flags@\"\n" @ONLY)
