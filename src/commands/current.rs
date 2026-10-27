//! `rose current` - configured defaults per runtime + installed state.

use crate::common::config;
use crate::common::errors::{Code, Error, Result};
use crate::intl::Key;
use crate::runtimes::Runtime;
use crate::tf;

pub(crate) fn run() -> Result<()> {
    let cfg = config::Config::load();
    let mut any = false;
    for rt in Runtime::ALL {
        if let Some(v) = cfg.default_version(rt.as_str()) {
            any = true;
            let state = if rt.version_dir(v).exists() {
                format!("v{v}")
            } else {
                tf!(Key::CurrentMissing, rt = rt.as_str(), version = v)
            };
            println!("{:<6} {state}", format!("{}:", rt.as_str()));
        }
    }
    if !any {
        return Err(Error::new(Code::NotInstalled, crate::intl::t(Key::CurrentNone))
            .help(crate::intl::t(Key::CurrentNoneHelp)));
    }
    Ok(())
}
