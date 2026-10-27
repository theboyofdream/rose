//! Version selection (docs/src-layout.md): shared resolution policies used by
//! `use`/`uninstall` and `run`/`exec`.
//!
//! - `resolve_prefer_installed`: highest INSTALLED version matching the spec,
//!   else the index resolution - `rose use 20` prefers what you already have.
//!   Bare runtimes ("rose use bun") mean highest installed (nvm's `use node`).
//! - LTS/latest specs follow nvm: use the highest installed release in the
//!   line, and consult the remote index only to build the "not installed" hint.
//! - `run_exec_version`: a bare runtime ("rose run node") means the configured
//!   default - exactly what the M1 shims will resolve - while explicit specs
//!   resolve installed-preferred, then the index.

use crate::common::config;
use crate::common::errors::{Code, Error, Result};
use crate::intl::Key;
use crate::runtimes::{self, spec, spec::Spec, spec::TargetSpec};
use crate::tf;

pub fn resolve_prefer_installed(target: &TargetSpec) -> Result<String> {
    resolve_prefer_installed_with(target, false)
}

/// Read-only variant for `--dry-run`: same policy, but an index lookup never
/// writes the on-disk cache.
pub fn resolve_prefer_installed_read_only(target: &TargetSpec) -> Result<String> {
    resolve_prefer_installed_with(target, true)
}

fn resolve_prefer_installed_with(target: &TargetSpec, read_only: bool) -> Result<String> {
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
    if matches!(target.spec, Spec::Latest | Spec::Lts(_) | Spec::LtsLatest) {
        return resolve_installed_or_index(target, read_only);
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
    if read_only {
        runtimes::resolve_spec_read_only(target)
    } else {
        runtimes::resolve_spec(target)
    }
}

/// nvm-compatible LTS/latest policy: prefer an installed release, and only ask
/// the index when nothing installed matches so the error can name the exact
/// version to install. LTS membership comes from the index (version dirs do
/// not record it). Non-LTS runtimes keep the existing "no LTS lines" error.
fn resolve_installed_or_index(target: &TargetSpec, read_only: bool) -> Result<String> {
    if matches!(target.spec, Spec::Lts(_) | Spec::LtsLatest) && !target.runtime.supports_lts() {
        return if read_only {
            runtimes::resolve_spec_read_only(target)
        } else {
            runtimes::resolve_spec(target)
        };
    }
    let installed = runtimes::installed(target.runtime)?;
    let hit = if matches!(target.spec, Spec::Latest) {
        installed.first().cloned()
    } else if installed.is_empty() {
        None
    } else {
        let index = if read_only {
            runtimes::fetch_index_read_only(target.runtime)?
        } else {
            runtimes::fetch_index(target.runtime)?
        };
        spec::resolve_installed(&target.spec, &installed, &index)
    };
    match hit {
        Some(v) => Ok(v),
        None => {
            if read_only {
                runtimes::resolve_spec_read_only(target)
            } else {
                runtimes::resolve_spec(target)
            }
        }
    }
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
