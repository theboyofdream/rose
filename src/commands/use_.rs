//! `rose use` / `rose default` - switch the GLOBAL default version
//! (nvm semantics); interactive picker when no target is given.
//!
//! With `--dry-run` the target must be explicit and the config change is
//! printed instead of written.

use super::picker;
use super::plan;
use crate::common::config;
use crate::common::errors::{Code, Error, Result};
use crate::common::paths;
use crate::intl::{t, Key};
use crate::runtimes::selection::{
    resolve_prefer_installed, resolve_prefer_installed_read_only,
};
use crate::runtimes::spec;
use crate::tf;

pub(crate) fn run(target: Option<String>, action: &str, dry_run: bool) -> Result<()> {
    let shown = target.clone().unwrap_or_default();
    let parsed = match target {
        Some(s) => spec::parse_target(&s)?,
        None if dry_run => return Err(plan::needs_target(action)),
        None => picker::pick_target(action)?,
    };
    let version = if dry_run {
        resolve_prefer_installed_read_only(&parsed)?
    } else {
        resolve_prefer_installed(&parsed)?
    };
    if !parsed.runtime.version_dir(&version).exists() {
        return Err(Error::new(
            Code::NotInstalled,
            tf!(Key::RtNotInstalled, rt = parsed.runtime.as_str(), version = version),
        )
        .help(tf!(
            Key::UseInstallFirst,
            rt = parsed.runtime.as_str(),
            version = version
        )));
    }
    let rt = parsed.runtime.as_str();
    if dry_run {
        let cfg = config::Config::load();
        let old = cfg
            .default_version(rt)
            .cloned()
            .unwrap_or_else(|| t(Key::PlanNone).to_string());
        plan::header();
        println!("{}", tf!(Key::PlanUse, action = action, target = shown));
        println!("{}", tf!(Key::PlanVersion, version = version));
        println!(
            "{}",
            tf!(Key::PlanSetDefault, rt = rt, old = old, new = version)
        );
        println!("{}", tf!(Key::PlanWrite, path = paths::config_path().display()));
        return Ok(());
    }
    let mut cfg = config::Config::load();
    cfg.set_default_version(rt, &version);
    cfg.save()?;
    println!("{}", tf!(Key::UseSet, rt = rt, version = version));
    Ok(())
}
