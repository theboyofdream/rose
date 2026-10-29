#include "common/checksum.hpp"
#include "intl/intl.hpp"

#include <windows.h>
#include <bcrypt.h>
#include <fstream>
#include <sstream>
#include <iomanip>
#include <vector>
#include <algorithm>
#include <cctype>

namespace rose::checksum {

namespace fs = std::filesystem;

static std::string to_hex(const unsigned char* hash, size_t len) {
    std::ostringstream ss;
    ss << std::hex << std::setfill('0');
    for (size_t i = 0; i < len; ++i) {
        ss << std::setw(2) << static_cast<int>(hash[i]);
    }
    return ss.str();
}

Result<std::string> sha256_bytes(const void* data, size_t len) {
    BCRYPT_ALG_HANDLE hAlg = NULL;
    BCRYPT_HASH_HANDLE hHash = NULL;

    if (!BCRYPT_SUCCESS(BCryptOpenAlgorithmProvider(&hAlg, BCRYPT_SHA256_ALGORITHM, NULL, 0))) {
        return Error(Code::Store, "failed to initialize BCrypt SHA256 provider");
    }

    if (!BCRYPT_SUCCESS(BCryptCreateHash(hAlg, &hHash, NULL, 0, NULL, 0, 0))) {
        BCryptCloseAlgorithmProvider(hAlg, 0);
        return Error(Code::Store, "failed to create BCrypt SHA256 hash");
    }

    if (!BCRYPT_SUCCESS(BCryptHashData(hHash, (PUCHAR)data, static_cast<ULONG>(len), 0))) {
        BCryptDestroyHash(hHash);
        BCryptCloseAlgorithmProvider(hAlg, 0);
        return Error(Code::Store, "failed to hash data buffer");
    }

    unsigned char hash[32];
    if (!BCRYPT_SUCCESS(BCryptFinishHash(hHash, hash, sizeof(hash), 0))) {
        BCryptDestroyHash(hHash);
        BCryptCloseAlgorithmProvider(hAlg, 0);
        return Error(Code::Store, "failed to finalize SHA256 hash");
    }

    BCryptDestroyHash(hHash);
    BCryptCloseAlgorithmProvider(hAlg, 0);
    return to_hex(hash, sizeof(hash));
}

Result<std::string> sha256_file(const fs::path& path) {
    std::ifstream f(path, std::ios::binary);
    if (!f.is_open()) {
        return Error(Code::Store, "failed to open file for hashing: " + path.string());
    }

    BCRYPT_ALG_HANDLE hAlg = NULL;
    BCRYPT_HASH_HANDLE hHash = NULL;

    if (!BCRYPT_SUCCESS(BCryptOpenAlgorithmProvider(&hAlg, BCRYPT_SHA256_ALGORITHM, NULL, 0))) {
        return Error(Code::Store, "failed to initialize BCrypt SHA256 provider");
    }

    if (!BCRYPT_SUCCESS(BCryptCreateHash(hAlg, &hHash, NULL, 0, NULL, 0, 0))) {
        BCryptCloseAlgorithmProvider(hAlg, 0);
        return Error(Code::Store, "failed to create BCrypt SHA256 hash");
    }

    std::vector<char> buf(65536);
    while (f.read(buf.data(), buf.size()) || f.gcount() > 0) {
        std::streamsize bytes_read = f.gcount();
        if (!BCRYPT_SUCCESS(BCryptHashData(hHash, (PUCHAR)buf.data(), static_cast<ULONG>(bytes_read), 0))) {
            BCryptDestroyHash(hHash);
            BCryptCloseAlgorithmProvider(hAlg, 0);
            return Error(Code::Store, "failed to hash file chunk: " + path.string());
        }
    }

    unsigned char hash[32];
    if (!BCRYPT_SUCCESS(BCryptFinishHash(hHash, hash, sizeof(hash), 0))) {
        BCryptDestroyHash(hHash);
        BCryptCloseAlgorithmProvider(hAlg, 0);
        return Error(Code::Store, "failed to finalize file SHA256 hash: " + path.string());
    }

    BCryptDestroyHash(hHash);
    BCryptCloseAlgorithmProvider(hAlg, 0);
    return to_hex(hash, sizeof(hash));
}

Result<void> verify_node_style(const fs::path& file, std::string_view asset, std::string_view shasums) {
    std::string shasums_str(shasums);
    std::istringstream stream(shasums_str);
    std::string line;
    std::string want_hash;

    while (std::getline(stream, line)) {
        std::istringstream line_stream(line);
        std::string h, name;
        if (line_stream >> h >> name) {
            if (name == asset) {
                want_hash = h;
                break;
            }
        }
    }

    if (want_hash.empty()) {
        return Error(Code::ChecksumMismatch, "asset `" + std::string(asset) + "` not found in checksum index");
    }

    auto got_res = sha256_file(file);
    if (!got_res.ok()) {
        return got_res.error();
    }

    std::string got_hash = got_res.value();
    std::string got_lower = got_hash;
    std::string want_lower = want_hash;
    std::transform(got_lower.begin(), got_lower.end(), got_lower.begin(), [](unsigned char c){ return std::tolower(c); });
    std::transform(want_lower.begin(), want_lower.end(), want_lower.begin(), [](unsigned char c){ return std::tolower(c); });

    if (got_lower != want_lower) {
        std::error_code ec;
        fs::remove(file, ec);
        Error err(Code::ChecksumMismatch, "checksum mismatch for `" + std::string(asset) + "`");
        err.detail("expected: " + want_hash)
           .detail("got:      " + got_hash)
           .detail("corrupt file removed from disk");
        return err;
    }

    return Result<void>();
}

} // namespace rose::checksum
