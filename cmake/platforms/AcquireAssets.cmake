cmake_minimum_required(VERSION 3.28)

include("${CMAKE_CURRENT_LIST_DIR}/../Download.cmake")
include("${ASSET_MANIFEST}")
file(MAKE_DIRECTORY "${ASSET_CACHE_DIR}")
file(LOCK "${ASSET_CACHE_DIR}/.lock" GUARD PROCESS TIMEOUT 120 RESULT_VARIABLE lock_status)
if(NOT lock_status STREQUAL "0")
    message(FATAL_ERROR "Could not lock the platform cache '${ASSET_CACHE_DIR}' (${lock_status}).")
endif()

function(asset_has_hash path expected output)
    set(matches FALSE)
    if(EXISTS "${path}" AND NOT IS_DIRECTORY "${path}")
        file(SHA256 "${path}" actual)
        if(actual STREQUAL expected)
            set(matches TRUE)
        endif()
    endif()
    set(${output} "${matches}" PARENT_SCOPE)
endfunction()

foreach(role IN LISTS platform_asset_roles)
    set(relative_path "${platform_asset_${role}_path}")
    set(expected "${platform_asset_${role}_sha256}")
    set(cached "${ASSET_CACHE_DIR}/${relative_path}")
    set(staged "${cached}.part")
    file(REMOVE "${staged}")

    asset_has_hash("${cached}" "${expected}" cache_matches)
    if(cache_matches)
        continue()
    endif()

    get_filename_component(cache_parent "${cached}" DIRECTORY)
    file(MAKE_DIRECTORY "${cache_parent}")
    if(NOT "${ASSET_SOURCE_DIR}" STREQUAL "")
        set(source "${ASSET_SOURCE_DIR}/${relative_path}")
        asset_has_hash("${source}" "${expected}" source_matches)
        if(NOT source_matches)
            message(
                FATAL_ERROR
                "The platform source file '${source}' is missing or does not match SHA-256 ${expected}."
            )
        endif()
        file(COPY_FILE "${source}" "${staged}")
        doom_cpu_verify_staged("${staged}" SHA256 "${expected}" "platform file")
    else()
        doom_cpu_download(
            "${platform_base_url}/${relative_path}"
            "${staged}"
            SHA256
            "${expected}"
            "platform file"
        )
    endif()

    file(RENAME "${staged}" "${cached}")
endforeach()
