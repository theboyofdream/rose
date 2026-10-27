//! `rose cache dir|clean` - download cache operations.

use crate::common::errors::{Code, Error, Result};
use crate::common::paths;
use crate::intl::Key;
use crate::runtimes::Runtime;
use crate::tf;

pub(crate) fn run_dir() -> Result<()> {
    println!("{}", paths::cache_dir().display());
    Ok(())
}

pub(crate) fn run_clean() -> Result<()> {
    let mut removed = 0usize;
    for dir in [paths::dist_dir(), paths::tmp_dir()] {
        if dir.exists() {
            std::fs::remove_dir_all(&dir).map_err(|e| {
                Error::new(Code::Store, tf!(Key::CacheCleanFail, path = dir.display()))
                    .detail(e.to_string())
            })?;
            removed += 1;
        }
    }
    for rt in Runtime::ALL {
        let index = rt.index_cache_path();
        if index.exists() {
            std::fs::remove_file(&index).map_err(|e| {
                Error::new(Code::Store, crate::intl::t(Key::CacheRemoveIndex))
                    .detail(e.to_string())
            })?;
            removed += 1;
        }
    }
    println!("{}", tf!(Key::CacheCleaned, count = removed));
    Ok(())
}
