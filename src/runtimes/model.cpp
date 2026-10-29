#include "runtimes/model.hpp"
#include "common/paths.hpp"
#include <algorithm>
#include <cctype>

namespace rose {

namespace fs = std::filesystem;

enum class ToolLayout {
    VersionRoot,
    NodeBinary,
    NodeScript,
    Bunx,
};

struct ToolDef {
    std::string_view name;
    ToolLayout layout;
};

static const std::vector<ToolDef> NODE_TOOLS = {
    {"node", ToolLayout::NodeBinary},
    {"npm", ToolLayout::NodeScript},
    {"npx", ToolLayout::NodeScript},
};

static const std::vector<ToolDef> BUN_TOOLS = {
    {"bun", ToolLayout::VersionRoot},
    {"bunx", ToolLayout::Bunx},
};

static const std::vector<ToolDef> DENO_TOOLS = {
    {"deno", ToolLayout::VersionRoot},
};

static const std::vector<ToolDef>& get_tool_table(Runtime r) {
    switch (r) {
        case Runtime::Node: return NODE_TOOLS;
        case Runtime::Bun: return BUN_TOOLS;
        case Runtime::Deno: return DENO_TOOLS;
    }
    return NODE_TOOLS;
}

std::string_view runtime_name(Runtime r) {
    switch (r) {
        case Runtime::Node: return "node";
        case Runtime::Bun: return "bun";
        case Runtime::Deno: return "deno";
    }
    return "node";
}

std::optional<Runtime> parse_runtime(std::string_view s) {
    std::string lower;
    lower.reserve(s.size());
    for (char c : s) {
        lower.push_back(static_cast<char>(std::tolower(static_cast<unsigned char>(c))));
    }
    if (lower == "node") return Runtime::Node;
    if (lower == "bun") return Runtime::Bun;
    if (lower == "deno") return Runtime::Deno;
    return std::nullopt;
}

bool runtime_supports_lts(Runtime r) {
    return r == Runtime::Node;
}

std::string_view runtime_primary_tool(Runtime r) {
    const auto& table = get_tool_table(r);
    return table.empty() ? "" : table.front().name;
}

std::vector<std::string_view> runtime_tools(Runtime r) {
    std::vector<std::string_view> res;
    for (const auto& item : get_tool_table(r)) {
        res.push_back(item.name);
    }
    return res;
}

fs::path runtime_versions_dir(Runtime r) {
    return paths::versions_dir(runtime_name(r));
}

fs::path runtime_version_dir(Runtime r, std::string_view version) {
    return paths::version_dir(runtime_name(r), version);
}

fs::path runtime_index_cache_path(Runtime r) {
    return paths::index_cache_path(runtime_name(r));
}

static std::string exe_suffix() {
#if defined(_WIN32)
    return ".exe";
#else
    return "";
#endif
}

fs::path runtime_tool_path(Runtime r, std::string_view version, std::string_view tool) {
    fs::path vdir = runtime_version_dir(r, version);
    std::string exe = exe_suffix();
    const auto& table = get_tool_table(r);

    for (const auto& t : table) {
        if (t.name == tool) {
            switch (t.layout) {
                case ToolLayout::NodeBinary:
#if defined(_WIN32)
                    return vdir / (std::string(t.name) + exe);
#else
                    return vdir / "bin" / t.name;
#endif
                case ToolLayout::NodeScript:
#if defined(_WIN32)
                    return vdir / (std::string(t.name) + ".cmd");
#else
                    return vdir / "bin" / t.name;
#endif
                case ToolLayout::Bunx: {
                    fs::path direct = vdir / (std::string(t.name) + exe);
                    if (fs::exists(direct)) {
                        return direct;
                    }
                    return vdir / (std::string(runtime_primary_tool(r)) + exe);
                }
                case ToolLayout::VersionRoot:
                    return vdir / (std::string(t.name) + exe);
            }
        }
    }
    return vdir / (std::string(tool) + exe);
}

fs::path runtime_primary_tool_path(Runtime r, std::string_view version) {
    return runtime_tool_path(r, version, runtime_primary_tool(r));
}

std::vector<fs::path> runtime_version_path_dirs(Runtime r, std::string_view version) {
    fs::path d = runtime_version_dir(r, version);
#if !defined(_WIN32)
    if (r == Runtime::Node) {
        return {d / "bin"};
    }
#endif
    return {d};
}

std::vector<std::string> list_installed_versions(Runtime r) {
    std::vector<std::string> versions;
    fs::path dir = runtime_versions_dir(r);
    std::error_code ec;
    if (!fs::exists(dir, ec) || !fs::is_directory(dir, ec)) {
        return versions;
    }

    for (const auto& entry : fs::directory_iterator(dir, ec)) {
        if (entry.is_directory(ec)) {
            versions.push_back(entry.path().filename().string());
        }
    }

    std::sort(versions.begin(), versions.end());
    return versions;
}

} // namespace rose
