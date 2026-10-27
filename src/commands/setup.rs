//! `rose setup` - install/refresh shims + PATH (consent-gated).
//! Ships in M1 (docs/ARCHITECTURE.md section 10).

use super::util;

pub(crate) fn run(bin: &str) -> i32 {
    util::todo_cmd(bin, "setup")
}
