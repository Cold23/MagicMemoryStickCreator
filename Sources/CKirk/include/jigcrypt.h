#ifndef JIGCRYPT_H
#define JIGCRYPT_H

#include <stddef.h>
#include <stdint.h>

#define JK_MSID_SIZE 0x10
#define JK_BANNER_SIZE 0x80
#define JK_HEADER_SIZE 0x150

#define JK_ERR_ARGUMENT (-1)
#define JK_ERR_NOMEM (-2)
#define JK_ERR_TRUNCATED (-0xCD)
#define JK_ERR_SHA1_MISMATCH (-0x12E)
#define JK_ERR_MSID_MISMATCH (-0x12F)

/// Encrypts a decrypted JigKick PRX into a `.prx.enc` bound to one Memory Stick ID.
/// On success returns 0 and stores a malloc'd buffer in `*out` that the caller frees.
int jk_prx_encrypt(const uint8_t *plain, size_t plain_size,
                   const uint8_t msid[JK_MSID_SIZE], const uint8_t banner[JK_BANNER_SIZE],
                   uint8_t **out, size_t *out_size);

/// Decrypts a `.prx.enc`. The output is zero-padded to a 16-byte boundary, like decrypt_sp.
/// On success returns 0 and stores a malloc'd buffer in `*out` that the caller frees.
int jk_prx_decrypt(const uint8_t *enc, size_t enc_size, const uint8_t msid[JK_MSID_SIZE],
                   uint8_t **out, size_t *out_size, uint8_t banner_out[JK_BANNER_SIZE]);

#endif
