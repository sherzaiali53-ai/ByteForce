// =====================================================================
//  BYTE FORCE - bfcore_jni.cpp (C++ / JNI): connects Android to the C++ engine
//
//  What it is for:
//    JNI = Java Native Interface. Java cannot call C++ directly, so these
//    small functions sit in the middle: Java -> here -> Core.cpp -> back to Java.
//
//  AI assistance: parts of this file were written with the help of an AI assistant
//  (Claude, by Anthropic). Our team reviewed it and can explain it.
// =====================================================================

// Connects the shared C++ tracker engine (Core.cpp) to the Android app.
// Text crosses as UTF-8 byte arrays (not Java strings) so emoji and non-Latin text stay exact.
#include <jni.h>
#include <string>
#include "Core.h"

static std::string bytes(JNIEnv* env, jbyteArray a) {
    jsize n = env->GetArrayLength(a);
    std::string s(static_cast<size_t>(n), '\0');
    if (n) env->GetByteArrayRegion(a, 0, n, reinterpret_cast<jbyte*>(&s[0]));
    return s;
}
static jbyteArray result(JNIEnv* env, char* r) {
    std::string s = r ? r : "{\"error\":\"Engine failed\"}";
    BFFree(r);
    jbyteArray out = env->NewByteArray(static_cast<jsize>(s.size()));
    env->SetByteArrayRegion(out, 0, static_cast<jsize>(s.size()), reinterpret_cast<const jbyte*>(s.data()));
    return out;
}
extern "C" JNIEXPORT jbyteArray JNICALL
Java_com_byteforce_tracker_NativeCore_initialize(JNIEnv* env, jclass, jbyteArray path) {
    std::string p = bytes(env, path);
    return result(env, BFInitialize(p.c_str()));
}
extern "C" JNIEXPORT jbyteArray JNICALL
Java_com_byteforce_tracker_NativeCore_request(JNIEnv* env, jclass, jbyteArray op, jbyteArray payload) {
    std::string o = bytes(env, op), p = bytes(env, payload);
    return result(env, BFRequest(o.c_str(), p.c_str()));
}
