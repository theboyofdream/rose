//! `rose uninstall` - remove one or more installed versions
//! (`rose uninstall node@20 bun@1.2`).
//!
//! Targets are attempted in order; a failure does not stop the rest, and the
//! exit code is 1 when any target failed.

use super::picker;
use super::util::Batch;
use crate::common::errors::Result;
use crate::runtimes::selection::resolve_prefer_installed;
use crate::runtimes::{self, spec};

pub(crate) fn run(targets: Vec<String>) -> Result<Batch> {
    if targets.is_empty() {
        let parsed = picker::pick_installed_target("uninstall")?;
        let version = resolve_prefer_installed(&parsed)?;
        runtimes::uninstall(parsed.runtime, &version)?;
        return Ok(Batch { total: 1, failed: 0 });
    }
    let mut failed = 0;
    for target in &targets {
        let outcome = spec::parse_target(target).and_then(|parsed| {
            let version = resolve_prefer_installed(&parsed)?;
            runtimes::uninstall(parsed.runtime, &version).map(|_| ())
        });
        if let Err(e) = outcome {
            eprintln!("{e}");
            failed += 1;
        }
    }
    Ok(Batch { total: targets.len(), failed })
}
