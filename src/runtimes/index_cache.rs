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
    let path = rt.index_cache_path();
    if let Ok(v) = cached_if_fresh(&path) {
        return Ok(v);
    }
    match fetch() {
        Ok(v) => {
            cache_index(&path, &v);
            Ok(v)
        }
        Err(e) => {
            if let Some(v) = read_cache(&path) {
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
