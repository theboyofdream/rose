#pragma once

#include "common/errors.hpp"
#include <string>
#include <string_view>
#include <filesystem>

namespace rose::checksum {

Result<std::string> sha256_bytes(const void* data, size_t len);
Result<std::string> sha256_file(const std::filesystem::path& path);
Result<void> verify_node_style(const std::filesystem::path& file, std::string_view asset, std::string_view shasums);

} // namespace rose::checksum
