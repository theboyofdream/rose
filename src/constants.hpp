#pragma once

#include <string_view>
#include <array>
#include <cstdint>

namespace rose {

inline constexpr std::string_view APP_NAME = "rose";
inline constexpr std::string_view APP_VERSION = "0.0.1";
inline constexpr std::string_view USER_AGENT = "rose/0.0.1";

inline constexpr uint64_t INDEX_TTL_SECS = 24 * 60 * 60;
inline constexpr uint64_t CONNECT_TIMEOUT_SECS = 15;

inline constexpr std::string_view GITHUB_API = "https://api.github.com";

inline constexpr std::string_view BUN_REPO = "oven-sh/bun";
inline constexpr std::string_view BUN_TAG_PREFIX = "bun-v";

inline constexpr std::string_view DENO_REPO = "denoland/deno";
inline constexpr std::string_view DENO_TAG_PREFIX = "v";

inline constexpr std::array<std::string_view, 6> PROXY_VARS = {
    "HTTPS_PROXY",
    "https_proxy",
    "HTTP_PROXY",
    "http_proxy",
    "ALL_PROXY",
    "all_proxy",
};

} // namespace rose
