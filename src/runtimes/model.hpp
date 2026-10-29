#pragma once

#include <string>
#include <string_view>
#include <vector>
#include <filesystem>
#include <optional>
#include <array>

namespace rose {

enum class Runtime {
    Node,
    Bun,
    Deno,
};

inline constexpr std::array<Runtime, 3> ALL_RUNTIMES = {
    Runtime::Node,
    Runtime::Bun,
    Runtime::Deno,
};

std::string_view runtime_name(Runtime r);
std::optional<Runtime> parse_runtime(std::string_view s);

bool runtime_supports_lts(Runtime r);
std::string_view runtime_primary_tool(Runtime r);
std::vector<std::string_view> runtime_tools(Runtime r);

std::filesystem::path runtime_versions_dir(Runtime r);
std::filesystem::path runtime_version_dir(Runtime r, std::string_view version);
std::filesystem::path runtime_index_cache_path(Runtime r);
std::filesystem::path runtime_tool_path(Runtime r, std::string_view version, std::string_view tool);
std::filesystem::path runtime_primary_tool_path(Runtime r, std::string_view version);
std::vector<std::filesystem::path> runtime_version_path_dirs(Runtime r, std::string_view version);

std::vector<std::string> list_installed_versions(Runtime r);

} // namespace rose
