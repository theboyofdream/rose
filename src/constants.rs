//! Compile-time constants shared across rose (docs/src-layout.md).

/// User-Agent for all outbound HTTP.
pub const USER_AGENT: &str = "rose/0.0.1";

/// Dist-index cache freshness window (24h).
pub const INDEX_TTL_SECS: u64 = 24 * 60 * 60;

/// Outbound connect timeout.
pub const CONNECT_TIMEOUT_SECS: u64 = 15;

/// GitHub REST API base.
pub const GITHUB_API: &str = "https://api.github.com";

/// oven-sh/bun release layout (tags like `bun-v1.4.4`).
pub const BUN_REPO: &str = "oven-sh/bun";
pub const BUN_TAG_PREFIX: &str = "bun-v";

/// denoland/deno release layout (tags like `v2.9.8`).
pub const DENO_REPO: &str = "denoland/deno";
pub const DENO_TAG_PREFIX: &str = "v";

/// Env vars consulted (in order) for an outbound proxy.
pub const PROXY_VARS: [&str; 6] = [
    "HTTPS_PROXY",
    "https_proxy",
    "HTTP_PROXY",
    "http_proxy",
    "ALL_PROXY",
    "all_proxy",
];
