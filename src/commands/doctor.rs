//! `rose doctor` - environment diagnostics (PATH order, shim integrity,
//! corepack conflicts). Ships in M1/M4 (docs/ARCHITECTURE.md section 10).

use super::util;

pub(crate) fn run(bin: &str) -> i32 {
    util::todo_cmd(bin, "doctor")
}
