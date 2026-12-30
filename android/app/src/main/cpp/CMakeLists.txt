# proot and its loader, for Claude Code on this device. See README.md.
cmake_minimum_required(VERSION 3.22.1)
project(ardoise_linux C ASM)

if(ANDROID_ABI STREQUAL "arm64-v8a")
    set(loader_address 0x5400000000)
elseif(ANDROID_ABI STREQUAL "x86_64")
    set(loader_address 0x600000000000)
else()
    return() # Claude Code is only made for these two
endif()

set(proot "${CMAKE_CURRENT_SOURCE_DIR}/proot")
file(GLOB_RECURSE sources CONFIGURE_DEPENDS "${proot}/*.c")
list(FILTER sources EXCLUDE REGEX "/proot/loader/")

file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/build.h" [=[
#pragma once
#define VERSION "5.1.107-ardoise"
#define HAVE_PROCESS_VM 1
#define HAVE_SECCOMP_FILTER 1
]=])

add_executable(loader "${proot}/loader/loader.c" "${proot}/loader/assembly.S")
target_include_directories(loader PRIVATE "${proot}")
target_compile_options(loader PRIVATE -fPIC -ffreestanding)
target_link_options(loader PRIVATE -static -nostdlib
    "-Wl,--build-id=none,-Ttext=${loader_address},--rosegment,-z,noexecstack")

add_executable(proot ${sources} talloc/talloc.c shmem/shmem.c)
target_include_directories(proot PRIVATE "${proot}" talloc shmem "${CMAKE_CURRENT_BINARY_DIR}")
target_compile_definitions(proot PRIVATE
    _GNU_SOURCE _FILE_OFFSET_BITS=64 ARG_MAX=131072
    WITH_LIBANDROID_SHMEM _PATH_TMP="/data/local/tmp/"
    PROOT_UNBUNDLE_LOADER="." # it's told where: PROOT_LOADER
    __STDC_WANT_LIB_EXT1__=1 TALLOC_BUILD_VERSION_MAJOR=2 TALLOC_BUILD_VERSION_MINOR=4 TALLOC_BUILD_VERSION_RELEASE=3)
target_compile_options(proot PRIVATE -O2 -w "SHELL:-include string.h" "SHELL:-include fcntl.h" "SHELL:-include ${CMAKE_CURRENT_SOURCE_DIR}/shmem/shm.h")
target_link_options(proot PRIVATE -Wl,-z,noexecstack)
target_link_libraries(proot PRIVATE log android)

if(ANDROID_ABI STREQUAL "arm64-v8a")
    target_link_options(loader PRIVATE -Wl,-u,pokedata_workaround)
    set(info "${CMAKE_CURRENT_BINARY_DIR}/loader_info.c")
    add_custom_command(OUTPUT "${info}"
        COMMAND "${CMAKE_COMMAND}" "-DREADELF=${CMAKE_READELF}" "-DLOADER=$<TARGET_FILE:loader>" "-DOUTPUT=${info}"
                -P "${CMAKE_CURRENT_SOURCE_DIR}/loader_info.cmake"
        DEPENDS loader loader_info.cmake VERBATIM)
    target_sources(proot PRIVATE "${info}")
endif()

foreach(program loader proot)
    # some devices have pages of 16 kB
    target_link_options(${program} PRIVATE -Wl,-z,max-page-size=16384)
    add_library(ardoise-${program} SHARED carrier.c)
    add_dependencies(ardoise-${program} ${program})
    add_custom_command(TARGET ardoise-${program} POST_BUILD
        COMMAND "${CMAKE_COMMAND}" -E copy "$<TARGET_FILE:${program}>" "$<TARGET_FILE:ardoise-${program}>")
endforeach()
