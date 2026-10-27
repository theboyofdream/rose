//! `rose pin` / `rose unpin` - write the version into the project's own
//! config (consent-gated). Ships in M3 (docs/ARCHITECTURE.md section 10).

use super::util;

pub(crate) fn run(bin: &str) -> i32 {
    util::todo_cmd(bin, "pin")
}

pub(crate) fn run_unpin(bin: &str) -> i32 {
    util::todo_cmd(bin, "unpin")
}
