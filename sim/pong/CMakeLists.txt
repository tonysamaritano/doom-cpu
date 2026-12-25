enable_language(OBJCXX)

find_library(PONG_APPKIT_FRAMEWORK AppKit REQUIRED)
find_library(PONG_METAL_FRAMEWORK Metal REQUIRED)
find_library(PONG_METALKIT_FRAMEWORK MetalKit REQUIRED)
find_library(PONG_QUARTZCORE_FRAMEWORK QuartzCore REQUIRED)

set(crt_resources
    CRT.metal
    assets/studio.mesh
    assets/veneer.png
    assets/ivory.png
    assets/charcoal.png
    assets/plaster.png
    assets/walnut.png
)
set_source_files_properties(${crt_resources} PROPERTIES MACOSX_PACKAGE_LOCATION Resources)
add_executable(pong_viewer MACOSX_BUNDLE main.mm ${crt_resources})
set_target_properties(
    pong_viewer
    PROPERTIES
        MACOSX_BUNDLE_GUI_IDENTIFIER "org.doom-cpu.pong"
        MACOSX_BUNDLE_BUNDLE_NAME "Pong"
        OBJCXX_STANDARD 17
        OBJCXX_STANDARD_REQUIRED YES
)
target_compile_options(pong_viewer PRIVATE -fobjc-arc)
target_link_libraries(
    pong_viewer
    PRIVATE
        pong_model
        "${PONG_APPKIT_FRAMEWORK}"
        "${PONG_METAL_FRAMEWORK}"
        "${PONG_METALKIT_FRAMEWORK}"
        "${PONG_QUARTZCORE_FRAMEWORK}"
)

if(BUILD_TESTING)
    add_test(NAME pong_metal_smoke COMMAND $<TARGET_FILE:pong_viewer> --smoke-test)
    # Requires a macOS GPU.
    set_tests_properties(pong_metal_smoke PROPERTIES LABELS local-only SKIP_RETURN_CODE 77)
endif()
