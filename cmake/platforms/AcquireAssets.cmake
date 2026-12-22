cmake_minimum_required(VERSION 3.28)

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
    else()
        set(url "${platform_base_url}/${relative_path}")
        message(STATUS "Downloading ${url}")
        file(
            DOWNLOAD "${url}"
            "${staged}"
            TLS_VERIFY ON
            TIMEOUT 120
            INACTIVITY_TIMEOUT 30
            STATUS download_status
        )
        list(GET download_status 0 download_code)
        if(NOT download_code STREQUAL "0")
            list(GET download_status 1 download_error)
            file(REMOVE "${staged}")
            message(FATAL_ERROR "Could not download '${url}' (${download_error}).")
        endif()
    endif()

    asset_has_hash("${staged}" "${expected}" staged_matches)
    if(NOT staged_matches)
        file(REMOVE "${staged}")
        message(
            FATAL_ERROR
            "The fetched platform file '${relative_path}' does not match SHA-256 ${expected}."
        )
    endif()
    file(RENAME "${staged}" "${cached}")
endforeach()
