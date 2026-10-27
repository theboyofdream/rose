//! deno backend: GitHub releases of denoland/deno, per-asset `.zip.sha256sum`
//! sidecars in a labeled ("Hash : <hex>") format, binaries at the zip root.

use std::path::{Path, PathBuf};

use crate::common::checksum::sha256_file;
use crate::common::errors::{Code, Error, Result};
use crate::common::net::fetch_text;
use crate::constants;
use crate::intl::Key;
use crate::platforms;
use crate::runtimes::spec::IndexEntry;
use crate::runtimes::{Backend, Runtime};
use crate::tf;

pub struct DenoBackend;

impl Backend for DenoBackend {
    fn runtime(&self) -> Runtime {
        Runtime::Deno
    }

    fn fetch_index(&self) -> Result<Vec<IndexEntry>> {
        crate::runtimes::index_cache::load_or_fetch(Runtime::Deno, || {
            crate::runtimes::index_cache::github_index(
                constants::DENO_REPO,
                constants::DENO_TAG_PREFIX,
            )
        })
    }

    fn fetch_index_read_only(&self) -> Result<Vec<IndexEntry>> {
        crate::runtimes::index_cache::load_read_only(Runtime::Deno, || {
            crate::runtimes::index_cache::github_index(
                constants::DENO_REPO,
                constants::DENO_TAG_PREFIX,
            )
        })
    }

    fn asset(&self, _version: &str) -> String {
        format!("deno-{}.zip", platforms::deno_triple())
    }

    fn asset_url(&self, version: &str) -> String {
        format!(
            "https://github.com/{}/releases/download/{}{version}/{}",
            constants::DENO_REPO,
            constants::DENO_TAG_PREFIX,
            self.asset(version)
        )
    }

    fn checksums(&self, version: &str) -> Result<String> {
        let url = format!(
            "https://github.com/{}/releases/download/{}{version}/{}.sha256sum",
            constants::DENO_REPO,
            constants::DENO_TAG_PREFIX,
            self.asset(version)
        );
        fetch_text(&url)
    }

    /// Sidecar format (label-style):
    /// ```text
    /// Algorithm  : SHA256
    /// Hash       : CBA84B26...
    /// Path       : C:\a\deno\...
    /// ```
    fn verify(&self, file: &Path, asset: &str, version: &str) -> Result<()> {
        let text = self.checksums(version)?;
        let want = text
            .lines()
            .filter_map(|l| {
                let (k, v) = l.split_once(':')?;
                k.trim()
                    .eq_ignore_ascii_case("hash")
                    .then(|| v.trim().to_ascii_lowercase())
            })
            .next()
            .ok_or_else(|| {
                Error::new(Code::ChecksumMismatch, tf!(Key::DenoNoHash, asset = asset))
                    .detail(crate::intl::t(Key::DenoNoHashDetail))
            })?;
        let got = sha256_file(file)?;
        if got != want {
            let _ = std::fs::remove_file(file);
            return Err(Error::new(Code::ChecksumMismatch, tf!(Key::SumMismatch, asset = asset))
                .detail(tf!(Key::SumExpected, want = want))
                .detail(tf!(Key::SumActual, got = got))
                .detail(crate::intl::t(Key::SumDeleted)));
        }
        Ok(())
    }

    fn unpack(&self, archive: &Path, staging: &Path) -> Result<PathBuf> {
        // deno zips put the binary at the root - the staging dir itself is
        // what gets renamed into versions/deno/<v>/
        crate::runtimes::unpack_backend(archive, staging)?;
        Ok(staging.to_path_buf())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn asset_name_matches_platform() {
        let name = DenoBackend.asset("2.9.8");
        assert_eq!(name, format!("deno-{}.zip", platforms::deno_triple()));
        assert!(name.ends_with(".zip"));
    }
}
