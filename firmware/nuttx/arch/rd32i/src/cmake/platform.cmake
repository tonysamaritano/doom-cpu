if(NOT RD32_MARCH)
    message(FATAL_ERROR "Configure through the root NuttX target to select the SoC ISA")
endif()
add_compile_options(
    "-march=${RD32_MARCH}"
    "-I${RD32_GENERATED}"
    -ffreestanding
    -fno-builtin
    -fno-stack-protector
    -fdata-sections
    -ffunction-sections
)
