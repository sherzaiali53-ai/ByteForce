# ======================================================================
#  BYTE FORCE - CMakeLists.txt: build instructions for the C++ part on Android
#
#  What it is for:
#    Tells Android Studio how to compile Core.cpp + bfcore_jni.cpp (C++17)
#    into the library "bfcore" that NativeCore.java loads.
#
#  AI assistance: parts of this file were written with the help of an AI assistant
#  (Claude, by Anthropic). Our team reviewed it and can explain it.
# ======================================================================

cmake_minimum_required(VERSION 3.22.1)
project(bfcore CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
# Shared C++ engine: the same Core.cpp the iPhone app uses.
set(BF_PROJECT "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../ios")
add_library(bfcore SHARED bfcore_jni.cpp "${BF_PROJECT}/Core.cpp")
target_include_directories(bfcore PRIVATE "${BF_PROJECT}")
