//! `rose uninstall` - remove one or more installed versions
//! (`rose uninstall node@20 bun@1.2`).
//!
//! Targets are attempted in order; a failure does not stop the rest, and the
//! exit code is 1 when any target failed. With `--dry-run` each target is
//! resolved and described instead of removed.

use super::picker;
use super::plan;
use super::util::Batch;
use crate::common::config;
use crate::common::errors::Result;
use crate::intl::{t, Key};
use crate::runtimes::selection::{resolve_prefer_installed, resolve_prefer_installed_read_only};
use crate::runtimes::{self, spec};
use crate::tf;

pub(crate) fn run(targets: Vec<String>, dry_run: bool) -> Result<Batch> {
    if targets.is_empty() {
        if dry_run {
            return Err(plan::needs_target("uninstall"));
        }
        let parsed = picker::pick_installed_target("uninstall")?;
        let version = resolve_prefer_installed(&parsed)?;
        runtimes::uninstall(parsed.runtime, &version)?;
        return Ok(Batch { total: 1, failed: 0 });
    }
    if dry_run {
        plan::header();
    }
    let mut failed = 0;
    for target in &targets {
        let outcome = spec::parse_target(target).and_then(|parsed| {
            let version = if dry_run {
                resolve_prefer_installed_read_only(&parsed)?
            } else {
                resolve_prefer_installed(&parsed)?
            };
            if dry_run {
                runtimes::ensure_installed(parsed.runtime, &version)?;
                print_uninstall(target, parsed.runtime, &version);
                Ok(())
            } else {
                runtimes::uninstall(parsed.runtime, &version).map(|_| ())
            }
        });
        if let Err(e) = outcome {
            eprintln!("{e}");
            failed += 1;
        }
    }
    Ok(Batch { total: targets.len(), failed })
}

fn print_uninstall(target: &str, rt: runtimes::Runtime, version: &str) {
    println!("{}", tf!(Key::PlanUninstall, target = target));
    println!("{}", tf!(Key::PlanVersion, version = version));
    println!(
        "{}",
        tf!(Key::PlanRemove, path = rt.version_dir(version).display())
    );
    if config::Config::load().default_version(rt.as_str()).map(String::as_str) == Some(version) {
        println!("{}", t(Key::PlanWarnDefault));
    }
}
