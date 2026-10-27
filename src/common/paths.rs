//! Filesystem layout (docs/ARCHITECTURE.md section 4).
//!
//! Everything lives under one home dir (ROSE_HOME, default `~/.rose`):
//! `bin/` (shims, later), `versions/<runtime>/<v>/` (stock dists, untouched),
//! `cache/` (per-runtime index + downloaded archives), `tmp/` (staging for
//! atomic installs), `config.toml`.

use std::path::PathBuf;

use crate::common::errors::{Code, Error, Result};
use crate::intl::Key;
use crate::tf;

pub fn home() -> PathBuf {
    if let Some(h) = std::env::var_os("ROSE_HOME") {
        if !h.is_empty() {
            return PathBuf::from(h);
        }
    }
    dirs::home_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join(".rose")
}

// `bin/` is where shims + the nvm alias land in M1 (docs/ARCHITECTURE.md section 5.1);
// kept here so the section 4 layout stays defined in one place.
#[allow(dead_code)]
pub fn bin_dir() -> PathBuf {
    home().join("bin")
}

/// Directory of installed versions for a runtime name (`node`, `bun`, ...).
pub fn versions_dir(runtime: &str) -> PathBuf {
    home().join("versions").join(runtime)
}

pub fn version_dir(runtime: &str, version: &str) -> PathBuf {
    versions_dir(runtime).join(version)
}

pub fn cache_dir() -> PathBuf {
    home().join("cache")
}

/// Downloaded archives, reused across installs (asset names are
/// runtime-prefixed, so the flat dir is collision-free).
pub fn dist_dir() -> PathBuf {
    cache_dir().join("dist")
}

pub fn index_cache_path(runtime: &str) -> PathBuf {
    cache_dir().join(format!("{runtime}-index.json"))
}

/// Staging area for atomic installs; cleaned on next run.
pub fn tmp_dir() -> PathBuf {
    home().join("tmp")
}

pub fn config_path() -> PathBuf {
    home().join("config.toml")
}

/// Base URL of the node dist mirror (ROSE_NODE_MIRROR overrides).
pub fn node_mirror() -> String {
    std::env::var("ROSE_NODE_MIRROR")
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "https://nodejs.org/dist".to_string())
        .trim_end_matches('/')
        .to_string()
}

/// Ensures a directory exists, mapping failures to a store error.
pub fn ensure_dir(p: &std::path::Path) -> Result<()> {
    std::fs::create_dir_all(p).map_err(|e| {
        Error::new(Code::Store, tf!(Key::PathCreateDir, path = p.display()))
            .detail(e.to_string())
    })
}
