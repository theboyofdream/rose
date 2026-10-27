//! bun backend: GitHub releases of oven-sh/bun, node-style SHASUMS256.txt,
//! single static binary archives (recent zips nest under one root folder).

use std::path::{Path, PathBuf};

use crate::common::checksum::verify_node_style;
use crate::common::errors::{Code, Error, Result};
use crate::common::net::fetch_text;
use crate::constants;
use crate::intl::Key;
use crate::platforms;
use crate::runtimes::spec::IndexEntry;
use crate::runtimes::{Backend, Runtime};
use crate::tf;

pub struct BunBackend;

impl Backend for BunBackend {
    fn runtime(&self) -> Runtime {
        Runtime::Bun
    }

    fn fetch_index(&self) -> Result<Vec<IndexEntry>> {
        crate::runtimes::index_cache::load_or_fetch(Runtime::Bun, || {
            crate::runtimes::index_cache::github_index(
                constants::BUN_REPO,
                constants::BUN_TAG_PREFIX,
            )
        })
    }

    fn fetch_index_read_only(&self) -> Result<Vec<IndexEntry>> {
        crate::runtimes::index_cache::load_read_only(Runtime::Bun, || {
            crate::runtimes::index_cache::github_index(
                constants::BUN_REPO,
                constants::BUN_TAG_PREFIX,
            )
        })
    }

    fn asset(&self, _version: &str) -> String {
        let (os, arch) = platforms::bun_tokens();
        format!("bun-{os}-{arch}.zip")
    }

    fn asset_url(&self, version: &str) -> String {
        format!(
            "https://github.com/{}/releases/download/{}{version}/{}",
            constants::BUN_REPO,
            constants::BUN_TAG_PREFIX,
            self.asset(version)
        )
    }

    fn checksums(&self, version: &str) -> Result<String> {
        let url = format!(
            "https://github.com/{}/releases/download/{}{version}/SHASUMS256.txt",
            constants::BUN_REPO,
            constants::BUN_TAG_PREFIX
        );
        fetch_text(&url)
    }

    fn verify(&self, file: &Path, asset: &str, version: &str) -> Result<()> {
        verify_node_style(file, asset, &self.checksums(version)?)
    }

    fn unpack(&self, archive: &Path, staging: &Path) -> Result<PathBuf> {
        crate::runtimes::unpack_backend(archive, staging)?;
        // recent bun zips nest everything under `bun-windows-x64/`-style root
        // folder; older layouts put binaries at the zip root. Return the
        // single root folder when present, else the staging dir itself.
        let entries: Vec<_> = std::fs::read_dir(staging)
            .map_err(|e| {
                Error::new(Code::Store, tf!(Key::BunReadDir, path = staging.display()))
                    .detail(e.to_string())
            })?
            .filter_map(|e| e.ok())
            .collect();
        if entries.len() == 1 && entries[0].path().is_dir() {
            return Ok(entries[0].path());
        }
        Ok(staging.to_path_buf())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn asset_name_matches_platform() {
        let name = BunBackend.asset("1.4.4");
        let (os, arch) = platforms::bun_tokens();
        assert_eq!(name, format!("bun-{os}-{arch}.zip"));
    }
}
