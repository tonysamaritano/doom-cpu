file(STRINGS "${ROUTE_LOG}" version REGEX "^OpenROAD " LIMIT_COUNT 1)
file(
    WRITE "${REPORT}"
    "design=${DESIGN}\nconfig=${CONFIG}\nplatform=${PLATFORM}\nopenroad=${version}\n\nSHA-256\n"
)
foreach(input IN LISTS INPUTS)
    file(SHA256 "${input}" digest)
    cmake_path(GET input FILENAME name)
    file(APPEND "${REPORT}" "${digest}  ${name}\n")
endforeach()
