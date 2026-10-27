//! `rose alias` / `rose unalias` - named aliases (nvm-style, `lts -> 20`).

use crate::common::config;
use crate::common::errors::{Code, Error, Result};
use crate::intl::Key;
use crate::tf;

pub(crate) fn run(name: Option<String>, spec: Option<String>) -> Result<()> {
    let mut cfg = config::Config::load();
    match (name, spec) {
        (None, _) => {
            if cfg.aliases.is_empty() {
                println!("{}", crate::intl::t(Key::AliasNone));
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
                .help(crate::intl::t(Key::AliasListHelp))),
        },
        (Some(n), Some(s)) => {
            cfg.aliases.insert(n, s);
            cfg.save()?;
            Ok(())
        }
    }
}

pub(crate) fn run_unalias(name: &str) -> Result<()> {
    let mut cfg = config::Config::load();
    match cfg.aliases.remove(name) {
        Some(_) => {
            cfg.save()?;
            Ok(())
        }
        None => Err(Error::new(Code::NotInstalled, tf!(Key::AliasMissing, name = name))
            .help(crate::intl::t(Key::AliasListHelp))),
    }
}
