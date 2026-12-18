pub const app_name = "rose";
pub const app_version = "0.0.1-alpha";
pub const user_agent = "rose/" ++ app_version;

pub const index_ttl_secs: i64 = 24 * 60 * 60;
pub const connect_timeout_secs: u64 = 15;

pub const default_node_mirror = "https://nodejs.org/dist";
pub const github_api = "https://api.github.com";

pub const rose_repo = "theboyofdream/rose";
pub const default_update_api = "https://api.github.com/repos/" ++ rose_repo ++ "/releases/latest";
pub const update_checksums_asset = "SHASUMS256.txt";

pub const bun_repo = "oven-sh/bun";
pub const bun_tag_prefix = "bun-v";

pub const deno_repo = "denoland/deno";
pub const deno_tag_prefix = "v";
