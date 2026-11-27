#include <fstream>
#include <iostream>
#include <iterator>
#include <mutex>
#include <sstream>
#include <string.h>
#include <vector>

#include "include/CPSPDecrypt.h"
#include "PsarDecrypter.h"

extern "C" {
#include "libkirk/kirk_engine.h"
KirkState pd_kirk;
}

static const u32 PSAR_MAGIC = 0x52415350;
static const u32 PBP_MAGIC = 0x50425000;

static int finish(int result, const std::string &output, char *log, size_t log_size) {
    if (log && log_size > 0) {
        std::string tail = output.size() < log_size ? output : output.substr(output.size() - (log_size - 1));
        strncpy(log, tail.c_str(), log_size - 1);
        log[log_size - 1] = 0;
    }
    return result;
}

extern "C" int jk_psar_extract(const char *path, const char *out_dir, char *log, size_t log_size) {
    // pspdecrypt keeps global state and prints to stdout.
    static std::mutex lock;
    std::lock_guard<std::mutex> guard(lock);

    std::ifstream file(path, std::ios::binary);
    if (!file) return finish(JK_PSAR_ERR_OPEN, "cannot open the updater", log, log_size);
    std::vector<u8> data((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
    if (data.size() < 0x30) return finish(JK_PSAR_ERR_FORMAT, "file too small", log, log_size);

    u32 magic;
    memcpy(&magic, data.data(), 4);
    size_t offset = 0;
    if (magic == PBP_MAGIC) {
        u32 psarOffset;
        memcpy(&psarOffset, &data[0x24], 4);
        offset = psarOffset;
    } else if (magic != PSAR_MAGIC) {
        return finish(JK_PSAR_ERR_FORMAT, "not a PSP updater (EBOOT.PBP or DATA.PSAR)", log, log_size);
    }
    u32 psarMagic = 0;
    if (offset + 4 <= data.size()) memcpy(&psarMagic, &data[offset], 4);
    if (psarMagic != PSAR_MAGIC) return finish(JK_PSAR_ERR_FORMAT, "the PBP holds no PSAR", log, log_size);

    std::ostringstream captured;
    std::streambuf *original = std::cout.rdbuf(captured.rdbuf());
    std::fflush(stdout);
    int result = pspDecryptPSAR(&data[offset], (u32)(data.size() - offset), out_dir, true, nullptr, 0, false, false, false);
    std::cout.rdbuf(original);
    return finish(result == 0 ? 0 : JK_PSAR_ERR_EXTRACT, captured.str(), log, log_size);
}
