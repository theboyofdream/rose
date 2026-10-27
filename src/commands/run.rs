//! `rose run <target> [-- args]` - run a runtime binary of a version ad hoc.

use super::util::spawn_forward;
use crate::common::errors::{Code, Error, Result};
use crate::intl::Key;
use crate::runtimes::selection::run_exec_version;
use crate::runtimes::spec;
use crate::tf;

pub(crate) fn run(target: &str, args: &[String]) -> Result<()> {
    let parsed = spec::parse_target(target)?;
    let version = run_exec_version(&parsed)?;
    let exe = parsed.runtime.primary_tool_path(&version);
    if !exe.exists() {
        return Err(Error::new(
            Code::NotInstalled,
            tf!(Key::RtNotInstalled, rt = parsed.runtime.as_str(), version = version),
        )
        .help(tf!(
            Key::InstallItHelp,
            rt = parsed.runtime.as_str(),
            version = version
        )));
    }
    let mut cmd = std::process::Command::new(exe);
    cmd.args(args);
    spawn_forward(&mut cmd)
}
