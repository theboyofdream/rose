#include "common/config.hpp"
#include "common/paths.hpp"
#include <nlohmann/json.hpp>
#include <fstream>
#include <system_error>

namespace rose {

namespace fs = std::filesystem;
using json = nlohmann::json;

Config Config::load() {
    auto res = load_from(paths::config_path());
    if (res.has_value()) {
        return *res;
    }
    return Config{};
}

std::optional<Config> Config::load_from(const fs::path& path) {
    std::ifstream f(path);
    if (!f.is_open()) {
        return std::nullopt;
    }

    try {
        json j;
        f >> j;

        Config cfg;
        if (j.contains("language") && j["language"].is_string()) {
            cfg.language = j["language"].get<std::string>();
        }

        if (j.contains("defaults") && j["defaults"].is_object()) {
            for (auto& [k, v] : j["defaults"].items()) {
                if (v.is_string()) {
                    cfg.defaults[k] = v.get<std::string>();
                }
            }
        }

        if (j.contains("aliases") && j["aliases"].is_object()) {
            for (auto& [k, v] : j["aliases"].items()) {
                if (v.is_string()) {
                    cfg.aliases[k] = v.get<std::string>();
                }
            }
        }

        return cfg;
    } catch (...) {
        return std::nullopt;
    }
}

bool Config::save() const {
    return save_to(paths::config_path());
}

bool Config::save_to(const fs::path& path) const {
    std::string err;
    if (path.has_parent_path()) {
        if (!paths::ensure_dir(path.parent_path(), &err)) {
            return false;
        }
    }

    json j = json::object();
    if (language.has_value()) {
        j["language"] = *language;
    }
    j["defaults"] = defaults;
    j["aliases"] = aliases;

    fs::path tmp_path = path;
    tmp_path += ".tmp";

    {
        std::ofstream out(tmp_path);
        if (!out.is_open()) {
            return false;
        }
        out << j.dump(2) << "\n";
    }

    std::error_code ec;
    fs::rename(tmp_path, path, ec);
    if (ec) {
        // Fallback for Windows file replacement
        fs::remove(path, ec);
        fs::rename(tmp_path, path, ec);
        if (ec) {
            fs::remove(tmp_path, ec);
            return false;
        }
    }
    return true;
}

std::optional<std::string> Config::default_version(std::string_view runtime) const {
    auto it = defaults.find(std::string(runtime));
    if (it != defaults.end()) {
        return it->second;
    }
    return std::nullopt;
}

void Config::set_language(std::string_view tag) {
    language = std::string(tag);
}

void Config::set_default_version(std::string_view runtime, std::string_view version) {
    defaults[std::string(runtime)] = std::string(version);
}

void Config::set_alias(std::string_view name, std::string_view spec) {
    aliases[std::string(name)] = std::string(spec);
}

void Config::remove_alias(std::string_view name) {
    aliases.erase(std::string(name));
}

} // namespace rose
