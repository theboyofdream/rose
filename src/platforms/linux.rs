//! Linux specifics. Distro families are not distinguished: the distro
//! assets only vary by CPU architecture (all current targets are glibc).

/// (os, arch, archive ext) tokens for nodejs.org asset names
/// (`node-v20.19.0-linux-x64.tar.gz`).
pub fn node_tokens() -> (&'static str, &'static str, &'static str) {
    ("linux", node_arch(), "tar.gz")
}

/// (os, arch) tokens for bun release asset names (`bun-linux-x64.zip`).
pub fn bun_tokens() -> (&'static str, &'static str) {
    ("linux", bun_arch())
}

/// rust-style target triple used by deno release assets
/// (`deno-x86_64-unknown-linux-gnu.zip`).
pub fn deno_triple() -> String {
    format!("{}-unknown-linux-gnu", std::env::consts::ARCH)
}

/// Executable file suffix (none on Linux).
pub fn exe_suffix() -> &'static str {
    ""
}

/// node's npm/npx are plain scripts under `bin/` on Linux.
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
