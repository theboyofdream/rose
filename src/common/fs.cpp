#include "common/fs.hpp"
#include "common/paths.hpp"
#include <miniz/miniz.h>
#include <fstream>
#include <vector>
#include <cstring>
#include <cstdlib>

namespace rose::fs_util {

namespace fs = std::filesystem;

bool is_zip(const fs::path& archive) {
    return archive.extension() == ".zip";
}

Result<void> unpack_zip(const fs::path& archive, const fs::path& dest) {
    mz_zip_archive zip;
    memset(&zip, 0, sizeof(zip));

    if (!mz_zip_reader_init_file(&zip, archive.string().c_str(), 0)) {
        return Error(Code::Store, "failed to open zip archive: " + archive.string())
            .detail(mz_zip_get_error_string(mz_zip_get_last_error(&zip)));
    }

    std::string err;
    if (!paths::ensure_dir(dest, &err)) {
        mz_zip_reader_end(&zip);
        return Error(Code::Store, "failed to create destination directory: " + dest.string()).detail(err);
    }

    mz_uint num_files = mz_zip_reader_get_num_files(&zip);
    for (mz_uint i = 0; i < num_files; ++i) {
        mz_zip_archive_file_stat stat;
        if (!mz_zip_reader_file_stat(&zip, i, &stat)) {
            mz_zip_reader_end(&zip);
            return Error(Code::Store, "corrupt zip file entry in: " + archive.string());
        }

        std::string filename = stat.m_filename;
        if (filename.find("..") != std::string::npos) {
            mz_zip_reader_end(&zip);
            return Error(Code::Store, "unsafe path in archive: " + filename);
        }

        fs::path out_path = dest / filename;
        if (mz_zip_reader_is_file_a_directory(&zip, i)) {
            if (!paths::ensure_dir(out_path, &err)) {
                mz_zip_reader_end(&zip);
                return Error(Code::Store, "failed to create directory: " + out_path.string()).detail(err);
            }
        } else {
            if (out_path.has_parent_path()) {
                paths::ensure_dir(out_path.parent_path(), &err);
            }
            if (!mz_zip_reader_extract_to_file(&zip, i, out_path.string().c_str(), 0)) {
                mz_zip_reader_end(&zip);
                return Error(Code::Store, "failed to extract file: " + out_path.string())
                    .detail(mz_zip_get_error_string(mz_zip_get_last_error(&zip)));
            }
        }
    }

    mz_zip_reader_end(&zip);
    return Result<void>();
}

// Minimal tar unpacker for standard tar streams
static Result<void> unpack_tar_stream(const std::vector<unsigned char>& tar_data, const fs::path& dest) {
    size_t offset = 0;
    std::string err;

    while (offset + 512 <= tar_data.size()) {
        const char* header = reinterpret_cast<const char*>(tar_data.data() + offset);
        if (header[0] == '\0') {
            break; // End of archive
        }

        char name_buf[101] = {0};
        memcpy(name_buf, header, 100);
        std::string name(name_buf);

        if (name.find("..") != std::string::npos) {
            return Error(Code::Store, "unsafe path in tar: " + name);
        }

        char size_buf[13] = {0};
        memcpy(size_buf, header + 124, 12);
        size_t file_size = strtoull(size_buf, nullptr, 8);

        char typeflag = header[156];
        offset += 512;

        fs::path out_path = dest / name;
        if (typeflag == '5' || (typeflag == '\0' && !name.empty() && name.back() == '/')) {
            paths::ensure_dir(out_path, &err);
        } else if (typeflag == '0' || typeflag == '\0') {
            if (out_path.has_parent_path()) {
                paths::ensure_dir(out_path.parent_path(), &err);
            }
            if (offset + file_size > tar_data.size()) {
                return Error(Code::Store, "corrupt tar file size for: " + name);
            }
            std::ofstream out_file(out_path, std::ios::binary);
            if (file_size > 0) {
                out_file.write(reinterpret_cast<const char*>(tar_data.data() + offset), file_size);
            }
        }

        offset += (file_size + 511) & ~511; // 512-byte block alignment
    }

    return Result<void>();
}

Result<void> unpack_targz(const fs::path& archive, const fs::path& dest) {
    std::ifstream in_file(archive, std::ios::binary);
    if (!in_file.is_open()) {
        return Error(Code::Store, "failed to open tar.gz archive: " + archive.string());
    }

    std::vector<unsigned char> compressed((std::istreambuf_iterator<char>(in_file)), std::istreambuf_iterator<char>());
    in_file.close();

    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    strm.next_in = compressed.data();
    strm.avail_in = static_cast<uInt>(compressed.size());

    // 16 + MAX_WBITS enables gzip decoding in inflateInit2
    if (inflateInit2(&strm, 16 + MAX_WBITS) != Z_OK) {
        return Error(Code::Store, "failed to initialize gzip inflate for: " + archive.string());
    }

    std::vector<unsigned char> decompressed;
    unsigned char out_chunk[65536];

    int ret = Z_OK;
    while (ret == Z_OK) {
        strm.next_out = out_chunk;
        strm.avail_out = sizeof(out_chunk);

        ret = inflate(&strm, Z_NO_FLUSH);
        if (ret != Z_OK && ret != Z_STREAM_END) {
            inflateEnd(&strm);
            return Error(Code::Store, "gzip decompression error in: " + archive.string());
        }

        size_t have = sizeof(out_chunk) - strm.avail_out;
        decompressed.insert(decompressed.end(), out_chunk, out_chunk + have);
    }

    inflateEnd(&strm);
    return unpack_tar_stream(decompressed, dest);
}

Result<void> unpack(const fs::path& archive, const fs::path& dest) {
    if (is_zip(archive)) {
        return unpack_zip(archive, dest);
    }
    return unpack_targz(archive, dest);
}

} // namespace rose::fs_util
