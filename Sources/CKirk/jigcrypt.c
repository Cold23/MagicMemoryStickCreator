// JigKick PRX re-encryption, ported from decrypt_sp (mathieulh, SSL, zecoxao, Yoti;
// mirror: https://github.com/ErikPshat/decrypt_sp). The KIRK steps and offsets are kept
// as in the original; global state became locals and 32-bit stores became put32().

#include <stdlib.h>
#include <string.h>

#include "include/jigcrypt.h"
#include "libkirk/kirk_engine.h"

static const uint8_t key0[0x70] = {
	0x39, 0x81, 0xE2, 0x63, 0x96, 0xF5, 0x0D, 0x48, 0xDB, 0xCF, 0x76, 0xCF, 0x91, 0x9F, 0xF6, 0xF1,
	0x13, 0x11, 0xF9, 0x0A, 0xB7, 0x87, 0x2E, 0x4C, 0xC9, 0x14, 0x03, 0xC4, 0x11, 0x4E, 0x38, 0xF8,
	0x96, 0xD4, 0x56, 0x68, 0x9D, 0xB0, 0x61, 0x9C, 0x81, 0xCF, 0xB3, 0x4B, 0x7D, 0xDC, 0xF1, 0x75,
	0xDF, 0x4D, 0x5A, 0x9F, 0x00, 0x76, 0xAD, 0x54, 0x5E, 0x5E, 0x40, 0x28, 0xDF, 0x36, 0x38, 0x17,
	0x23, 0x28, 0x80, 0x08, 0x00, 0x82, 0xDD, 0xF2, 0x5F, 0xCC, 0x45, 0x9A, 0x9B, 0x9D, 0x83, 0x07,
	0x2D, 0x8A, 0x57, 0x1E, 0x03, 0xAC, 0x9C, 0x9E, 0xC8, 0x1C, 0x46, 0xA3, 0x5C, 0xE4, 0x11, 0xE5,
	0x47, 0xA3, 0x62, 0xA8, 0x5B, 0xBD, 0xA1, 0x8D, 0xFB, 0xCA, 0xF4, 0xD2, 0xFC, 0xE6, 0xC8, 0x31
};

static void put32(uint8_t *p, size_t off, uint32_t v) {
	p[off] = (uint8_t)v;
	p[off + 1] = (uint8_t)(v >> 8);
	p[off + 2] = (uint8_t)(v >> 16);
	p[off + 3] = (uint8_t)(v >> 24);
}

static uint32_t get32(const uint8_t *p, size_t off) {
	return (uint32_t)p[off] | (uint32_t)p[off + 1] << 8 | (uint32_t)p[off + 2] << 16 | (uint32_t)p[off + 3] << 24;
}

static void kirk7_header(uint8_t *p, uint32_t mode, uint32_t keyseed, uint32_t size) {
	put32(p, 0x0, mode);
	put32(p, 0x4, 0);
	put32(p, 0x8, 0);
	put32(p, 0xC, keyseed);
	put32(p, 0x10, size);
}

static int decrypt_in_place(KirkState *kirk, uint8_t *buf, const uint8_t *msid, uint8_t *banner,
                            size_t *data_offset, uint32_t *data_size) {
	uint8_t header_p1[0xB0];
	uint8_t header_p2[0x80];
	int ret;

	memcpy(header_p1, buf, 0xB0);
	if ((ret = kirk_init(kirk)) != 0) return ret;

	kirk7_header(buf, 4, 1, 0x80);
	memcpy(buf + 0x14, msid, 0x10);
	memcpy(buf + 0x24, key0, 0x70);
	if ((ret = kirk_CMD4(kirk, buf, buf, 0x80)) != 0) return ret;
	memcpy(header_p2, buf + 0x14, 0x80);

	put32(buf, 0, 0xAC);
	memcpy(buf + 0x4, header_p2 + 0x6C, 0x14);
	memcpy(buf + 0x18, header_p1 + 0x18, 0x80);
	if ((ret = kirk_CMD11(kirk, buf, buf, 0xAC)) != 0) return ret;
	if (memcmp(header_p1 + 0x4, buf, 0x14) != 0) return JK_ERR_SHA1_MISMATCH;

	kirk7_header(buf + 0x18, 5, 0x41, 0x80);
	memcpy(buf + 0x2C, header_p1 + 0x30, 0x80);
	if ((ret = kirk_CMD7(kirk, buf + 0x18, buf + 0x18, 0x80)) != 0) return ret;
	for (int i = 0; i < 0x80; i++) buf[0x18 + i] ^= header_p2[i];

	kirk7_header(buf + 0x4, 5, 0x41, 0x80);
	if ((ret = kirk_CMD7(kirk, buf + 0x4, buf + 0x4, 0x80)) != 0) return ret;
	if (memcmp(buf + 0x14, msid, 0x10) != 0) return JK_ERR_MSID_MISMATCH;

	memmove(buf + 0x30, buf + 0x4, 0x80);
	memcpy(buf + 0x40, buf + 0x30, 0x10);
	memcpy(banner, buf + 0xD0, 0x80);

	uint32_t predata_size = get32(buf, 0xB4);
	*data_size = get32(buf, 0xB0);
	*data_offset = 0x40 + 0x90 + predata_size;
	return kirk_CMD1(kirk, buf + *data_offset, buf + 0x40, (int)(0x90 + *data_size + predata_size));
}

int jk_prx_decrypt(const uint8_t *enc, size_t enc_size, const uint8_t msid[JK_MSID_SIZE],
                   uint8_t **out, size_t *out_size, uint8_t banner_out[JK_BANNER_SIZE]) {
	if (!enc || !msid || !out || !out_size) return JK_ERR_ARGUMENT;
	if (enc_size < JK_HEADER_SIZE) return JK_ERR_TRUNCATED;

	uint32_t declared = get32(enc, 0xB0);
	uint32_t predata = get32(enc, 0xB4);
	if (predata != 0x80 || enc_size - JK_HEADER_SIZE < declared) return JK_ERR_TRUNCATED;

	uint8_t *buf = calloc(1, enc_size + 0x40);
	if (!buf) return JK_ERR_NOMEM;
	memcpy(buf, enc, enc_size);

	uint8_t banner[JK_BANNER_SIZE];
	size_t data_offset = 0;
	uint32_t data_size = 0;
	KirkState kirk;
	memset(&kirk, 0, sizeof(kirk));
	int ret = decrypt_in_place(&kirk, buf, msid, banner, &data_offset, &data_size);
	if (ret == 0 && (data_size != declared || data_offset + data_size > enc_size)) ret = JK_ERR_TRUNCATED;
	if (ret != 0) {
		free(buf);
		return ret;
	}

	memmove(buf, buf + data_offset, data_size);
	*out = buf;
	*out_size = data_size;
	if (banner_out) memcpy(banner_out, banner, JK_BANNER_SIZE);
	return 0;
}

static int encrypt_in_place(KirkState *kirk, uint8_t *buf, uint32_t data_size, const uint8_t *msid,
                            const uint8_t *banner) {
	uint8_t header_p1[0xB0];
	uint8_t header_p2[0x80];
	uint8_t kirk7_buf[0x94];
	uint8_t kirk11_buf[0xB0];
	const uint32_t blob = 0x40;
	int ret;

	memset(header_p1, 0, sizeof(header_p1));
	if ((ret = kirk_init(kirk)) != 0) return ret;

	// Stage 1: KIRK1 header around the PRX, with the banner as predata.
	if ((ret = kirk_CMD14(kirk, buf + blob, 0x20)) != 0) return ret;
	put32(buf, blob + 0x60, 1);
	put32(buf, blob + 0x70, data_size);
	put32(buf, blob + 0x74, 0x80);
	memcpy(buf + blob + 0x90, banner, 0x80);
	if ((ret = kirk_CMD0(kirk, buf + blob, buf + blob, (int)(0x90 + data_size + 0x80), 0)) != 0) return ret;

	// Stage 2: wrap the KIRK1 keys together with the MSID.
	memcpy(buf + 0x30, buf + 0x40, 0x10);
	memcpy(buf + 0x40, msid, 0x10);
	memmove(buf + 0x4, buf + 0x30, 0x80);

	memset(kirk7_buf, 0, sizeof(kirk7_buf));
	memcpy(kirk7_buf + 0x14, buf + 0x4, 0x80);
	kirk7_header(kirk7_buf, 4, 0x41, 0x80);
	if ((ret = kirk_CMD4(kirk, kirk7_buf, kirk7_buf, 0x80)) != 0) return ret;
	memcpy(buf + 0x4, kirk7_buf, 0x94);

	// Stage 3: MSID-derived XOR pad.
	memset(kirk7_buf, 0, sizeof(kirk7_buf));
	memcpy(kirk7_buf + 0x14, msid, 0x10);
	memcpy(kirk7_buf + 0x24, key0, 0x70);
	kirk7_header(kirk7_buf, 4, 1, 0x80);
	if ((ret = kirk_CMD4(kirk, kirk7_buf, kirk7_buf, 0x80)) != 0) return ret;
	memcpy(header_p2, kirk7_buf + 0x14, 0x80);
	for (int i = 0; i < 0x80; i++) buf[0x18 + i] ^= header_p2[i];

	// Stage 4: second KIRK4 layer.
	memset(kirk7_buf, 0, sizeof(kirk7_buf));
	memcpy(kirk7_buf + 0x14, buf + 0x18, 0x80);
	kirk7_header(kirk7_buf, 4, 0x41, 0x80);
	if ((ret = kirk_CMD4(kirk, kirk7_buf, kirk7_buf, 0x80)) != 0) return ret;
	memcpy(buf + 0x18, kirk7_buf + 0x14, 0x80);
	memcpy(header_p1 + 0x30, buf + 0x18, 0x80);
	if ((ret = kirk_CMD14(kirk, header_p1 + 0x18, 0x18)) != 0) return ret;

	// Stage 5: SHA1 over the header.
	memset(kirk11_buf, 0, sizeof(kirk11_buf));
	memcpy(kirk11_buf + 0x18, header_p1 + 0x18, 0x98);
	memcpy(kirk11_buf + 0x4, header_p2 + 0x6C, 0x14);
	put32(kirk11_buf, 0, 0xAC);
	if ((ret = kirk_CMD11(kirk, kirk11_buf, kirk11_buf, 0xAC)) != 0) return ret;
	memcpy(header_p1 + 0x4, kirk11_buf, 0x14);
	memcpy(buf, header_p1, 0xB0);
	return 0;
}

int jk_prx_encrypt(const uint8_t *plain, size_t plain_size,
                   const uint8_t msid[JK_MSID_SIZE], const uint8_t banner[JK_BANNER_SIZE],
                   uint8_t **out, size_t *out_size) {
	if (!plain || !msid || !banner || !out || !out_size) return JK_ERR_ARGUMENT;
	if (plain_size == 0 || plain_size > 0x7FFFFF00) return JK_ERR_ARGUMENT;

	// decrypt_sp always pads, adding a whole block when the size is already aligned.
	uint32_t data_size = (uint32_t)(0x10 - (plain_size % 0x10) + plain_size);
	size_t total = JK_HEADER_SIZE + data_size;
	uint8_t *buf = calloc(1, total + 0x10);
	if (!buf) return JK_ERR_NOMEM;
	memcpy(buf + JK_HEADER_SIZE, plain, plain_size);

	KirkState kirk;
	memset(&kirk, 0, sizeof(kirk));
	int ret = encrypt_in_place(&kirk, buf, data_size, msid, banner);
	if (ret != 0) {
		free(buf);
		return ret;
	}
	*out = buf;
	*out_size = total;
	return 0;
}
