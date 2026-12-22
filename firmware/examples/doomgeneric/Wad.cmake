include_guard(GLOBAL)
set(DOOM_CPU_SHAREWARE_WAD "" CACHE FILEPATH "Local copy of the Doom 1.9 shareware IWAD")
set(doomgeneric_wad "${DOOM_CPU_DOWNLOAD_DIR}/doom-shareware/doom1.wad")
add_custom_target(
    doomgeneric-wad
    COMMAND
        "${CMAKE_COMMAND}" "-DINPUT=${DOOM_CPU_SHAREWARE_WAD}" "-DOUTPUT=${doomgeneric_wad}" -P
        "${CMAKE_CURRENT_LIST_DIR}/PrepareWad.cmake"
    BYPRODUCTS "${doomgeneric_wad}"
    VERBATIM
)
