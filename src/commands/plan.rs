//! `rose --dry-run` rendering (docs/USAGE.md "Dry run").
//!
//! Commands resolve targets and compute what they WOULD do, read-only, then
//! print it here. This module owns the banner, size formatting, and the two
//! shared failures: a dry run needs an explicit target, and `run`/`exec`
//! cannot be previewed.

use std::path::Path;

use crate::common::errors::{Code, Error};
use crate::intl::{t, Key};
use crate::tf;

/// Prints the plan banner once, before the first planned action.
pub(crate) fn header() {
    println!("{}", t(Key::PlanHeader));
}

/// Pickers confirm a real action, so a dry run needs the target spelled out.
pub(crate) fn needs_target(action: &str) -> Error {
    Error::new(Code::InvalidSpec, tf!(Key::PlanNeedsTarget, action = action))
        .help(tf!(Key::PlanNeedsTargetHelp, action = action))
}

/// `--dry-run` on a command with no meaningful preview: exit 2, like clap.
pub(crate) fn unsupported(cmd: &str) -> i32 {
    let err = Error::new(Code::Unsupported, tf!(Key::PlanUnsupported, cmd = cmd))
        .help(t(Key::PlanUnsupportedHelp1))
        .help(t(Key::PlanUnsupportedHelp2));
    eprintln!("{err}");
    2
}

/// Human size for plan lines (`512 B`, `74.1 MiB`).
pub(crate) fn size(bytes: u64) -> String {
    const UNITS: [&str; 4] = ["B", "KiB", "MiB", "GiB"];
    let mut value = bytes as f64;
    let mut unit = 0usize;
    while value >= 1024.0 && unit + 1 < UNITS.len() {
        value /= 1024.0;
        unit += 1;
    }
    if unit == 0 {
        format!("{bytes} B")
    } else {
        format!("{value:.1} {}", UNITS[unit])
    }
}

/// Recursive `(files, bytes)` under `path`; a missing path is `(0, 0)`.
pub(crate) fn usage(path: &Path) -> (usize, u64) {
    let Ok(meta) = std::fs::symlink_metadata(path) else {
        return (0, 0);
    };
    if meta.is_file() {
        return (1, meta.len());
    }
    let mut files = 0usize;
    let mut bytes = 0u64;
    if let Ok(entries) = std::fs::read_dir(path) {
        for entry in entries.flatten() {
            let (n, b) = usage(&entry.path());
            files += n;
            bytes += b;
        }
    }
    (files, bytes)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_sizes_in_iec_units() {
        assert_eq!(size(0), "0 B");
        assert_eq!(size(512), "512 B");
        assert_eq!(size(1024), "1.0 KiB");
        assert_eq!(size(1536), "1.5 KiB");
        assert_eq!(size(74 * 1024 * 1024), "74.0 MiB");
    }

    #[test]
    fn usage_walks_files_recursively() {
        let dir = std::env::temp_dir().join(format!("rose-plan-{}", std::process::id()));
        std::fs::create_dir_all(dir.join("nested")).unwrap();
        std::fs::write(dir.join("a"), b"abc").unwrap();
        std::fs::write(dir.join("nested").join("b"), b"12345").unwrap();

        assert_eq!(usage(&dir), (2, 8));
        assert_eq!(usage(&dir.join("missing")), (0, 0));

        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn unsupported_uses_its_own_error_id() {
        let err = Error::new(Code::Unsupported, "x");
        assert_eq!(err.id(), "ROSE-E2002");
    }
}
