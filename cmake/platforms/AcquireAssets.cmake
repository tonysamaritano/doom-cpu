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

function(download_asset url staged)
    # Retry transport failures only. A completed transfer still has to pass
    # the manifest hash before it can replace anything in the cache.
    foreach(attempt RANGE 1 3)
        message(STATUS "Downloading ${url} (attempt ${attempt})")
        file(
            DOWNLOAD "${url}"
            "${staged}"
            TLS_VERIFY ON
            TIMEOUT 120
            INACTIVITY_TIMEOUT 30
            STATUS status
        )
        list(GET status 0 code)
        if(code EQUAL 0)
            return()
        endif()
        file(REMOVE "${staged}")
        list(GET status 1 reason)
        if(attempt EQUAL 3)
            message(FATAL_ERROR "Could not download '${url}' (${code}, ${reason}).")
        endif()
        message(STATUS "Transfer failed (${code}, ${reason}). Retrying in ${attempt}s.")
        execute_process(COMMAND "${CMAKE_COMMAND}" -E sleep "${attempt}")
    endforeach()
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
        download_asset("${platform_base_url}/${relative_path}" "${staged}")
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
