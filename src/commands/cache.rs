//! `rose cache dir|clean` - download cache operations.

use super::plan;
use crate::common::errors::{Code, Error, Result};
use crate::common::paths;
use crate::intl::{t, Key};
use crate::runtimes::Runtime;
use crate::tf;

pub(crate) fn run_dir() -> Result<()> {
    println!("{}", paths::cache_dir().display());
    Ok(())
}

pub(crate) fn run_clean(dry_run: bool) -> Result<()> {
    if dry_run {
        return print_clean_plan();
    }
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
                Error::new(Code::Store, t(Key::CacheRemoveIndex)).detail(e.to_string())
            })?;
            removed += 1;
        }
    }
    println!("{}", tf!(Key::CacheCleaned, count = removed));
    Ok(())
}

/// Lists exactly what `clean` would remove, including file counts and sizes.
fn print_clean_plan() -> Result<()> {
    plan::header();
    println!("{}", t(Key::PlanCacheClean));
    let mut found = false;
    for dir in [paths::dist_dir(), paths::tmp_dir()] {
        if !dir.exists() {
            continue;
        }
        found = true;
        let (count, bytes) = plan::usage(&dir);
        if count == 0 {
            println!("{}", tf!(Key::PlanRemoveEmpty, path = dir.display()));
        } else {
            println!(
                "{}",
                tf!(
                    Key::PlanRemoveDir,
                    path = dir.display(),
                    count = count,
                    size = plan::size(bytes)
                )
            );
        }
    }
    for rt in Runtime::ALL {
        let index = rt.index_cache_path();
        if let Ok(meta) = std::fs::metadata(&index) {
            found = true;
            println!(
                "{}",
                tf!(
                    Key::PlanRemoveFile,
                    path = index.display(),
                    size = plan::size(meta.len())
                )
            );
        }
    }
    if !found {
        println!("{}", t(Key::PlanNothing));
    }
    Ok(())
}
