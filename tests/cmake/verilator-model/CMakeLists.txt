cmake_minimum_required(VERSION 3.28)
project(model_inputs LANGUAGES CXX)
include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/flows/simulation/Verilate.cmake")
add_library(model STATIC)
doom_cpu_verilate(
    model
    fixture
    HEADERS "${CMAKE_BINARY_DIR}/values.vh"
    SOURCES "${CMAKE_BINARY_DIR}/fixture.v"
    OPTIONS "-I${CMAKE_BINARY_DIR}" --output-split 100
)

add_executable(run_model main.cpp)
target_compile_features(run_model PRIVATE cxx_std_17)
target_link_libraries(run_model PRIVATE model)

# Linking can succeed even when obsolete files remain in the archive.
get_target_property(sources model SOURCES)
list(FILTER sources INCLUDE REGEX "/Vfixture.*[.]cpp$")
file(WRITE "${CMAKE_BINARY_DIR}/sources" "${sources}")
