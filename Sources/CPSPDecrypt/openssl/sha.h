// The part of OpenSSL's SHA-256 API that ipl_decrypt.cpp uses, on top of CommonCrypto.
// ipl_decrypt.cpp writes the hash state directly (ctx->h) for its custom initial values.
#pragma once
#include <CommonCrypto/CommonDigest.h>

typedef union {
    CC_SHA256_CTX cc;
    struct {
        CC_LONG count[2];
        CC_LONG h[8];
        CC_LONG wbuf[16];
    };
} SHA256_CTX;

static inline int SHA256_Init(SHA256_CTX *ctx) { return CC_SHA256_Init(&ctx->cc); }
static inline int SHA256_Update(SHA256_CTX *ctx, const void *data, size_t len) {
    return CC_SHA256_Update(&ctx->cc, data, (CC_LONG)len);
}
static inline int SHA256_Final(unsigned char *md, SHA256_CTX *ctx) { return CC_SHA256_Final(md, &ctx->cc); }
static inline unsigned char *SHA256(const unsigned char *data, size_t len, unsigned char *md) {
    return CC_SHA256(data, (CC_LONG)len, md);
}
