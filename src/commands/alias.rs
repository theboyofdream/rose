//! `rose alias` / `rose unalias` - named aliases (nvm-style, `lts -> 20`).
//!
//! With `--dry-run` only the config change is printed; listing and showing an
//! alias stay read-only and ignore the flag.

use super::plan;
use crate::common::config;
use crate::common::errors::{Code, Error, Result};
use crate::common::paths;
use crate::intl::{t, Key};
use crate::tf;

pub(crate) fn run(name: Option<String>, spec: Option<String>, dry_run: bool) -> Result<()> {
    let mut cfg = config::Config::load();
    match (name, spec) {
        (None, _) => {
            if cfg.aliases.is_empty() {
                println!("{}", t(Key::AliasNone));
            }
            for (n, v) in &cfg.aliases {
                println!("{}", tf!(Key::AliasPair, name = n, spec = v));
            }
            Ok(())
        }
        (Some(n), None) => match cfg.aliases.get(&n) {
            Some(v) => {
                println!("{}", tf!(Key::AliasPair, name = n, spec = v));
                Ok(())
            }
            None => Err(Error::new(Code::NotInstalled, tf!(Key::AliasMissing, name = n))
                .help(t(Key::AliasListHelp))),
        },
        (Some(n), Some(s)) => {
            if dry_run {
                let old = cfg
                    .aliases
                    .get(&n)
                    .cloned()
                    .unwrap_or_else(|| t(Key::PlanNone).to_string());
                plan::header();
                println!("{}", tf!(Key::PlanAlias, name = n, spec = s));
                println!("{}", tf!(Key::PlanSetAlias, name = n, old = old, new = s));
                println!("{}", tf!(Key::PlanWrite, path = paths::config_path().display()));
                return Ok(());
            }
            cfg.aliases.insert(n, s);
            cfg.save()?;
            Ok(())
        }
    }
}

pub(crate) fn run_unalias(name: &str, dry_run: bool) -> Result<()> {
    let mut cfg = config::Config::load();
    match cfg.aliases.remove(name) {
        Some(old) if dry_run => {
            plan::header();
            println!("{}", tf!(Key::PlanUnalias, name = name));
            println!("{}", tf!(Key::PlanRemoveAlias, name = name, old = old));
            println!("{}", tf!(Key::PlanWrite, path = paths::config_path().display()));
            Ok(())
        }
        Some(_) => {
            cfg.save()?;
            Ok(())
        }
        None => Err(Error::new(Code::NotInstalled, tf!(Key::AliasMissing, name = name))
            .help(t(Key::AliasListHelp))),
    }
}
