//! `rose install` - install one or more runtime versions
//! (`rose install node@20 bun@1.2` | bare = interactive picker).
//!
//! Targets are attempted in order; a failure does not stop the rest, and the
//! exit code is 1 when any target failed.

use super::picker;
use super::util::Batch;
use crate::common::errors::Result;
use crate::runtimes::{self, spec};

pub(crate) fn run(targets: Vec<String>) -> Result<Batch> {
    if targets.is_empty() {
        let parsed = picker::pick_target("install")?;
        runtimes::install(&parsed)?;
        return Ok(Batch { total: 1, failed: 0 });
    }
    let mut failed = 0;
    for target in &targets {
        let outcome = spec::parse_target(target).and_then(|p| runtimes::install(&p).map(|_| ()));
        if let Err(e) = outcome {
            eprintln!("{e}");
            failed += 1;
        }
    }
    Ok(Batch { total: targets.len(), failed })
}
