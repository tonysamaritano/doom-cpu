include(../PeripheralTests.cmake)
add_peripheral_regression(irq_timer_test irq_timer_test.cpp irq_timer_model irq_timer.interrupts)
target_include_directories(irq_timer_test PRIVATE ${design_INCLUDE_DIRS})

# Give the timer all four external levels and connect its output to a real
# core on a one-cycle bus. Only the LSU completion mode differs between runs.
include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/designs/RiscDoomCore.cmake")
add_library(irq_boundary_timer STATIC)
target_compile_features(irq_boundary_timer PUBLIC cxx_std_17)
target_include_directories(irq_boundary_timer PUBLIC ${design_INCLUDE_DIRS})
doom_cpu_verilate(
    irq_boundary_timer
    "${design_TOP}"
    SOURCES ${design_SOURCES}
    HEADERS ${design_HEADERS}
    OPTIONS ${verilator_options} -GSOURCE_COUNT=4
)
include(Profiles.cmake)
foreach(profile IN LISTS IRQ_BOUNDARY_PROFILES)
    doom_cpu_resolve_design(risc_doom_core "${profile}" cpu)
    doom_cpu_verilator_options(cpu options)
    set(target irq_boundary_${profile})
    add_executable(${target} irq_boundary.cpp)
    target_link_libraries(${target} PRIVATE irq_boundary_timer)
    doom_cpu_verilate(
        ${target}
        "${cpu_TOP}"
        SOURCES ${cpu_SOURCES}
        HEADERS ${cpu_HEADERS}
        OPTIONS ${options}
    )
    add_test(NAME irq_timer.boundary.${profile} COMMAND ${target})
endforeach()
