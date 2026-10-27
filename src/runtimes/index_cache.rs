//! Per-runtime dist-index cache (docs/src-layout.md): 24h freshness window,
//! stale reads as offline fallback.

use std::path::Path;
use std::time::Duration;

use crate::common::errors::{Code, Error, Result};
use crate::common::paths;
use crate::constants;
use crate::intl::Key;
use crate::platforms::github;
use crate::runtimes::spec::IndexEntry;
use crate::runtimes::Runtime;
use crate::tf;

/// Ok when a cache file exists and is younger than the freshness window.
pub fn cached_if_fresh(path: &Path) -> Result<Vec<IndexEntry>> {
    if let Ok(meta) = std::fs::metadata(path) {
        if let Ok(modified) = meta.modified() {
            let fresh = modified
                .elapsed()
                .map(|age| age < Duration::from_secs(constants::INDEX_TTL_SECS))
                .unwrap_or(false);
            if fresh {
                if let Some(v) = read_cache(path) {
                    return Ok(v);
                }
            }
        }
    }
    Err(Error::new(Code::Store, crate::intl::t(Key::CacheNoFresh)))
}

pub fn read_cache(path: &Path) -> Option<Vec<IndexEntry>> {
    let s = std::fs::read_to_string(path).ok()?;
    serde_json::from_str(&s).ok()
}

pub fn cache_index(path: &Path, v: &[IndexEntry]) {
    let _ = paths::ensure_dir(path.parent().unwrap_or(Path::new(".")));
    let _ = std::fs::write(path, serde_json::to_string(v).unwrap_or_default());
}

/// Loads a fresh cached index, otherwise calls `fetch`, caches success, and
/// falls back to a stale cache when the fetch fails.
pub fn load_or_fetch(
    rt: Runtime,
    fetch: impl FnOnce() -> Result<Vec<IndexEntry>>,
) -> Result<Vec<IndexEntry>> {
    load_at(&rt.index_cache_path(), rt, fetch, true)
}

/// Read-only variant for `--dry-run`: nothing is written under `cache/`.
/// A cold cache is fetched into memory, and a failed fetch still falls back
/// to the stale cache just like the normal path.
pub fn load_read_only(
    rt: Runtime,
    fetch: impl FnOnce() -> Result<Vec<IndexEntry>>,
) -> Result<Vec<IndexEntry>> {
    load_at(&rt.index_cache_path(), rt, fetch, false)
}

fn load_at(
    path: &Path,
    rt: Runtime,
    fetch: impl FnOnce() -> Result<Vec<IndexEntry>>,
    write_cache: bool,
) -> Result<Vec<IndexEntry>> {
    if let Ok(v) = cached_if_fresh(path) {
        return Ok(v);
    }
    match fetch() {
        Ok(v) => {
            if write_cache {
                cache_index(path, &v);
            }
            Ok(v)
        }
        Err(e) => {
            if let Some(v) = read_cache(path) {
                eprintln!(
                    "{}",
                    tf!(Key::CacheStale, rt = rt.as_str(), path = path.display())
                );
                return Ok(v);
            }
            Err(e)
        }
    }
}

/// Fetches GitHub releases and maps them to the runtime index shape.
pub fn github_index(repo: &str, tag_prefix: &str) -> Result<Vec<IndexEntry>> {
    github::fetch_releases(repo, tag_prefix).map(|releases| {
        releases
            .into_iter()
            .map(|r| IndexEntry {
                version: r.version,
                date: r.date,
                npm: String::new(),
                lts: None,
            })
            .collect()
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::time::{Duration, SystemTime};

    fn entry(version: &str) -> IndexEntry {
        IndexEntry {
            version: version.to_string(),
            date: String::new(),
            npm: String::new(),
            lts: None,
        }
    }

    fn temp_cache(name: &str) -> std::path::PathBuf {
        std::env::temp_dir()
            .join(format!("rose-index-{name}-{}", std::process::id()))
            .join("node-index.json")
    }

    #[test]
    fn read_only_fetch_never_writes_the_cache() {
        let path = temp_cache("ro");
        std::fs::remove_dir_all(path.parent().unwrap()).ok();

        let got = load_at(&path, Runtime::Node, || Ok(vec![entry("20.19.0")]), false).unwrap();
        assert_eq!(got[0].version, "20.19.0");
        assert!(!path.exists(), "read-only fetch must not create the cache file");

        let got = load_at(&path, Runtime::Node, || Ok(vec![entry("20.19.0")]), true).unwrap();
        assert_eq!(got[0].version, "20.19.0");
        assert!(path.exists(), "normal fetch must cache the index");

        std::fs::remove_dir_all(path.parent().unwrap()).ok();
    }

    #[test]
    fn read_only_falls_back_to_stale_cache() {
        let path = temp_cache("stale");
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(&path, r#"[{"version":"22.1.0"}]"#).unwrap();
        // make the cache look old so the fresh-cache check misses
        let old = SystemTime::now() - Duration::from_secs(constants::INDEX_TTL_SECS + 60);
        let f = std::fs::OpenOptions::new().write(true).open(&path).unwrap();
        f.set_modified(old).unwrap();
        drop(f);

        let got = load_at(
            &path,
            Runtime::Node,
            || Err(Error::new(Code::Network, "offline")),
            false,
        )
        .unwrap();
        assert_eq!(got[0].version, "22.1.0");

        std::fs::remove_dir_all(path.parent().unwrap()).ok();
    }
}
