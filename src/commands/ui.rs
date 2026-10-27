//! `rose ui` - full-screen TUI dashboard (opt-in).
//! Ships in M5 (docs/ARCHITECTURE.md section 10).

use super::util;

pub(crate) fn run(bin: &str) -> i32 {
    util::todo_cmd(bin, "ui")
}
