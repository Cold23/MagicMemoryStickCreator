// pspdecrypt was written against an older libkirk with global state. This shim maps its calls
// onto CKirk's libkirk (PPSSPP's, with an explicit KirkState) so one copy is linked.
#pragma once
#include "../../CKirk/libkirk/kirk_engine.h"

#ifdef __cplusplus
extern "C" {
#endif
extern KirkState pd_kirk;
#ifdef __cplusplus
}
#endif

#define kirk_init() kirk_init(&pd_kirk)
#define sceUtilsBufferCopyWithRange(...) kirk_sceUtilsBufferCopyWithRange(&pd_kirk, __VA_ARGS__)
