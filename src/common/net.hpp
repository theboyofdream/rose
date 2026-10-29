#pragma once

#include "common/errors.hpp"
#include <string>
#include <string_view>
#include <filesystem>
#include <nlohmann/json.hpp>

namespace rose::net {

Result<std::string> fetch_text(std::string_view url);
Result<nlohmann::json> fetch_json(std::string_view url, Code error_code = Code::Network);
Result<void> download_to(std::string_view url, const std::filesystem::path& dest);

} // namespace rose::net
