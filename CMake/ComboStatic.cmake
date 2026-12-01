# ComboShip COMBO_STATIC: one executable instead of ComboShip + libultraship/soh/2ship/comboui shared
# libraries. Required for Nintendo Switch homebrew (no dynamic loader); also buildable on desktop
# Linux, which is how it is meant to be debugged before going near a console.
#
# How it works (details in docs/SWITCH.md):
#   * libultraship becomes a STATIC library, linked once, first, with --whole-archive, so its static
#     initializers run before any module's (in the shared build it is loaded first, too).
#   * soh, 2ship and comboui become STATIC archives. Each is partially linked into one relocatable
#     object and every symbol except its COMBO_EXPORT ABI is localized (ComboPartialLink.cmake).
#   * A generated table (ComboStaticSymbols.cmake) maps export names to addresses; Combo_ResolveSym
#     and the launcher's GetSym look names up there instead of dlsym/GetProcAddress.
#   * The modules' own link dependencies (SDL2, glad, audio libs, ...) move to the executable.

option(COMBO_STATIC "Link libultraship, soh, 2ship and comboui into the ComboShip executable" OFF)
if(CMAKE_SYSTEM_NAME STREQUAL "NintendoSwitch" AND NOT COMBO_STATIC)
    message(STATUS "ComboShip: Nintendo Switch has no dynamic loader; forcing COMBO_STATIC=ON")
    set(COMBO_STATIC ON CACHE BOOL "" FORCE)
endif()

if(COMBO_STATIC)
    if(MSVC OR APPLE)
        message(FATAL_ERROR "COMBO_STATIC relies on ELF partial linking (ld -r + objcopy); "
                            "it is supported on Linux and Nintendo Switch only.")
    endif()
    include(CMakeFindBinUtils)
    foreach(_tool CMAKE_LINKER CMAKE_OBJCOPY CMAKE_READELF)
        if(NOT ${_tool})
            message(FATAL_ERROR "COMBO_STATIC needs ${_tool} (binutils) but CMake did not find it")
        endif()
    endforeach()
    add_compile_definitions(COMBO_STATIC)
    set(COMBO_MODULE_LIBTYPE STATIC)
    set(COMBO_LUS_LIBTYPE STATIC)
    message(STATUS "ComboShip: COMBO_STATIC=ON (single executable)")
else()
    set(COMBO_MODULE_LIBTYPE SHARED)
    set(COMBO_LUS_LIBTYPE SHARED)
endif()

# Archives every module gets its own private copy of, exactly as each game .so/.dll statically
# embeds them today (the top-level CMakeLists marks them hidden for the same reason). Only the
# members a module references are pulled into its partial link.
set(COMBO_STATIC_PRIVATE_ARCHIVE_TARGETS
    ZAPDLib OTRExporter storm torch yaml-cpp BinaryTools N64Graphics tinyxml2 zlibstatic)
# Of those, the ones a module must embed WHOLE: they register themselves from static constructors
# that nothing references (OTRExporter's exporters), which the shared build gets by linking them
# --whole-archive. Under COMBO_STATIC, ZAPD names OTRExporter as a plain dependency instead
# (ZAPDTR/ZAPD/CMakeLists.txt), and the --whole-archive happens here, inside each module.
set(COMBO_STATIC_WHOLE_ARCHIVE_TARGETS OTRExporter)

# Nothing is dlopen'ed in a single executable. On Switch there is no libdl at all, but the
# platform still reports CMAKE_DL_LIBS=dl; drop it from module deps and the executable.
if(COMBO_STATIC AND CMAKE_SYSTEM_NAME STREQUAL "NintendoSwitch")
    set(COMBO_DL_LIBS "")
else()
    set(COMBO_DL_LIBS ${CMAKE_DL_LIBS})
endif()

# combo_static_module(<target>)
# Call at the END of the module's own CMakeLists (same directory that defined it): its link
# dependencies are re-declared on <target>_linkdeps from there, so imported targets that only exist
# in that directory's scope (SDL2_net on Switch, mm's Find-module audio targets, ...) still resolve
# when the executable links them. Produces <target>_module.o + <target>_exports.txt at build time.
function(combo_static_module tgt)
    if(NOT COMBO_STATIC)
        return()
    endif()
    # STB_GNU_UNIQUE (GCC on glibc targets) cannot be localized by objcopy; see ComboPartialLink.cmake.
    target_compile_options(${tgt} PRIVATE $<$<COMPILE_LANG_AND_ID:CXX,GNU>:-fno-gnu-unique>)

    set(_dir "${CMAKE_BINARY_DIR}/combo-static")
    set(_obj "${_dir}/${tgt}_module.o")
    set(_exp "${_dir}/${tgt}_exports.txt")

    # Private archives = the ones in COMBO_STATIC_PRIVATE_ARCHIVE_TARGETS that this module actually
    # links, directly or through another private archive (torch -> yaml-cpp, ...). Only those: e.g.
    # on Switch the games don't link ZAPDLib, and it must not be dragged into that build.
    set(_private "")
    set(_private_whole "")
    set(_private_deps "")
    get_target_property(_queue ${tgt} LINK_LIBRARIES)
    while(_queue)
        list(POP_FRONT _queue _p)
        if(NOT _p IN_LIST COMBO_STATIC_PRIVATE_ARCHIVE_TARGETS OR _p IN_LIST _private_deps OR NOT TARGET ${_p})
            continue()
        endif()
        get_target_property(_type ${_p} TYPE)
        get_target_property(_imported ${_p} IMPORTED)
        if(NOT _type STREQUAL "STATIC_LIBRARY" OR _imported)
            continue()
        endif()
        if(_p IN_LIST COMBO_STATIC_WHOLE_ARCHIVE_TARGETS)
            list(APPEND _private_whole "$<TARGET_FILE:${_p}>")
        else()
            list(APPEND _private "$<TARGET_FILE:${_p}>")
        endif()
        list(APPEND _private_deps ${_p})
        target_compile_options(${_p} PRIVATE $<$<COMPILE_LANG_AND_ID:CXX,GNU>:-fno-gnu-unique>)
        get_target_property(_sub ${_p} LINK_LIBRARIES)
        if(_sub)
            list(APPEND _queue ${_sub})
        endif()
    endwhile()
    message(STATUS "COMBO_STATIC: ${tgt} embeds private copies of: ${_private_deps}")

    # The module's link deps, minus libultraship (whole-archive, first) and generator expressions
    # such as $<TARGET_OBJECTS:pathconf> (linked explicitly where needed).
    # The private archives STAY in this list even though their code is already inside the module
    # object: linking them is how CMake carries their own dependencies (ZAPDLib -> libpng, ...) to
    # the executable, resolved in the right directory scope. Their members are never actually
    # pulled: everything the modules use from them is defined (locally) in the module objects, so
    # no undefined reference is left for these archives to satisfy.
    set(_skip libultraship)
    if(CMAKE_SYSTEM_NAME STREQUAL "NintendoSwitch")
        list(APPEND _skip dl -ldl)
    endif()
    set(_deps "")
    get_target_property(_libs ${tgt} LINK_LIBRARIES)
    foreach(_l IN LISTS _libs)
        if(_l STREQUAL "" OR _l MATCHES "^\\$<" OR _l MATCHES "^::@" OR _l IN_LIST _skip)
            continue()
        endif()
        list(APPEND _deps "${_l}")
    endforeach()
    add_library(${tgt}_linkdeps INTERFACE)
    target_link_libraries(${tgt}_linkdeps INTERFACE ${_deps})

    add_custom_command(
        OUTPUT "${_obj}" "${_exp}"
        COMMAND ${CMAKE_COMMAND} -E make_directory "${_dir}"
        COMMAND ${CMAKE_COMMAND}
            "-DLINKER=${CMAKE_LINKER}"
            "-DOBJCOPY=${CMAKE_OBJCOPY}"
            "-DREADELF=${CMAKE_READELF}"
            "-DMODULE_NAME=${tgt}"
            "-DMODULE_ARCHIVE=$<TARGET_FILE:${tgt}>"
            "-DPRIVATE_ARCHIVES=${_private}"
            "-DWHOLE_PRIVATE_ARCHIVES=${_private_whole}"
            "-DOUT_OBJECT=${_obj}"
            "-DOUT_EXPORTS=${_exp}"
            -P "${CMAKE_SOURCE_DIR}/CMake/ComboPartialLink.cmake"
        DEPENDS ${tgt} $<TARGET_FILE:${tgt}> ${_private_deps} "${CMAKE_SOURCE_DIR}/CMake/ComboPartialLink.cmake"
        COMMENT "COMBO_STATIC: partial-linking and localizing ${tgt}"
        VERBATIM)
    add_custom_target(${tgt}_module DEPENDS "${_obj}" "${_exp}")
    set_property(GLOBAL APPEND PROPERTY COMBO_STATIC_MODULES ${tgt})
endfunction()

# combo_static_link(<exe>)
# Links every module registered with combo_static_module() into <exe>.
function(combo_static_link exe)
    if(NOT COMBO_STATIC)
        return()
    endif()
    get_property(_modules GLOBAL PROPERTY COMBO_STATIC_MODULES)
    set(_dir "${CMAKE_BINARY_DIR}/combo-static")
    set(_objs "")
    set(_exps "")
    foreach(_m IN LISTS _modules)
        list(APPEND _objs "${_dir}/${_m}_module.o")
        list(APPEND _exps "${_dir}/${_m}_exports.txt")
        add_dependencies(${exe} ${_m}_module)
    endforeach()

    set(_table "${_dir}/ComboStaticSymbols.c")
    add_custom_command(
        OUTPUT "${_table}"
        COMMAND ${CMAKE_COMMAND} "-DEXPORT_FILES=${_exps}" "-DOUT_SOURCE=${_table}"
                -P "${CMAKE_SOURCE_DIR}/CMake/ComboStaticSymbols.cmake"
        DEPENDS ${_exps} "${CMAKE_SOURCE_DIR}/CMake/ComboStaticSymbols.cmake"
        COMMENT "COMBO_STATIC: generating combo ABI symbol table"
        VERBATIM)

    set_source_files_properties(${_objs} PROPERTIES EXTERNAL_OBJECT TRUE GENERATED TRUE)
    target_sources(${exe} PRIVATE "${_table}" ${_objs})

    # libultraship first and whole: its static initializers must run before the modules' (link
    # options precede <OBJECTS> on the link line), and nothing in it may be dropped just because the
    # launcher itself doesn't reference it - the modules do.
    target_link_options(${exe} PRIVATE "LINKER:--whole-archive,$<TARGET_FILE:libultraship>,--no-whole-archive")
    target_link_libraries(${exe} PRIVATE libultraship)

    # The modules' own link dependencies (declared from their own directories, see above).
    foreach(_m IN LISTS _modules)
        target_link_libraries(${exe} PRIVATE ${_m}_linkdeps)
    endforeach()
endfunction()
