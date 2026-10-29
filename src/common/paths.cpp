#include "common/paths.hpp"
#include <cstdlib>
#include <system_error>

namespace rose::paths {

fs::path home() {
    const char* env_rose_home = std::getenv("ROSE_HOME");
    if (env_rose_home != nullptr && env_rose_home[0] != '\0') {
        return fs::path(env_rose_home);
    }

#if defined(_WIN32)
    const char* user_profile = std::getenv("USERPROFILE");
    if (user_profile != nullptr && user_profile[0] != '\0') {
        return fs::path(user_profile) / ".rose";
    }
    const char* homedrive = std::getenv("HOMEDRIVE");
    const char* homepath = std::getenv("HOMEPATH");
    if (homedrive && homepath) {
        return (fs::path(homedrive) / homepath) / ".rose";
    }
#else
    const char* home_env = std::getenv("HOME");
    if (home_env != nullptr && home_env[0] != '\0') {
        return fs::path(home_env) / ".rose";
    }
#endif
    return fs::path(".") / ".rose";
}

fs::path bin_dir() {
    return home() / "bin";
}

fs::path versions_dir(std::string_view runtime) {
    return home() / "versions" / runtime;
}

fs::path version_dir(std::string_view runtime, std::string_view version) {
    return versions_dir(runtime) / version;
}

fs::path cache_dir() {
    return home() / "cache";
}

fs::path dist_dir() {
    return cache_dir() / "dist";
}

fs::path index_cache_path(std::string_view runtime) {
    return cache_dir() / (std::string(runtime) + "-index.json");
}

fs::path tmp_dir() {
    return home() / "tmp";
}

fs::path config_path() {
    return home() / "config.json";
}

std::string node_mirror() {
    const char* env = std::getenv("ROSE_NODE_MIRROR");
    if (env != nullptr && env[0] != '\0') {
        std::string s(env);
        while (!s.empty() && s.back() == '/') {
            s.pop_back();
        }
        return s;
    }
    return "https://nodejs.org/dist";
}

bool ensure_dir(const fs::path& p, std::string* error_out) {
    std::error_code ec;
    fs::create_directories(p, ec);
    if (ec) {
        if (error_out) {
            *error_out = ec.message();
        }
        return false;
    }
    return true;
}

} // namespace rose::paths
