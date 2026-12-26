include(FetchContent)

set(HAMLIB_VERSION "4.7.2" CACHE STRING "Hamlib version")
set(HAMLIB_REPO "https://github.com/Hamlib/Hamlib" CACHE STRING "Hamlib repository")

FetchContent_Declare(
    hamlib_prebuilt
    URL "${HAMLIB_REPO}/releases/download/${HAMLIB_VERSION}/hamlib-w64-${HAMLIB_VERSION}.zip"
    URL_HASH SHA256=8553bc6c5c6032e8debf99c017e98f58fed7e07e7c25d04815dc3e8bbe3304c7
    DOWNLOAD_EXTRACT_TIMESTAMP TRUE
)

FetchContent_MakeAvailable(hamlib_prebuilt)

set(_HAMLIB_ROOT "${hamlib_prebuilt_SOURCE_DIR}")
set(_HAMLIB_BIN  "${_HAMLIB_ROOT}/bin")
set(_HAMLIB_INC  "${_HAMLIB_ROOT}/include")
set(_HAMLIB_DEF  "${_HAMLIB_ROOT}/lib/msvc/libhamlib-4.def")
set(_HAMLIB_LIB  "${_HAMLIB_ROOT}/lib/msvc/libhamlib-4.lib")
set(_HAMLIB_DLL  "${_HAMLIB_BIN}/libhamlib-4.dll")

# Generate MSVC import library
add_custom_command(
    OUTPUT "${_HAMLIB_LIB}"
    COMMAND lib.exe /machine:X64 "/def:${_HAMLIB_DEF}" "/out:${_HAMLIB_LIB}"
    DEPENDS "${_HAMLIB_DEF}"
    COMMENT "Generating MSVC import library for Hamlib"
    VERBATIM
)

add_custom_target(HamlibImportLib DEPENDS "${_HAMLIB_LIB}")

# Imported target
add_library(Hamlib SHARED IMPORTED GLOBAL)
add_dependencies(Hamlib HamlibImportLib)

set_target_properties(Hamlib PROPERTIES
    IMPORTED_LOCATION "${_HAMLIB_DLL}"
    IMPORTED_IMPLIB   "${_HAMLIB_LIB}"
    INTERFACE_INCLUDE_DIRECTORIES "${_HAMLIB_INC}"
)

# Runtime DLLs
file(GLOB _HAMLIB_RUNTIME_DLLS "${_HAMLIB_BIN}/*.dll")

set(HAMLIB_RUNTIME_DLLS ${_HAMLIB_RUNTIME_DLLS} CACHE INTERNAL "")
set(HAMLIB_FOUND TRUE)
