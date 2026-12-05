// =====================================================================
//  BYTE FORCE - NativeCore.java: the Java door to our C++ engine
//
//  What it is for:
//    Loads the C++ library "bfcore" (built from Core.cpp) and lists the C++
//    functions Java can call. "native" means: the real code is in C++.
//
//  AI assistance: parts of this file were written with the help of an AI assistant
//  (Claude, by Anthropic). Our team reviewed it and can explain it.
// =====================================================================

package com.byteforce.tracker;

/** The shared C++ tracker engine (Project/Core.cpp). Text goes in and out as UTF-8 bytes. */
final class NativeCore {
    static { System.loadLibrary("bfcore"); }
    private NativeCore() {}
    static native byte[] initialize(byte[] path);
    static native byte[] request(byte[] op, byte[] payload);
}
