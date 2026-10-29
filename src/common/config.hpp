#pragma once

#include <string>
#include <string_view>
#include <map>
#include <optional>
#include <filesystem>

namespace rose {

struct Config {
    std::optional<std::string> language;
    std::map<std::string, std::string> defaults;
    std::map<std::string, std::string> aliases;

    static Config load();
    static std::optional<Config> load_from(const std::filesystem::path& path);

    bool save() const;
    bool save_to(const std::filesystem::path& path) const;

    std::optional<std::string> default_version(std::string_view runtime) const;
    void set_language(std::string_view tag);
    void set_default_version(std::string_view runtime, std::string_view version);
    void set_alias(std::string_view name, std::string_view spec);
    void remove_alias(std::string_view name);
};

} // namespace rose
