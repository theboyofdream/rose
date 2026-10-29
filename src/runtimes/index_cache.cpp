#include "runtimes/index_cache.hpp"
#include "common/paths.hpp"
#include "common/net.hpp"
#include "constants.hpp"

#include <nlohmann/json.hpp>
#include <fstream>
#include <chrono>

namespace rose::index_cache {

namespace fs = std::filesystem;
using json = nlohmann::json;

static std::vector<IndexEntry> parse_node_index(const json& j) {
    std::vector<IndexEntry> entries;
    if (!j.is_array()) return entries;

    for (const auto& item : j) {
        if (!item.is_object() || !item.contains("version")) continue;

        IndexEntry entry;
        entry.version = item["version"].get<std::string>();
        if (item.contains("date") && item["date"].is_string()) {
            entry.date = item["date"].get<std::string>();
        }
        if (item.contains("lts")) {
            if (item["lts"].is_string()) {
                entry.lts = item["lts"].get<std::string>();
            }
        }
        if (item.contains("files") && item["files"].is_array()) {
            for (const auto& f : item["files"]) {
                if (f.is_string()) entry.files.push_back(f.get<std::string>());
            }
        }
        entries.push_back(std::move(entry));
    }
    return entries;
}

static std::vector<IndexEntry> parse_github_releases(const json& j, std::string_view tag_prefix) {
    std::vector<IndexEntry> entries;
    if (!j.is_array()) return entries;

    for (const auto& rel : j) {
        if (!rel.is_object() || !rel.contains("tag_name")) continue;
        std::string tag = rel["tag_name"].get<std::string>();
        if (tag.rfind(tag_prefix, 0) != 0) continue;

        std::string version = tag.substr(tag_prefix.size());
        IndexEntry entry;
        entry.version = version;
        if (rel.contains("published_at") && rel["published_at"].is_string()) {
            entry.date = rel["published_at"].get<std::string>();
        }
        entries.push_back(std::move(entry));
    }
    return entries;
}

Result<std::vector<IndexEntry>> fetch_remote(Runtime r) {
    switch (r) {
        case Runtime::Node: {
            std::string url = paths::node_mirror() + "/index.json";
            auto json_res = net::fetch_json(url, Code::IndexUnavailable);
            if (!json_res.ok()) return json_res.error();
            return parse_node_index(json_res.value());
        }
        case Runtime::Bun: {
            std::string url = std::string(GITHUB_API) + "/repos/" + std::string(BUN_REPO) + "/releases?per_page=100";
            auto json_res = net::fetch_json(url, Code::IndexUnavailable);
            if (!json_res.ok()) return json_res.error();
            return parse_github_releases(json_res.value(), BUN_TAG_PREFIX);
        }
        case Runtime::Deno: {
            std::string url = std::string(GITHUB_API) + "/repos/" + std::string(DENO_REPO) + "/releases?per_page=100";
            auto json_res = net::fetch_json(url, Code::IndexUnavailable);
            if (!json_res.ok()) return json_res.error();
            return parse_github_releases(json_res.value(), DENO_TAG_PREFIX);
        }
    }
    return std::vector<IndexEntry>{};
}

static bool is_cache_fresh(const fs::path& p) {
    std::error_code ec;
    auto last_write = fs::last_write_time(p, ec);
    if (ec) return false;

    auto now = fs::file_time_type::clock::now();
    auto age_secs = std::chrono::duration_cast<std::chrono::seconds>(now - last_write).count();
    return age_secs < static_cast<int64_t>(INDEX_TTL_SECS);
}

static std::optional<std::vector<IndexEntry>> read_cache(const fs::path& p) {
    std::ifstream f(p);
    if (!f.is_open()) return std::nullopt;

    try {
        json j;
        f >> j;
        std::vector<IndexEntry> entries;
        for (const auto& item : j) {
            IndexEntry entry;
            entry.version = item["version"].get<std::string>();
            if (item.contains("date") && item["date"].is_string()) entry.date = item["date"];
            if (item.contains("lts") && item["lts"].is_string()) entry.lts = item["lts"];
            entries.push_back(std::move(entry));
        }
        return entries;
    } catch (...) {
        return std::nullopt;
    }
}

static void save_cache(const fs::path& p, const std::vector<IndexEntry>& entries) {
    std::string err;
    if (p.has_parent_path()) {
        paths::ensure_dir(p.parent_path(), &err);
    }
    json j = json::array();
    for (const auto& e : entries) {
        json item;
        item["version"] = e.version;
        item["date"] = e.date;
        if (e.lts.has_value()) item["lts"] = *e.lts;
        j.push_back(item);
    }

    std::ofstream out(p);
    if (out.is_open()) {
        out << j.dump() << "\n";
    }
}

Result<std::vector<IndexEntry>> get_index(Runtime r, bool force_refresh) {
    fs::path cache_path = runtime_index_cache_path(r);

    if (!force_refresh && fs::exists(cache_path) && is_cache_fresh(cache_path)) {
        auto cached = read_cache(cache_path);
        if (cached.has_value()) {
            return *cached;
        }
    }

    auto fetch_res = fetch_remote(r);
    if (fetch_res.ok()) {
        save_cache(cache_path, fetch_res.value());
        return fetch_res;
    }

    // Offline fallback to existing cached index (even if stale)
    if (fs::exists(cache_path)) {
        auto cached = read_cache(cache_path);
        if (cached.has_value()) {
            return *cached;
        }
    }

    return fetch_res.error();
}

} // namespace rose::index_cache
