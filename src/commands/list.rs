//! `rose list` - installed versions, grouped by runtime, `*` marks the default.

use crate::common::config;
use crate::common::errors::Result;
use crate::intl::Key;
use crate::runtimes::{self, Runtime};
use crate::tf;

pub(crate) fn run() -> Result<()> {
    let cfg = config::Config::load();
    let mut any = false;
    for rt in Runtime::ALL {
        let installed = runtimes::installed(rt)?;
        let default = cfg.default_version(rt.as_str()).cloned();
        let marked: Vec<String> = installed
            .iter()
            .map(|v| {
                if default.as_deref() == Some(v.as_str()) {
                    format!("v{v} *")
                } else {
                    format!("v{v}")
                }
            })
            .collect();
        if !marked.is_empty() || default.is_some() {
            any = true;
        }
        match (marked.is_empty(), default.as_deref()) {
            (true, None) => {}
            (true, Some(d)) => println!(
                "{:<6} {}",
                format!("{}:", rt.as_str()),
                tf!(Key::LsDefaultMissing, version = d)
            ),
            (false, _) => println!("{:<6} {}", format!("{}:", rt.as_str()), marked.join("  ")),
        }
    }
    if !any {
        println!("{}", crate::intl::t(Key::LsEmpty));
    }
    Ok(())
}
