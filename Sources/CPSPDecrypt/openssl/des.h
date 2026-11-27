// The part of OpenSSL's DES API that pspdecrypt_lib.cpp uses, on top of CommonCrypto.
#pragma once
#include <CommonCrypto/CommonCryptor.h>
#include <string.h>

typedef unsigned char DES_cblock[8];
typedef struct { unsigned char key[8]; } DES_key_schedule;
#define DES_ENCRYPT 1
#define DES_DECRYPT 0

static inline void DES_set_key_unchecked(DES_cblock *key, DES_key_schedule *schedule) {
    memcpy(schedule->key, key, 8);
}

// CBC without padding; like OpenSSL's DES_cbc_encrypt, it does not update ivec.
static inline void DES_cbc_encrypt(const unsigned char *in, unsigned char *out, long length,
                                   DES_key_schedule *schedule, DES_cblock *ivec, int enc) {
    size_t moved = 0;
    CCCrypt(enc ? kCCEncrypt : kCCDecrypt, kCCAlgorithmDES, 0, schedule->key, kCCKeySizeDES,
            ivec, in, (size_t)length, out, (size_t)length, &moved);
}
