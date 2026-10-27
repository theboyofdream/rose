//! Exit-code plumbing shared by the command modules.

use crate::common::errors::{Code, Error, Result};
use crate::intl::Key;
use crate::tf;

/// Maps a Result to a process exit code, printing errors in section 6.3 format.
pub fn report(r: Result<()>) -> i32 {
    match r {
        Ok(()) => 0,
        Err(e) => {
            eprintln!("{e}");
            1
        }
    }
}

/// Outcome of a command that accepts several targets.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Batch {
    pub total: usize,
    pub failed: usize,
}

/// Exit code for batch commands: 1 when any target failed. The command prints
/// each failure; this only adds the one-line summary.
pub fn report_batch(r: Result<Batch>) -> i32 {
    match r {
        Ok(b) if b.failed == 0 => 0,
        Ok(b) => {
            eprintln!("{}", tf!(Key::BatchFailed, failed = b.failed, total = b.total));
            1
        }
        Err(e) => {
            eprintln!("{e}");
            1
        }
    }
}

/// Spawns a child, forwarding its exit code; signal deaths map to 1.
pub fn spawn_forward(cmd: &mut std::process::Command) -> Result<()> {
    let status = cmd.status().map_err(|e| {
        Error::new(
            Code::Store,
            tf!(Key::UtilSpawn, program = cmd.get_program().display()),
        )
        .detail(e.to_string())
    })?;
    std::process::exit(status.code().unwrap_or(1));
}

/// Placeholder until each command is implemented in its milestone
/// (docs/ARCHITECTURE.md section 10).
pub fn todo_cmd(bin: &str, name: &str) -> i32 {
    let err = Error::new(Code::Store, tf!(Key::UtilTodo, bin = bin, name = name))
        .detail(crate::intl::t(Key::UtilTodoDetail))
        .help(crate::intl::t(Key::UtilTodoHelp1))
        .help(crate::intl::t(Key::UtilTodoHelp2));
    eprintln!("{err}");
    1
}
