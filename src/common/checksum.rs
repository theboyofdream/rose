//! Checksum hashing and verification (docs/src-layout.md `common/checksum`).
//!
//! Two distro formats are supported:
//! - node-style `SHASUMS256.txt`: `<hex>  <name>` lines (node, bun)
//! - deno's labeled per-asset sidecar (`Hash : <hex>`), parsed by the deno
//!   backend in `runtimes/deno/`

use std::path::Path;

use sha2::{Digest, Sha256};

use crate::common::errors::{Code, Error, Result};
use crate::intl::Key;
use crate::tf;

pub fn sha256_file(path: &Path) -> Result<String> {
    let mut f = std::fs::File::open(path).map_err(|e| {
        Error::new(Code::Store, tf!(Key::SumOpen, path = path.display())).detail(e.to_string())
    })?;
    let mut h = Sha256::new();
    std::io::copy(&mut f, &mut h).map_err(|e| {
        Error::new(Code::Store, tf!(Key::SumHash, path = path.display())).detail(e.to_string())
    })?;
    Ok(format!("{:x}", h.finalize()))
}

/// node-style checksums: `<hex>  <name>` lines (node and bun).
pub fn verify_node_style(file: &Path, asset: &str, shasums: &str) -> Result<()> {
    let want = shasums
        .lines()
        .filter_map(|l| l.split_whitespace().next().zip(l.split_whitespace().nth(1)))
        .find(|(_, name)| *name == asset)
        .map(|(h, _)| h)
        .ok_or_else(|| {
            Error::new(Code::ChecksumMismatch, tf!(Key::SumMissing, asset = asset))
                .detail(crate::intl::t(Key::SumMissingDetail))
        })?;
    let got = sha256_file(file)?;
    if !got.eq_ignore_ascii_case(want) {
        let _ = std::fs::remove_file(file);
        return Err(Error::new(Code::ChecksumMismatch, tf!(Key::SumMismatch, asset = asset))
            .detail(tf!(Key::SumExpected, want = want))
            .detail(tf!(Key::SumActual, got = got))
            .detail(crate::intl::t(Key::SumDeleted)));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn node_style_verify_accepts_and_rejects() {
        let dir = std::env::temp_dir().join(format!("rose-sha-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let f = dir.join("pkg.zip");
        std::fs::write(&f, b"hello").unwrap();
        let mut h = Sha256::new();
        h.update(b"hello");
        let real = format!("{:x}", h.finalize());
        verify_node_style(&f, "pkg.zip", &format!("{real}  pkg.zip\n")).expect("must pass");
        let err =
            verify_node_style(&f, "pkg.zip", &format!("{:0>64}  pkg.zip\n", "0")).expect_err("must fail");
        assert_eq!(err.id(), "ROSE-E3002");
        std::fs::remove_dir_all(&dir).ok();
    }
}
