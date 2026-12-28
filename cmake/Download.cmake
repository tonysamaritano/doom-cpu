include_guard(GLOBAL)

# Callers own cache policy and atomic publication. Never publish partial
# transfers or retry a completed file that disagrees with the manifest.
function(doom_cpu_verify_staged staged algorithm expected kind)
    file(${algorithm} "${staged}" actual)
    if(NOT actual STREQUAL expected)
        file(REMOVE "${staged}")
        string(REPLACE "SHA" "SHA-" digest "${algorithm}")
        message(FATAL_ERROR "The fetched ${kind} '${staged}' does not match ${digest} ${expected}.")
    endif()
endfunction()

function(
    doom_cpu_download
    url
    staged
    algorithm
    expected
    kind
)
    foreach(attempt RANGE 1 3)
        message(STATUS "Downloading ${url} (attempt ${attempt})")
        file(
            DOWNLOAD "${url}"
            "${staged}"
            TLS_VERIFY ON
            TIMEOUT 120
            INACTIVITY_TIMEOUT 30
            STATUS status
            LOG transfer
        )
        list(GET status 0 code)
        if(code EQUAL 0)
            doom_cpu_verify_staged("${staged}" "${algorithm}" "${expected}" "${kind}")
            return()
        endif()
        file(REMOVE "${staged}")
        list(GET status 1 reason)
        # The status tuple has the curl code. Only report the final HTTP
        # status from the transfer log, never headers or redirect URLs.
        string(REGEX MATCHALL "HTTP/[0-9.]+ [0-9][0-9][0-9]" responses "${transfer}")
        if(responses)
            list(GET responses -1 response)
            string(REGEX REPLACE "^HTTP/[^ ]+" "HTTP" response "${response}")
            set(reason "${response}, ${reason}")
        endif()
        if(attempt EQUAL 3)
            message(FATAL_ERROR "Could not download '${url}' (${code}, ${reason}).")
        endif()
        message(STATUS "Transfer failed (${code}, ${reason}). Retrying in ${attempt}s.")
        execute_process(COMMAND "${CMAKE_COMMAND}" -E sleep "${attempt}")
    endforeach()
endfunction()
