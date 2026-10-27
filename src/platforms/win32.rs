//! Windows (win32) specifics.

/// (os, arch, archive ext) tokens for nodejs.org asset names
/// (`node-v20.19.0-win-x64.zip`).
pub fn node_tokens() -> (&'static str, &'static str, &'static str) {
    ("win", node_arch(), "zip")
}

/// (os, arch) tokens for bun release asset names (`bun-windows-x64.zip`).
pub fn bun_tokens() -> (&'static str, &'static str) {
    ("windows", bun_arch())
}

/// rust-style target triple used by deno release assets
/// (`deno-x86_64-pc-windows-msvc.zip`).
pub fn deno_triple() -> String {
    format!("{}-pc-windows-msvc", std::env::consts::ARCH)
}

/// Executable file suffix ("node.exe").
pub fn exe_suffix() -> &'static str {
    ".exe"
}

/// node's npm/npx ship as .cmd shims on windows.
pub fn node_script_suffix() -> &'static str {
    ".cmd"
}

/// node asset names use `arm64` (not aarch64) on windows.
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
