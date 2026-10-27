//! `rose use` / `rose default` - switch the GLOBAL default version
//! (nvm semantics); interactive picker when no target is given.

use crate::common::config;
use crate::common::errors::{Code, Error, Result};
use crate::intl::Key;
use super::picker;
use crate::runtimes::selection::resolve_prefer_installed;
use crate::runtimes::spec;
use crate::tf;

pub(crate) fn run(target: Option<String>, action: &str) -> Result<()> {
    let parsed = match target {
        Some(s) => spec::parse_target(&s)?,
        None => picker::pick_target(action)?,
    };
    let version = resolve_prefer_installed(&parsed)?;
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
    let mut cfg = config::Config::load();
    cfg.set_default_version(parsed.runtime.as_str(), &version);
    cfg.save()?;
    println!(
        "{}",
        tf!(Key::UseSet, rt = parsed.runtime.as_str(), version = version)
    );
    Ok(())
}
