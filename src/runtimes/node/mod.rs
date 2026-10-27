//! node backend: nodejs.org dist index, SHASUMS256.txt, per-platform archives.
//! nodejs.org is node's distribution platform, so its URL building lives here
//! (docs/src-layout.md ?Q9 answer).

use std::path::{Path, PathBuf};

use crate::common::checksum::verify_node_style;
use crate::common::errors::{Code, Result};
use crate::common::net::{fetch_json, fetch_text};
use crate::common::paths;
use crate::platforms;
use crate::runtimes::index_cache;
use crate::runtimes::spec::IndexEntry;
use crate::runtimes::{Backend, Runtime};

pub struct NodeBackend;

impl NodeBackend {
    fn platform_tokens() -> (&'static str, &'static str, &'static str) {
        platforms::node_tokens()
    }
}

impl Backend for NodeBackend {
    fn runtime(&self) -> Runtime {
        Runtime::Node
    }

    /// Index with 24h cache; falls back to a stale cache when offline.
    fn fetch_index(&self) -> Result<Vec<IndexEntry>> {
        index_cache::load_or_fetch(Runtime::Node, || {
            let url = format!("{}/index.json", paths::node_mirror());
            fetch_json::<Vec<IndexEntry>>(&url, Code::IndexUnavailable)
        })
    }

    fn fetch_index_read_only(&self) -> Result<Vec<IndexEntry>> {
        index_cache::load_read_only(Runtime::Node, || {
            let url = format!("{}/index.json", paths::node_mirror());
            fetch_json::<Vec<IndexEntry>>(&url, Code::IndexUnavailable)
        })
    }

    fn asset(&self, version: &str) -> String {
        let (os, arch, ext) = Self::platform_tokens();
        format!("node-v{version}-{os}-{arch}.{ext}")
    }

    fn asset_url(&self, version: &str) -> String {
        format!("{}/v{version}/{}", paths::node_mirror(), self.asset(version))
    }

    fn checksums(&self, version: &str) -> Result<String> {
        let url = format!("{}/v{version}/SHASUMS256.txt", paths::node_mirror());
        fetch_text(&url)
    }

    fn verify(&self, file: &Path, asset: &str, version: &str) -> Result<()> {
        verify_node_style(file, asset, &self.checksums(version)?)
    }

    fn unpack(&self, archive: &Path, staging: &Path) -> Result<PathBuf> {
        crate::runtimes::unpack_backend(archive, staging)?;
        // archive layout: <staging>/node-v<v>-<plat>/
        // staging dir is named "node-<version>" by install_via
        let version = staging
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or_default()
            .trim_start_matches("node-");
        let (os, arch, _) = Self::platform_tokens();
        Ok(staging.join(format!("node-v{version}-{os}-{arch}")))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn asset_name_matches_platform() {
        let name = NodeBackend.asset("20.19.0");
        let (os, arch, ext) = platforms::node_tokens();
        assert_eq!(name, format!("node-v20.19.0-{os}-{arch}.{ext}"));
    }
}
