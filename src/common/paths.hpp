#pragma once

#include <filesystem>
#include <string>
#include <string_view>

namespace rose::paths {

namespace fs = std::filesystem;

fs::path home();
fs::path bin_dir();
fs::path versions_dir(std::string_view runtime);
fs::path version_dir(std::string_view runtime, std::string_view version);
fs::path cache_dir();
fs::path dist_dir();
fs::path index_cache_path(std::string_view runtime);
fs::path tmp_dir();
fs::path config_path();

std::string node_mirror();
bool ensure_dir(const fs::path& p, std::string* error_out = nullptr);

} // namespace rose::paths
