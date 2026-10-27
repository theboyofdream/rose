//! Archive unpacking (docs/src-layout.md `common/fs`): zip with path-traversal
//! guard, tar.gz via the sanitizing tar crate.

use std::path::Path;

use crate::common::errors::{Code, Error, Result};
use crate::common::paths;
use crate::intl::Key;
use crate::tf;

/// Extracts a .zip into `dest` (guards against path traversal).
pub fn unpack_zip(archive: &Path, dest: &Path) -> Result<()> {
    let f = std::fs::File::open(archive).map_err(|e| {
        Error::new(Code::Store, tf!(Key::FsOpen, path = archive.display())).detail(e.to_string())
    })?;
    let mut zip = zip::ZipArchive::new(f).map_err(|e| {
        Error::new(Code::Store, tf!(Key::FsCorrupt, path = archive.display()))
            .detail(e.to_string())
    })?;
    paths::ensure_dir(dest)?;
    for i in 0..zip.len() {
        let mut entry = zip.by_index(i).map_err(|e| {
            Error::new(Code::Store, tf!(Key::FsCorrupt, path = archive.display()))
                .detail(e.to_string())
        })?;
        let name = entry.name().to_string();
        if name.contains("..") {
            return Err(Error::new(Code::Store, crate::intl::t(Key::FsUnsafePath)).detail(name));
        }
        let out = dest.join(&name);
        if entry.is_dir() {
            paths::ensure_dir(&out)?;
        } else {
            paths::ensure_dir(out.parent().unwrap_or(Path::new(".")))?;
            let mut w = std::fs::File::create(&out).map_err(|e| {
                Error::new(Code::Store, tf!(Key::FsCreate, path = out.display()))
                    .detail(e.to_string())
            })?;
            std::io::copy(&mut entry, &mut w).map_err(|e| {
                Error::new(Code::Store, tf!(Key::FsWrite, path = out.display()))
                    .detail(e.to_string())
            })?;
            #[cfg(unix)]
            if let Some(mode) = entry.unix_mode() {
                use std::os::unix::fs::PermissionsExt;
                let _ = std::fs::set_permissions(&out, std::fs::Permissions::from_mode(mode));
            }
        }
    }
    Ok(())
}

/// Extracts a .tar.gz into `dest` (the tar crate sanitizes entry paths).
pub fn unpack_targz(archive: &Path, dest: &Path) -> Result<()> {
    let f = std::fs::File::open(archive).map_err(|e| {
        Error::new(Code::Store, tf!(Key::FsOpen, path = archive.display())).detail(e.to_string())
    })?;
    let gz = flate2::read::GzDecoder::new(f);
    let mut ar = tar::Archive::new(gz);
    paths::ensure_dir(dest)?;
    ar.unpack(dest).map_err(|e| {
        Error::new(Code::Store, tf!(Key::FsUnpack, path = archive.display()))
            .detail(e.to_string())
    })?;
    Ok(())
}

/// True when the archive is a zip (by extension); else tar.gz.
pub fn is_zip(archive: &Path) -> bool {
    archive.extension().map(|e| e == "zip").unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn zip_roundtrip_and_traversal_guard() {
        let dir = std::env::temp_dir().join(format!("rose-zip-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();

        let zip_path = dir.join("pkg.zip");
        {
            let f = std::fs::File::create(&zip_path).unwrap();
            let mut w = zip::ZipWriter::new(f);
            w.start_file("pkg/node.exe", zip::write::SimpleFileOptions::default()).unwrap();
            std::io::Write::write_all(&mut w, b"fake bin").unwrap();
            w.finish().unwrap();
        }
        let staging = dir.join("staging");
        unpack_zip(&zip_path, &staging).expect("unpack");
        assert!(staging.join("pkg/node.exe").exists());

        let evil = dir.join("evil.zip");
        {
            let f = std::fs::File::create(&evil).unwrap();
            let mut w = zip::ZipWriter::new(f);
            w.start_file("../evil.txt", zip::write::SimpleFileOptions::default()).unwrap();
            std::io::Write::write_all(&mut w, b"nope").unwrap();
            w.finish().unwrap();
        }
        assert!(unpack_zip(&evil, &dir.join("s2")).is_err());
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn targz_roundtrip_unpack() {
        let dir = std::env::temp_dir().join(format!("rose-tgz-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let tgz = dir.join("pkg.tar.gz");
        {
            let f = std::fs::File::create(&tgz).unwrap();
            let enc = flate2::write::GzEncoder::new(f, flate2::Compression::fast());
            let mut ar = tar::Builder::new(enc);
            let mut src = tar::Header::new_gnu();
            let data = b"fake bin";
            src.set_size(data.len() as u64);
            src.set_mode(0o755);
            src.set_cksum();
            ar.append_data(&mut src, "pkg/bin/node", &data[..]).unwrap();
            ar.into_inner().unwrap().finish().unwrap();
        }
        let staging = dir.join("staging");
        unpack_targz(&tgz, &staging).expect("unpack");
        assert!(staging.join("pkg/bin/node").exists());
        std::fs::remove_dir_all(&dir).ok();
    }
}
