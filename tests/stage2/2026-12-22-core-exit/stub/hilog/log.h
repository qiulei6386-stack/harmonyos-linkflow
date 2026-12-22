// Host stand-in for HarmonyOS hilog: this check only needs the calls to compile.
#pragma once
#define LOG_APP 0
#define LOG_INFO 4
#define LOG_WARN 5
#define LOG_ERROR 6
#define OH_LOG_Print(...) ((void)0)
