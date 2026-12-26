cmake_minimum_required(VERSION 3.18)
project(dream LANGUAGES C CXX)
include(GNUInstallDirs)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
option(USE_QT "Build the Qt 6 GUI" ON)
option(CONSOLE "Build the standalone console instead of the GUI" OFF)
option(ENABLE_VENDORED_FDK "Build the DRM AAC and xHE-AAC codecs from libs/fdk-aac" OFF)
if(CONSOLE)
    set(USE_QT OFF)
endif()
if(ENABLE_VENDORED_FDK)
    include(cmake/VendoredFDK.cmake)
endif()
if(USE_QT)
    find_package(Qt6 6.4 REQUIRED COMPONENTS Widgets Network Xml)
    if(CMAKE_SYSTEM_NAME STREQUAL "Darwin" AND TARGET WrapOpenGL::WrapOpenGL)
        # Qt 6.8 can pick up the host's legacy AGL framework even when the
        # selected SDK no longer ships it. Keep the actual OpenGL dependency.
        set(dream_sdk "${CMAKE_OSX_SYSROOT}")
        if(NOT IS_ABSOLUTE "${dream_sdk}")
            execute_process(COMMAND xcrun --sdk macosx --show-sdk-path
                OUTPUT_VARIABLE dream_sdk OUTPUT_STRIP_TRAILING_WHITESPACE)
        endif()
        if(dream_sdk AND NOT EXISTS "${dream_sdk}/System/Library/Frameworks/AGL.framework")
            get_target_property(qt_gl_libs WrapOpenGL::WrapOpenGL INTERFACE_LINK_LIBRARIES)
            if(qt_gl_libs)
                list(REMOVE_ITEM qt_gl_libs "-framework AGL" "${WrapOpenGL_AGL}")
                set_property(TARGET WrapOpenGL::WrapOpenGL PROPERTY INTERFACE_LINK_LIBRARIES "${qt_gl_libs}")
            endif()
        endif()
    endif()
endif()

option(ENABLE_FDK_AAC "Use a system FDK AAC library" OFF)
option(ENABLE_BWS "Include the broadcast website viewer (Qt WebEngine)" OFF)
option(ENABLE_OPUS "Enable Opus" OFF)
option(ENABLE_SNDFILE "Enable libsndfile" OFF)
option(ENABLE_SPEEXDSP "Enable SpeexDSP resampling" OFF)
option(ENABLE_GPS "Enable gpsd" OFF)
option(ENABLE_HAMLIB "Enable Hamlib" OFF)
option(ENABLE_LIBPCAP "Enable pcap input" OFF)
option(ENABLE_FAAD2 "Link to system FAAD2 instead of loading it at runtime" OFF)
option(ENABLE_HARDENING "Enable compiler and linker hardening flags" ON)

find_package(Threads REQUIRED)
find_package(ZLIB REQUIRED)
if(NOT WIN32)
    find_package(PkgConfig REQUIRED)
endif()

# Use an explicit source list. src/ also contains obsolete drivers, dialogs
# and alternative implementations which cannot be linked together.
add_executable(dream)
include(cmake/Sources.cmake)
target_include_directories(dream PRIVATE . src)
target_compile_definitions(dream PRIVATE EXECUTABLE_NAME=dream HAVE_STDINT_H HAVE_LIBZ)
target_link_libraries(dream PRIVATE Threads::Threads ZLIB::ZLIB ${CMAKE_DL_LIBS})
if(WIN32)
    target_sources(dream PRIVATE src/windows/Pacer.cpp src/windows/platform_util.cpp src/windows/Sound.cpp)
    target_compile_definitions(dream PRIVATE UNICODE _UNICODE NOMINMAX _USE_MATH_DEFINES HAVE_SETUPAPI _CRT_SECURE_NO_WARNINGS)
    find_library(DL_LIBRARY dl REQUIRED)
    target_link_libraries(dream PRIVATE setupapi winmm ws2_32 "${DL_LIBRARY}")
    if(MSVC)
        # Parse WinSock and the SDK before legacy headers import std::byte
        # into the global namespace, including in generated Qt moc sources.
        target_compile_options(dream PRIVATE /bigobj /utf-8
            "$<$<COMPILE_LANGUAGE:CXX>:/FIwinsock2.h>")
    endif()
else()
    target_sources(dream PRIVATE src/linux/Pacer.cpp)
    target_compile_definitions(dream PRIVATE HAVE_DLFCN_H HAVE_MEMORY_H HAVE_STDLIB_H
        HAVE_STRINGS_H HAVE_STRING_H STDC_HEADERS HAVE_INTTYPES_H HAVE_SYS_STAT_H
        HAVE_SYS_TYPES_H HAVE_UNISTD_H)
    if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
        target_sources(dream PRIVATE src/linux/ConsoleIO.cpp)
        target_link_libraries(dream PRIVATE rt)
    endif()
endif()

# The Windows CI stages the vcpkg import libraries in one prefix.
function(dream_library module)
    if(WIN32)
        string(MAKE_C_IDENTIFIER "${module}" key)
        find_library(${key}_LIB NAMES ${ARGN} ${module} REQUIRED)
        target_link_libraries(dream PRIVATE "${${key}_LIB}")
    else()
        pkg_check_modules(${module} REQUIRED IMPORTED_TARGET ${module})
        target_link_libraries(dream PRIVATE PkgConfig::${module})
    endif()
endfunction()
dream_library(fftw3)
if(ENABLE_LIBPCAP)
    dream_library(libpcap wpcap)
    target_compile_definitions(dream PRIVATE HAVE_LIBPCAP)
    if(WIN32)
        dream_library(packet)
    endif()
endif()
if(ENABLE_VENDORED_FDK OR ENABLE_FDK_AAC)
    target_sources(dream PRIVATE src/sourcedecoders/fdk_aac_codec.cpp src/sourcedecoders/fdk_aac_enc_codec.cpp)
    target_compile_definitions(dream PRIVATE HAVE_LIBFDK_AAC HAVE_USAC)
    if(ENABLE_VENDORED_FDK)
        target_include_directories(dream PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/include")
        target_link_libraries(dream PRIVATE fdk-xhe-aac fdk-aac)
        target_compile_definitions(dream PRIVATE HAVE_LIBFDK_XHE_AAC)
    else()
        dream_library(fdk-aac)
    endif()
endif()
if(ENABLE_OPUS)
    dream_library(opus)
    target_compile_definitions(dream PRIVATE HAVE_LIBOPUS USE_OPUS_LIBRARY)
endif()
if(ENABLE_FAAD2)
    dream_library(faad2)
    target_compile_definitions(dream PRIVATE USE_FAAD2_LIBRARY)
endif()
if(ENABLE_SNDFILE)
    dream_library(sndfile)
    target_compile_definitions(dream PRIVATE HAVE_LIBSNDFILE)
endif()
if(ENABLE_SPEEXDSP)
    dream_library(speexdsp)
    target_sources(dream PRIVATE src/resample/speexresampler.cpp)
    target_compile_definitions(dream PRIVATE HAVE_SPEEX)
endif()
if(ENABLE_GPS)
    dream_library(libgps)
    target_compile_definitions(dream PRIVATE HAVE_LIBGPS)
endif()
if(ENABLE_HAMLIB)
    if(WIN32)
        include(FetchContent)
        set(HAMLIB_VERSION "4.7.2")
        set(HAMLIB_REPO    "https://github.com/Hamlib/Hamlib")

        add_custom_command(
            OUTPUT "${hamlib_prebuilt_SOURCE_DIR}/lib/msvc/libhamlib-4.lib"
            COMMAND lib.exe /machine:X64 "/def:${hamlib_prebuilt_SOURCE_DIR}/lib/msvc/libhamlib-4.def" "/out:${hamlib_prebuilt_SOURCE_DIR}/lib/msvc/libhamlib-4.lib"
            DEPENDS "${hamlib_prebuilt_SOURCE_DIR}/lib/msvc/libhamlib-4.def"
            VERBATIM)
            
        FetchContent_Declare(
            hamlib_prebuilt
            URL "${HAMLIB_REPO}/releases/download/${HAMLIB_VERSION}/hamlib-w64-${HAMLIB_VERSION}.zip"
            URL_HASH SHA256=8553bc6c5c6032e8debf99c017e98f58fed7e07e7c25d04815dc3e8bbe3304c7
            DOWNLOAD_EXTRACT_TIMESTAMP TRUE
        )
        FetchContent_MakeAvailable(hamlib_prebuilt)

        set(HAMLIB_DEF "${hamlib_prebuilt_SOURCE_DIR}/lib/msvc/libhamlib-4.def")
        set(HAMLIB_LIB "${hamlib_prebuilt_SOURCE_DIR}/lib/msvc/libhamlib-4.lib")
        
        add_custom_command(
            OUTPUT "${HAMLIB_LIB}"
            COMMAND lib.exe /machine:X64 "/def:${HAMLIB_DEF}" "/out:${HAMLIB_LIB}"
            DEPENDS "${HAMLIB_DEF}"
            COMMENT "Generating MSVC import library for Hamlib"
            VERBATIM
        )

        add_library(hamlib SHARED IMPORTED GLOBAL)
        
        add_custom_target(hamlib_importlib DEPENDS "${HAMLIB_LIB}")
        
        add_dependencies(hamlib hamlib_importlib)
        
        set_target_properties(hamlib PROPERTIES
            IMPORTED_LOCATION "${hamlib_prebuilt_SOURCE_DIR}/bin/libhamlib-4.dll"
            IMPORTED_IMPLIB   "${HAMLIB_LIB}"
            INTERFACE_INCLUDE_DIRECTORIES "${hamlib_prebuilt_SOURCE_DIR}/include"
        )

        target_link_libraries(dream PRIVATE hamlib)

        file(GLOB HAMLIB_RUNTIME_DLLS "${hamlib_prebuilt_SOURCE_DIR}/bin/*.dll")
        
        add_custom_command(TARGET dream POST_BUILD
            COMMAND ${CMAKE_COMMAND} -E copy_if_different
                ${HAMLIB_RUNTIME_DLLS}
                $<TARGET_FILE_DIR:dream>
            COMMENT "Copying Hamlib runtime DLLs"
        )

    else()
        dream_library(hamlib)
    endif()
    target_compile_definitions(dream PRIVATE HAVE_LIBHAMLIB)
    target_sources(dream PRIVATE src/util/Hamlib.cpp)
    if(USE_QT)
        target_sources(dream PRIVATE src/util-QT/Rig.cpp src/GUI-QT/RigDlg.cpp)
    endif()
endif()
if(USE_QT)
    set_target_properties(dream PROPERTIES AUTOMOC ON AUTOUIC ON AUTORCC ON)
    target_include_directories(dream PRIVATE src/GUI-QT src/util-QT src/main-Qt)
    target_link_libraries(dream PRIVATE Qt6::Widgets Qt6::Network Qt6::Xml dream_qwt)
    if(ENABLE_BWS)
        find_package(Qt6 REQUIRED COMPONENTS WebEngineWidgets)
        target_sources(dream PRIVATE src/GUI-QT/BWSViewer.cpp)
        target_link_libraries(dream PRIVATE Qt6::WebEngineWidgets)
    endif()
    if(WIN32)
        find_package(unofficial-qwt CONFIG REQUIRED)
        target_link_libraries(dream PRIVATE unofficial::qwt::qwt)
        set_target_properties(dream PROPERTIES WIN32_EXECUTABLE ON)
    else()
        target_link_libraries(dream PRIVATE dream_qwt)
    endif()
else()
    target_compile_definitions(dream PRIVATE NO_QT)
    target_sources(dream PRIVATE src/main.cpp)
endif()

include(cmake/audiobackends.cmake)
include(cmake/hardening.cmake)
install(TARGETS dream RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
if(UNIX)
    install(FILES linux/dream.1 DESTINATION ${CMAKE_INSTALL_MANDIR}/man1)
endif()

option(ENABLE_CODEC_TESTS "Build the Qt Test suites for the vendored DRM codecs" OFF)
if(ENABLE_CODEC_TESTS)
    if(NOT ENABLE_VENDORED_FDK)
        message(FATAL_ERROR "ENABLE_CODEC_TESTS requires ENABLE_VENDORED_FDK")
    endif()
    include(cmake/CodecTests.cmake)
endif()
