#pragma once
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#define JK_PSAR_ERR_OPEN    -1
#define JK_PSAR_ERR_FORMAT  -2
#define JK_PSAR_ERR_EXTRACT -3

/// Extracts the flash files of a PSP firmware updater (EBOOT.PBP or DATA.PSAR) into out_dir/F0
/// and out_dir/F1, without decrypting them, like `pspdecrypt -e`. The tail of pspdecrypt's
/// output goes into log. Returns 0 on success.
int jk_psar_extract(const char *path, const char *out_dir, char *log, size_t log_size);

#ifdef __cplusplus
}
#endif
