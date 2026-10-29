#pragma once

#include "common/errors.hpp"
#include <filesystem>
#include <string_view>

namespace rose::fs_util {

bool is_zip(const std::filesystem::path& archive);
Result<void> unpack_zip(const std::filesystem::path& archive, const std::filesystem::path& dest);
Result<void> unpack_targz(const std::filesystem::path& archive, const std::filesystem::path& dest);
Result<void> unpack(const std::filesystem::path& archive, const std::filesystem::path& dest);

} // namespace rose::fs_util
