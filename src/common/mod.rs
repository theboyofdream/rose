//! Shared utilities and libraries (docs/src-layout.md).
//!
//! - `errors`   - ROSE-Exxxx taxonomy, rustc-style rendering
//! - `config`   - `<ROSE_HOME>/config.toml` (defaults + aliases)
//! - `paths`    - `~/.rose` filesystem layout
//! - `fs`       - archive unpacking (zip / tar.gz)
//! - `json_edit`- format-preserving JSON field edits (project pin)
//! - `net`      - HTTP agent/proxy, download, text/json fetch
//! - `checksum` - sha256 hashing + distro checksum verification

pub mod checksum;
pub mod config;
pub mod errors;
pub mod fs;
pub mod json_edit;
pub mod net;
pub mod paths;
