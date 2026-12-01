# ComboShip COMBO_STATIC: turn one game module (soh / 2ship / comboui) into a single relocatable
# object whose ONLY global symbols are its combo ABI (COMBO_EXPORT). Run in script mode (-P) at
# build time by combo_static_module() in ComboStatic.cmake.
#
# Why: the shared-library build gives every module its own symbol namespace (a DLL on Windows,
# -fvisibility=hidden .so on ELF). Platforms without a dynamic loader (Nintendo Switch homebrew)
# have to link everything into one executable, where soh and 2ship would collide on thousands of
# identical decomp names (gSaveContext, Actor_Spawn, ...). Partially linking each module and
# localizing everything but its exports reproduces the DLL boundary inside one static link.
#
# Inputs (-D):
#   LINKER           ld (CMAKE_LINKER)
#   OBJCOPY          objcopy (CMAKE_OBJCOPY)
#   READELF          readelf (CMAKE_READELF)
#   MODULE_NAME      soh / 2ship / comboui (for messages)
#   MODULE_ARCHIVE   the module's static archive (all of it is pulled in: --whole-archive)
#   PRIVATE_ARCHIVES ';'-list of archives the module gets a PRIVATE copy of, exactly as each game
#                    .so/.dll statically embeds its own today (ZAPDLib, OTRExporter, torch, ...).
#                    Only members the module actually references are pulled.
#   WHOLE_PRIVATE_ARCHIVES ';'-list of private archives to embed WHOLE (self-registering code such
#                    as OTRExporter's exporters, which the shared build links --whole-archive)
#   OUT_OBJECT       localized relocatable object to produce
#   OUT_EXPORTS      text file: one combo-ABI symbol per line (strong, default visibility)
#
# Requirements this script relies on (see docs/SWITCH.md):
#   * modules compiled with -fvisibility=hidden (+ -fvisibility-inlines-hidden), so default
#     visibility == COMBO_EXPORT;
#   * on GCC/ELF-Linux, -fno-gnu-unique: objcopy cannot localize STB_GNU_UNIQUE symbols (function-
#     local statics of inline functions), and two copies would then collide. devkitA64 (newlib)
#     never emits them, so this only matters for the desktop-Linux test build.
#   * --force-group-allocation: without it the partial link keeps C++ COMDAT groups, and the final
#     link deduplicates them ACROSS modules by signature even after localization -> "defined in
#     discarded section" errors, or worse, one module silently using the other's inline copy.

cmake_minimum_required(VERSION 3.20)

foreach(_v LINKER OBJCOPY READELF MODULE_NAME MODULE_ARCHIVE OUT_OBJECT OUT_EXPORTS)
    if(NOT DEFINED ${_v} OR "${${_v}}" STREQUAL "")
        message(FATAL_ERROR "ComboPartialLink: ${_v} not set")
    endif()
endforeach()

set(_combined "${OUT_OBJECT}.combined.o")
set(_symdump "${OUT_OBJECT}.symbols.txt")

# 1. Partial link: whole module archive + on-demand members of its private archives.
set(_private_args "")
if(PRIVATE_ARCHIVES)
    set(_private_args --start-group ${PRIVATE_ARCHIVES} --end-group)
endif()
execute_process(
    COMMAND "${LINKER}" -r --force-group-allocation -o "${_combined}"
            --whole-archive "${MODULE_ARCHIVE}" ${WHOLE_PRIVATE_ARCHIVES} --no-whole-archive
            ${_private_args}
    RESULT_VARIABLE _rc
    ERROR_VARIABLE _err)
if(NOT _rc EQUAL 0)
    message(FATAL_ERROR "ComboPartialLink(${MODULE_NAME}): partial link failed:\n${_err}")
endif()

# 2. Classify the module's defined, non-local symbols. readelf -sW columns:
#      Num: Value Size Type Bind Vis Ndx Name
#    keep   = DEFAULT visibility, any binding. Stays global, which is exactly what the shared build
#             does: hidden symbols are private to the module, default ones are process-wide.
#             - strong (GLOBAL) default C symbols are the combo ABI (COMBO_EXPORT) -> lookup table;
#               strong default C++ (mangled) ones are NOT kept: see below;
#             - WEAK default symbols are vague-linkage instantiations from headers that force
#               default visibility (libstdc++'s namespace std, ...). The dynamic linker merges
#               these across modules at runtime; leaving them global lets the static link merge
#               them the same way instead of colliding.
function(_combo_classify_symbols obj out_keep out_strong out_nonlocal)
    execute_process(COMMAND "${READELF}" -sW "${obj}" OUTPUT_FILE "${_symdump}" RESULT_VARIABLE _r)
    if(NOT _r EQUAL 0)
        message(FATAL_ERROR "ComboPartialLink(${MODULE_NAME}): readelf failed on ${obj}")
    endif()
    file(STRINGS "${_symdump}" _lines REGEX " (GLOBAL|WEAK|UNIQUE) ")
    set(_keep "")
    set(_strong "")
    set(_all "")
    foreach(_l IN LISTS _lines)
        if(_l MATCHES "^ *[0-9]+: +[0-9a-fA-F]+ +[0-9]+ +[A-Z_]+ +(GLOBAL|WEAK|UNIQUE) +([A-Z]+) +([A-Z0-9]+) +([^ ]+)")
            set(_bind "${CMAKE_MATCH_1}")
            set(_vis "${CMAKE_MATCH_2}")
            set(_ndx "${CMAKE_MATCH_3}")
            set(_name "${CMAKE_MATCH_4}")
            if(_ndx STREQUAL "UND")
                continue()
            endif()
            list(APPEND _all "${_name}")
            if(_vis STREQUAL "DEFAULT")
                if(_bind STREQUAL "GLOBAL")
                    # The combo ABI is extern "C" only (every COMBO_EXPORT is), and the launcher
                    # looks exports up by their plain C names. A strong default-visibility C++
                    # (mangled) definition therefore comes from a bundled library that forces
                    # default visibility on its classes - e.g. ZAPDTR's tinyxml2 (TINYXML2_LIB)
                    # inside each game's private ZAPD copy - and two games' strong copies would
                    # collide. Localize it: each module keeps its private copy, like everything
                    # else it embeds.
                    if(NOT _name MATCHES "^_Z")
                        list(APPEND _keep "${_name}")
                        list(APPEND _strong "${_name}")
                    endif()
                else()
                    list(APPEND _keep "${_name}")
                endif()
            endif()
        endif()
    endforeach()
    foreach(_v _keep _strong _all)
        list(REMOVE_DUPLICATES ${_v})
        list(SORT ${_v})
    endforeach()
    set(${out_keep} "${_keep}" PARENT_SCOPE)
    set(${out_strong} "${_strong}" PARENT_SCOPE)
    set(${out_nonlocal} "${_all}" PARENT_SCOPE)
endfunction()

_combo_classify_symbols("${_combined}" _keep _exports _ignored)
list(LENGTH _exports _n_exports)
list(LENGTH _keep _n_keep)
if(_n_exports EQUAL 0)
    message(FATAL_ERROR "ComboPartialLink(${MODULE_NAME}): no strong default-visibility symbols found. "
                        "Is the module compiled with -fvisibility=hidden and are COMBO_EXPORT symbols present?")
endif()
list(JOIN _exports "\n" _exports_text)
file(WRITE "${OUT_EXPORTS}" "${_exports_text}\n")
set(_keepfile "${OUT_OBJECT}.keep.txt")
list(JOIN _keep "\n" _keep_text)
file(WRITE "${_keepfile}" "${_keep_text}\n")

# 3. Localize everything else.
execute_process(
    COMMAND "${OBJCOPY}" "--keep-global-symbols=${_keepfile}" "${_combined}" "${OUT_OBJECT}"
    RESULT_VARIABLE _rc
    ERROR_VARIABLE _err)
if(NOT _rc EQUAL 0)
    message(FATAL_ERROR "ComboPartialLink(${MODULE_NAME}): objcopy failed:\n${_err}")
endif()

# 4. Verify: anything still global that wasn't meant to be would collide with the other module.
_combo_classify_symbols("${OUT_OBJECT}" _k2 _s2 _still_global)
set(_leaks "${_still_global}")
list(REMOVE_ITEM _leaks ${_keep})
list(LENGTH _leaks _n_leaks)
if(_n_leaks GREATER 0)
    list(SUBLIST _leaks 0 25 _show)
    list(JOIN _show "\n  " _show)
    message(FATAL_ERROR "ComboPartialLink(${MODULE_NAME}): ${_n_leaks} non-export symbol(s) are still global "
                        "after localization (STB_GNU_UNIQUE? add -fno-gnu-unique):\n  ${_show}")
endif()

file(REMOVE "${_combined}" "${_symdump}" "${_keepfile}")
math(EXPR _n_merged "${_n_keep} - ${_n_exports}")
message(STATUS "ComboPartialLink(${MODULE_NAME}): ${_n_exports} combo ABI exports, "
               "${_n_merged} weak default-visibility symbols left mergeable, everything else localized")
