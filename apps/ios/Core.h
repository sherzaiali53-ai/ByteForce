// =====================================================================
//  BYTE FORCE - Core.h: the list of engine functions the apps can call
//
//  What it is for:
//    A header file = a "menu" of functions in Core.cpp. App.mm (iPhone) and
//    bfcore_jni.cpp (Android) include it so they can call the C++ engine.
//    extern "C" makes the names plain C, so other languages can find them.
//
//  AI assistance: parts of this file were written with the help of an AI assistant
//  (Claude, by Anthropic). Our team reviewed it and can explain it.
// =====================================================================

#pragma once
#ifdef __cplusplus
extern "C" {
#endif
char* BFInitialize(const char* path);
char* BFRequest(const char* operation,const char* payload);
void BFFree(char* p);
#ifdef __cplusplus
}
#endif
