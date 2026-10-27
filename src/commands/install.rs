//! `rose install` - install one or more runtime versions
//! (`rose install node@20 bun@1.2` | bare = interactive picker).
//!
//! Targets are attempted in order; a failure does not stop the rest, and the
//! exit code is 1 when any target failed. With `--dry-run` each target is
//! resolved read-only and described instead of installed.

use super::picker;
use super::plan;
use super::util::Batch;
use crate::common::errors::Result;
use crate::intl::{t, Key};
use crate::runtimes::{self, spec, InstallPlan};
use crate::tf;

pub(crate) fn run(targets: Vec<String>, dry_run: bool) -> Result<Batch> {
    if targets.is_empty() {
        if dry_run {
            return Err(plan::needs_target("install"));
        }
        let parsed = picker::pick_target("install")?;
        runtimes::install(&parsed)?;
        return Ok(Batch { total: 1, failed: 0 });
    }
    if dry_run {
        plan::header();
    }
    let mut failed = 0;
    for target in &targets {
        let outcome = spec::parse_target(target).and_then(|p| {
            if dry_run {
                print_install(target, &runtimes::plan_install(&p)?);
                Ok(())
            } else {
                runtimes::install(&p).map(|_| ())
            }
        });
        if let Err(e) = outcome {
            eprintln!("{e}");
            failed += 1;
        }
    }
    Ok(Batch { total: targets.len(), failed })
}

/// One planned install: version, archive, cache state, destination.
fn print_install(target: &str, p: &InstallPlan) {
    println!("{}", tf!(Key::PlanInstall, target = target));
    println!("{}", tf!(Key::PlanVersion, version = p.version));
    if p.installed {
        println!("{}", t(Key::PlanSkipInstalled));
        return;
    }
    println!("{}", tf!(Key::PlanArchive, asset = p.asset));
    println!("{}", tf!(Key::PlanUrl, url = p.url));
    println!(
        "{}",
        if p.cached {
            t(Key::PlanCacheHit)
        } else {
            t(Key::PlanCacheMiss)
        }
    );
    println!("{}", tf!(Key::PlanDest, path = p.dest.display()));
}
