include_guard(GLOBAL)
include(ExternalProject)

# The release bundles nextpnr, Project X-Ray and matching device databases.
# Fetch only for bitstream builds. Other hosts can still simulate and synthesize.
block()
    if(CMAKE_HOST_SYSTEM_NAME STREQUAL "Darwin" AND CMAKE_HOST_SYSTEM_PROCESSOR STREQUAL "arm64")
        set(host darwin-arm64)
        set(sha256 ccaaf79adc2e6558c67a959b51fc3e38b6d420e9621f902302007f06236874c6)
    elseif(
        CMAKE_HOST_SYSTEM_NAME STREQUAL "Linux"
        AND CMAKE_HOST_SYSTEM_PROCESSOR STREQUAL "x86_64"
    )
        set(host linux-x86-64)
        set(sha256 d89b034d4f3256429f3695986a5fccf10028ec80f9aff6a98e9f01ec65be4f16)
    else()
        return()
    endif()

    set(release 2026-12-22)
    string(REPLACE "-" "" date "${release}")
    set(archive "openxc7-toolchain-${host}-${date}.tgz")
    ExternalProject_Add(
        openxc7
        EXCLUDE_FROM_ALL TRUE
        PREFIX "${DOOM_CPU_TOOLCHAIN_DIR}/openxc7"
        DOWNLOAD_DIR "${DOOM_CPU_DOWNLOAD_DIR}"
        URL "https://github.com/openXC7/distribution/releases/download/${release}/${archive}"
        URL_HASH "SHA256=${sha256}"
        CONFIGURE_COMMAND ""
        BUILD_COMMAND ""
        BUILD_BYPRODUCTS "<SOURCE_DIR>/BUILD-INFO.json"
        INSTALL_COMMAND ""
    )
endblock()
