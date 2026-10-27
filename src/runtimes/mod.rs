//! The runtimes rose manages (docs/ARCHITECTURE.md 1): every JS runtime -
//! not just node. This module holds the `Backend` trait and the shared install
//! flow (5.4); the `Runtime` model lives in `model.rs`, selection policy in
//! `selection.rs`, and per-runtime code in `node/`, `bun/`, `deno/`.

pub mod bun;
pub mod deno;
pub mod index_cache;
pub mod model;
pub mod node;
pub mod selection;
pub mod spec;

pub use model::Runtime;

use std::path::{Path, PathBuf};
use std::time::Duration;

use crate::common::errors::{Code, Error, Result};
use crate::common::net::download_to;
use crate::common::paths;
use crate::intl::Key;
use crate::runtimes::spec::{IndexEntry, Spec, TargetSpec};
use crate::tf;

// ---------------------------------------------------------------- backend

pub(crate) trait Backend {
    fn runtime(&self) -> Runtime;

    /// Version index, newest-first after caching (impl handles cache + fallback).
    fn fetch_index(&self) -> Result<Vec<IndexEntry>>;

    /// Archive file name; also used as the cache/dist key.
    fn asset(&self, version: &str) -> String;

    fn asset_url(&self, version: &str) -> String;

    /// Checksum text for the asset in this backend's own format.
    fn checksums(&self, version: &str) -> Result<String>;

    fn verify(&self, file: &Path, asset: &str, version: &str) -> Result<()>;

    /// Unpacks the archive into `staging` and returns the directory that
    /// should be renamed into `versions/<runtime>/<v>/`.
    fn unpack(&self, archive: &Path, staging: &Path) -> Result<PathBuf>;
}

/// The single place that maps a runtime to its backend implementation.
pub(crate) fn backend(rt: Runtime) -> &'static dyn Backend {
    match rt {
        Runtime::Node => &node::NodeBackend,
        Runtime::Bun => &bun::BunBackend,
        Runtime::Deno => &deno::DenoBackend,
    }
}

/// Resolves the version part of a target against a backend's index.
fn resolve_version(b: &dyn Backend, spec: &Spec) -> Result<String> {
    if let Spec::Patch(p) = spec {
        return Ok(p.clone());
    }
    if matches!(spec, Spec::Lts(_) | Spec::LtsLatest) && !b.runtime().supports_lts() {
        return Err(Error::new(
            Code::InvalidSpec,
            tf!(Key::RtNoLts, rt = b.runtime().as_str()),
        )
        .help(crate::intl::t(Key::RtNoLtsHelp)));
    }
    let index = b.fetch_index()?;
    spec::resolve(spec, &index).ok_or_else(|| {
        Error::new(
            Code::VersionNotFound,
            tf!(Key::RtNoMatch, rt = b.runtime().as_str()),
        )
        .help(crate::intl::t(Key::RtNoMatchHelp))
    })
}

/// The shared install flow (5.4): download -> verify -> unpack -> atomic rename.
pub(crate) fn install_via(b: &dyn Backend, spec: &Spec) -> Result<String> {
    let version = resolve_version(b, spec)?;
    let rt = b.runtime().as_str();
    let vdir = b.runtime().version_dir(&version);
    if vdir.exists() {
        eprintln!("{}", tf!(Key::RtAlready, rt = rt, version = version));
        return Ok(version);
    }

    let asset = b.asset(&version);
    let dist = paths::dist_dir().join(&asset);

    if dist.exists() {
        eprintln!("{}", tf!(Key::RtUsingCached, path = dist.display()));
    } else {
        download_to(&b.asset_url(&version), &dist)?;
    }

    b.verify(&dist, &asset, &version)?;

    paths::ensure_dir(&paths::tmp_dir())?;
    let staging = paths::tmp_dir().join(format!("{rt}-{version}"));
    let _ = std::fs::remove_dir_all(&staging);
    let unpacked = b.unpack(&dist, &staging)?;
    if !unpacked.exists() {
        return Err(Error::new(Code::Store, crate::intl::t(Key::RtBadLayout))
            .detail(tf!(Key::RtBadLayoutDetail, path = staging.display()))
            .help(crate::intl::t(Key::RtBadLayoutHelp)));
    }
    paths::ensure_dir(&b.runtime().versions_dir())?;
    std::fs::rename(&unpacked, &vdir).map_err(|e| {
        Error::new(Code::Store, tf!(Key::RtFinalize, rt = rt, version = version))
            .detail(e.to_string())
    })?;
    let _ = std::fs::remove_dir_all(&staging);
    eprintln!("{}", tf!(Key::RtInstalled, rt = rt, version = version, path = vdir.display()));
    Ok(version)
}

// ---------------------------------------------------------------- public API

/// Installs a parsed target; returns the exact version installed.
pub fn install(target: &TargetSpec) -> Result<String> {
    install_via(backend(target.runtime), &target.spec)
}

pub fn resolve_spec(target: &TargetSpec) -> Result<String> {
    resolve_version(backend(target.runtime), &target.spec)
}

pub fn fetch_index(rt: Runtime) -> Result<Vec<IndexEntry>> {
    backend(rt).fetch_index()
}

/// Versions installed locally for a runtime, sorted newest first.
pub fn installed(rt: Runtime) -> Result<Vec<String>> {
    let dir = rt.versions_dir();
    if !dir.exists() {
        return Ok(Vec::new());
    }
    let mut out: Vec<(u64, u64, u64, String)> = std::fs::read_dir(&dir)
        .map_err(|e| {
            Error::new(Code::Store, tf!(Key::RtReadDir, path = dir.display()))
                .detail(e.to_string())
        })?
        .filter_map(|e| e.ok())
        .filter(|e| e.path().is_dir())
        .filter_map(|e| {
            let name = e.file_name().to_string_lossy().to_string();
            spec::parse_version(&name).map(|t| (t.0, t.1, t.2, name))
        })
        .collect();
    out.sort();
    out.reverse();
    Ok(out.into_iter().map(|(_, _, _, n)| n).collect())
}

pub fn uninstall(rt: Runtime, version: &str) -> Result<()> {
    let name = rt.as_str();
    let vdir = rt.version_dir(version);
    if !vdir.exists() {
        return Err(Error::new(
            Code::NotInstalled,
            tf!(Key::RtNotInstalled, rt = name, version = version),
        )
        .help(crate::intl::t(Key::RtNotInstalledHelp)));
    }
    let mut last: Option<std::io::Error> = None;
    for attempt in 0..3 {
        match std::fs::remove_dir_all(&vdir) {
            Ok(()) => {
                eprintln!("{}", tf!(Key::RtUninstalled, rt = name, version = version));
                return Ok(());
            }
            Err(e) if attempt < 2 => {
                last = Some(e);
                std::thread::sleep(Duration::from_millis(400 * (attempt as u64 + 1)));
            }
            Err(e) => last = Some(e),
        }
    }
    Err(Error::new(
        Code::StoreBusy,
        tf!(Key::RtInUse, rt = name, version = version),
    )
    .detail(last.map(|e| e.to_string()).unwrap_or_default())
    .help(crate::intl::t(Key::RtInUseHelp1))
    .help(crate::intl::t(Key::RtInUseHelp2)))
}

/// Extracts a backend archive into `staging` (zip by extension, else tar.gz).
pub(crate) fn unpack_backend(archive: &Path, staging: &Path) -> Result<()> {
    if crate::common::fs::is_zip(archive) {
        crate::common::fs::unpack_zip(archive, staging)
    } else {
        crate::common::fs::unpack_targz(archive, staging)
    }
}
