cmake_minimum_required(VERSION 3.28)
include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/Download.cmake")

set(expected f2c64843dcec312032b180c3b2f34b4cb26c4dcdaa7375a1601a3b1df11ef84d)
set(url "https://codeload.github.com/chocolate-doom/chocolate-doom/tar.gz/refs/tags/${TAG}")
set(archive "${CACHE_DIR}/${TAG}.tar.gz")
file(MAKE_DIRECTORY "${CACHE_DIR}")
if(NOT EXISTS "${archive}")
    doom_cpu_download("${url}" "${archive}.part" SHA256 "${expected}" "Chocolate Heretic")
    file(RENAME "${archive}.part" "${archive}" NO_REPLACE)
endif()
file(SHA256 "${archive}" actual)
if(NOT actual STREQUAL expected)
    message(FATAL_ERROR "Unexpected SHA256 for ${archive}")
endif()
file(ARCHIVE_EXTRACT INPUT "${archive}" DESTINATION "${WORK}")
execute_process(
    COMMAND patch -p1 -f -i "${CMAKE_CURRENT_LIST_DIR}/console.patch"
    WORKING_DIRECTORY "${WORK}/chocolate-doom-${TAG}/src"
    COMMAND_ERROR_IS_FATAL ANY
)
