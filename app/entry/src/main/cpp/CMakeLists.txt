cmake_minimum_required(VERSION 3.5.0)
project(linkflow_napi)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

if(DEFINED PACKAGE_FIND_FILE)
    include(${PACKAGE_FIND_FILE})
endif()

include_directories(
    ${NATIVERENDER_ROOT_PATH}
    ${NATIVERENDER_ROOT_PATH}/include
)

add_library(linkflow_napi SHARED
    napi_init.cpp
    singbox_loader.cpp
    net_protector.cpp
)

# Note: libsingbox.so is intentionally loaded at runtime via dlopen() rather than hard-linked here
# so DevEco Studio can compile & test the C++ NAPI bridge cleanly before cross-compiling Go.
target_link_libraries(linkflow_napi PUBLIC
    libace_napi.z.so
    libhilog_ndk.z.so
    libnet_connection.so
    dl
)
