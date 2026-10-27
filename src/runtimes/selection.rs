//! Version selection (docs/src-layout.md): shared resolution policies used by
//! `use`/`uninstall` and `run`/`exec`.
//!
//! - `resolve_prefer_installed`: highest INSTALLED version matching the spec,
//!   else the index resolution - `rose use 20` prefers what you already have.
//!   Bare runtimes ("rose use bun") mean highest installed (nvm's `use node`).
//! - `run_exec_version`: a bare runtime ("rose run node") means the configured
//!   default - exactly what the M1 shims will resolve - while explicit specs
//!   resolve installed-preferred, then the index.

use crate::common::config;
use crate::common::errors::{Code, Error, Result};
use crate::intl::Key;
use crate::runtimes::{self, spec::Spec, spec::TargetSpec};
use crate::tf;

pub fn resolve_prefer_installed(target: &TargetSpec) -> Result<String> {
    if let Spec::Patch(p) = &target.spec {
        return Ok(p.clone());
    }
    if target.bare_runtime {
        let installed = runtimes::installed(target.runtime)?;
        if let Some(v) = installed.first() {
            return Ok(v.clone());
        }
        return Err(Error::new(
            Code::NotInstalled,
            tf!(Key::SelNoneInstalled, rt = target.runtime.as_str()),
        )
        .help(tf!(Key::SelNoneInstalledHelp, rt = target.runtime.as_str())));
    }
    if matches!(target.spec, Spec::Lts(_) | Spec::LtsLatest) {
        return runtimes::resolve_spec(target); // lts lines need the index
    }
    let installed = runtimes::installed(target.runtime)?;
    let best = installed
        .iter()
        .find(|v| match (&target.spec, runtimes::spec::parse_version(v)) {
            (Spec::Major(m), Some(t)) => t.0 == *m,
            (Spec::Minor(m, n), Some(t)) => t.0 == *m && t.1 == *n,
            _ => false,
        });
    if let Some(v) = best {
        return Ok(v.clone());
    }
    runtimes::resolve_spec(target)
}

pub fn run_exec_version(target: &TargetSpec) -> Result<String> {
    if target.bare_runtime {
        let cfg = config::Config::load();
        return cfg
            .default_version(target.runtime.as_str())
            .cloned()
            .ok_or_else(|| {
                Error::new(
                    Code::NotInstalled,
                    tf!(Key::SelNoDefault, rt = target.runtime.as_str()),
                )
                .help(tf!(Key::SelNoDefaultHelp, rt = target.runtime.as_str()))
            });
    }
    resolve_prefer_installed(target)
}
