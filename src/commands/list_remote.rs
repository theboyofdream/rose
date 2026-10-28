//! `rose list-remote` - versions available on the remote index, with filters.

use crate::common::errors::{Code, Error, Result};
use crate::intl::Key;
use crate::runtimes::{self, spec, Runtime};
use crate::tf;

pub(crate) fn run(filter: Option<String>) -> Result<()> {
    let target = match filter {
        Some(s) => spec::parse_target(&s)?,
        None => spec::TargetSpec {
            runtime: Runtime::Node,
            spec: spec::Spec::Latest,
            bare_runtime: false,
        },
    };
    let index = runtimes::fetch_index(target.runtime)?;
    let mut shown = 0usize;
    for e in &index {
        let v = spec::parse_version(e.clean());
        let keep = match (&target.spec, v) {
            (spec::Spec::Latest | spec::Spec::LtsLatest, _) => true,
            (spec::Spec::Major(m), Some(t)) => t.0 == *m,
            (spec::Spec::Minor(m, n), Some(t)) => t.0 == *m && t.1 == *n,
            (spec::Spec::Patch(p), Some(t)) => spec::parse_version(p) == Some(t),
            (spec::Spec::Lts(name), _) => {
                target.runtime.supports_lts()
                    && e.lts_name().map(|n| n.eq_ignore_ascii_case(name)).unwrap_or(false)
            }
            _ => false,
        };
        if !keep {
            continue;
        }
        let lts = e
            .lts_name()
            .map(|n| tf!(Key::RemoteLts, name = n))
            .unwrap_or_default();
        println!("v{}{lts}   {}", e.clean(), e.date);
        shown += 1;
    }
    if shown == 0 {
        return Err(Error::new(Code::VersionNotFound, crate::intl::t(Key::RemoteNoMatch))
            .help(crate::intl::t(Key::RemoteNoMatchHelp)));
    }
    Ok(())
}
