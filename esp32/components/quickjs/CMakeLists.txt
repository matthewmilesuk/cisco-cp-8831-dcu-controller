# The engine itself is fetched by fetch.sh, unchanged
if(NOT CMAKE_BUILD_EARLY_EXPANSION AND NOT EXISTS ${CMAKE_CURRENT_LIST_DIR}/src/quickjs.c)
    message(FATAL_ERROR "Run ./fetch.sh first")
endif()
idf_component_register(SRCS src/quickjs.c src/libregexp.c src/libunicode.c src/cutils.c src/xsum.c INCLUDE_DIRS src REQUIRES pthread)
target_compile_options(${COMPONENT_LIB} PRIVATE -w -O2 -Wno-incompatible-pointer-types -Wno-error)
target_compile_definitions(${COMPONENT_LIB} PRIVATE _GNU_SOURCE)
