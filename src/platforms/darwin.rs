//! macOS specifics.

/// (os, arch, archive ext) tokens for nodejs.org asset names
/// (`node-v20.19.0-darwin-arm64.tar.gz`).
pub fn node_tokens() -> (&'static str, &'static str, &'static str) {
    ("darwin", node_arch(), "tar.gz")
}

/// (os, arch) tokens for bun release asset names (`bun-darwin-aarch64.zip`).
pub fn bun_tokens() -> (&'static str, &'static str) {
    ("darwin", bun_arch())
}

/// rust-style target triple used by deno release assets
/// (`deno-aarch64-apple-darwin.zip`).
pub fn deno_triple() -> String {
    format!("{}-apple-darwin", std::env::consts::ARCH)
}

/// Executable file suffix (none on macOS).
pub fn exe_suffix() -> &'static str {
    ""
}

/// node's npm/npx are plain scripts under `bin/` on macOS.
pub fn node_script_suffix() -> &'static str {
    ""
}

/// node asset names use `arm64` (not aarch64).
fn node_arch() -> &'static str {
    match std::env::consts::ARCH {
        "x86_64" => "x64",
        "aarch64" => "arm64",
        other => other,
    }
}

/// bun asset names use `x64`/`aarch64`.
fn bun_arch() -> &'static str {
    match std::env::consts::ARCH {
        "x86_64" => "x64",
        "aarch64" => "aarch64",
        other => other,
    }
}
