//! `rose exec <target> -- <cmd>` - run any command with that version's tools
//! prepended to PATH.

use super::util::spawn_forward;
use crate::common::errors::{Code, Error, Result};
use crate::intl::Key;
use crate::runtimes::selection::run_exec_version;
use crate::runtimes::spec;
use crate::tf;
use std::path::PathBuf;

pub(crate) fn run(target: &str, cmd_args: &[String]) -> Result<()> {
    let parsed = spec::parse_target(target)?;
    let version = run_exec_version(&parsed)?;
    if !parsed.runtime.version_dir(&version).exists() {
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
    let (prog, rest) = cmd_args.split_first().ok_or_else(|| {
        Error::new(Code::InvalidSpec, crate::intl::t(Key::ExecNeedsCmd))
            .help(crate::intl::t(Key::ExecExample))
    })?;
    let mut cmd = std::process::Command::new(prog);
    cmd.args(rest);
    // prepend this version's bin dirs so children resolve its tools
    let mut path_dirs: Vec<PathBuf> = parsed.runtime.version_path_dirs(&version);
    if let Some(cur) = std::env::var_os("PATH") {
        path_dirs.extend(std::env::split_paths(&cur));
    }
    cmd.env(
        "PATH",
        std::env::join_paths(&path_dirs)
            .map_err(|e| Error::new(Code::Store, crate::intl::t(Key::ExecPath)).detail(e.to_string()))?,
    );
    spawn_forward(&mut cmd)
}
