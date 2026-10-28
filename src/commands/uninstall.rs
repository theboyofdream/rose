//! `rose uninstall` - remove installed versions (`rose uninstall node@20
//! bun@1.2`) or rose itself (`rose uninstall self`).
//!
//! Targets are attempted in order; a failure does not stop the rest, and the
//! exit code is 1 when any target failed. With `--dry-run` each target is
//! resolved and described instead of removed.
//!
//! `self` is special: it must be the only target, removes the whole ROSE_HOME
//! (installed versions, cache, tmp, config, shims), and asks for confirmation
//! unless `--yes` is passed. On Windows the running binary cannot be deleted in
//! place, so everything else is removed now and a detached `cmd` removes the
//! rest after this process exits.

use std::io::{IsTerminal, Write};
use std::path::{Path, PathBuf};
use std::time::Duration;

use super::picker;
use super::plan;
use super::util::Batch;
use crate::common::config;
use crate::common::errors::{Code, Error, Result};
use crate::common::paths;
use crate::intl::{t, Key};
use crate::runtimes::selection::{resolve_prefer_installed, resolve_prefer_installed_read_only};
use crate::runtimes::{self, spec, Runtime};
use crate::tf;

pub(crate) fn run(targets: Vec<String>, yes: bool, dry_run: bool) -> Result<Batch> {
    if targets.iter().any(|target| is_self(target)) {
        if targets.len() != 1 {
            return Err(Error::new(Code::InvalidSpec, t(Key::SelfOnly))
                .help(t(Key::SelfOnlyHelp)));
        }
        run_self(yes, dry_run)?;
        return Ok(Batch { total: 1, failed: 0 });
    }
    if targets.is_empty() {
        if dry_run {
            return Err(plan::needs_target("uninstall"));
        }
        let parsed = picker::pick_installed_target("uninstall")?;
        let version = resolve_prefer_installed(&parsed)?;
        runtimes::uninstall(parsed.runtime, &version)?;
        return Ok(Batch { total: 1, failed: 0 });
    }
    if dry_run {
        plan::header();
    }
    let mut failed = 0;
    for target in &targets {
        let outcome = spec::parse_target(target).and_then(|parsed| {
            let version = if dry_run {
                resolve_prefer_installed_read_only(&parsed)?
            } else {
                resolve_prefer_installed(&parsed)?
            };
            if dry_run {
                runtimes::ensure_installed(parsed.runtime, &version)?;
                print_uninstall(target, parsed.runtime, &version);
                Ok(())
            } else {
                runtimes::uninstall(parsed.runtime, &version).map(|_| ())
            }
        });
        if let Err(e) = outcome {
            eprintln!("{e}");
            failed += 1;
        }
    }
    Ok(Batch { total: targets.len(), failed })
}

fn print_uninstall(target: &str, rt: runtimes::Runtime, version: &str) {
    println!("{}", tf!(Key::PlanUninstall, target = target));
    println!("{}", tf!(Key::PlanVersion, version = version));
    println!(
        "{}",
        tf!(Key::PlanRemove, path = rt.version_dir(version).display())
    );
    if config::Config::load().default_version(rt.as_str()).map(String::as_str) == Some(version) {
        println!("{}", t(Key::PlanWarnDefault));
    }
}

/// `self` is a reserved uninstall target, never a runtime spec.
fn is_self(target: &str) -> bool {
    target.eq_ignore_ascii_case("self")
}

/// Removes rose: everything in ROSE_HOME, plus the running binary when it
/// lives there.
fn run_self(yes: bool, dry_run: bool) -> Result<()> {
    let home = paths::home();
    let exe = std::env::current_exe()
        .map_err(|e| Error::new(Code::Store, t(Key::SelfExeMissing)).detail(e.to_string()))?;
    check_home(&home)?;
    let exe_in_home = is_inside(&exe, &home);
    let count = installed_count()?;

    if dry_run {
        plan::header();
        println!("{}", tf!(Key::PlanUninstall, target = "self"));
        let (files, bytes) = plan::usage(&home);
        if files == 0 {
            println!("{}", tf!(Key::PlanRemoveEmpty, path = home.display()));
        } else {
            println!(
                "{}",
                tf!(
                    Key::PlanRemoveDir,
                    path = home.display(),
                    count = files,
                    size = plan::size(bytes)
                )
            );
        }
        if !exe_in_home {
            println!("{}", tf!(Key::PlanSelfExe, path = exe.display()));
        }
        return Ok(());
    }

    if !home.exists() {
        println!("{}", t(Key::SelfNothing));
        if !exe_in_home {
            println!("{}", tf!(Key::SelfExeKept, exe = exe.display()));
        }
        return Ok(());
    }

    if exe_in_home {
        println!(
            "{}",
            tf!(Key::SelfWillRemoveExe, home = home.display(), count = count)
        );
    } else {
        println!(
            "{}",
            tf!(Key::SelfWillRemove, home = home.display(), count = count)
        );
    }
    if !confirm(yes)? {
        println!("{}", t(Key::PinNothing));
        return Ok(());
    }

    // On Windows the loaded binary cannot be removed while it runs: delete the
    // rest now and let a detached process remove the directory after exit.
    #[cfg(windows)]
    let deferred = exe_in_home;
    #[cfg(not(windows))]
    let deferred = false;

    if deferred {
        remove_children_except(&home, &exe)?;
        schedule_remove(&home)?;
        println!(
            "{}",
            tf!(Key::SelfRemovedScheduled, home = home.display())
        );
    } else {
        remove_path(&home)?;
        println!("{}", tf!(Key::SelfRemoved, home = home.display()));
    }
    if !exe_in_home {
        println!("{}", tf!(Key::SelfExeKept, exe = exe.display()));
    }
    Ok(())
}

fn installed_count() -> Result<usize> {
    let mut count = 0;
    for rt in Runtime::ALL {
        count += runtimes::installed(rt)?.len();
    }
    Ok(count)
}

/// Refuses to delete a path that is not rose-owned: a filesystem root, the
/// user's home, the current directory, or an ancestor of the current
/// directory.
fn check_home(home: &Path) -> Result<()> {
    let target = normalize(home);
    let refuse = || {
        Error::new(Code::Store, tf!(Key::SelfUnsafeHome, home = home.display()))
            .help(t(Key::SelfUnsafeHomeHelp))
    };
    if target.parent().is_none() {
        return Err(refuse());
    }
    if let Some(user_home) = dirs::home_dir() {
        if same_path(&target, &normalize(&user_home)) {
            return Err(refuse());
        }
    }
    if let Ok(cwd) = std::env::current_dir() {
        let cwd = normalize(&cwd);
        if same_path(&target, &cwd) || is_inside(&cwd, &target) {
            return Err(refuse());
        }
    }
    Ok(())
}

/// Canonical path when it exists, otherwise the path as given.
fn normalize(path: &Path) -> PathBuf {
    std::fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf())
}

/// Component-wise comparison; Windows paths compare case-insensitively.
fn same_path(a: &Path, b: &Path) -> bool {
    let a = components(a);
    let b = components(b);
    a == b
}

/// True when `path` is `root` or lives under it (whole components only, so
/// `~/.rose2` is not inside `~/.rose`).
fn is_inside(path: &Path, root: &Path) -> bool {
    let path = components(&normalize(path));
    let root = components(&normalize(root));
    root.len() <= path.len() && root.iter().zip(path.iter()).all(|(a, b)| a == b)
}

fn components(path: &Path) -> Vec<String> {
    path.components()
        .map(|c| {
            let part = c.as_os_str().to_string_lossy().into_owned();
            if cfg!(windows) {
                part.to_ascii_lowercase()
            } else {
                part
            }
        })
        .collect()
}

/// Deletes every top-level entry in `home` except the one containing `exe`.
fn remove_children_except(home: &Path, exe: &Path) -> Result<()> {
    let home_n = normalize(home);
    let exe_n = normalize(exe);
    let keep = exe_n
        .strip_prefix(&home_n)
        .ok()
        .and_then(|rel| rel.components().next())
        .map(|c| home_n.join(c.as_os_str()));
    let entries = std::fs::read_dir(home).map_err(|e| remove_failed(home, Some(e)))?;
    for entry in entries {
        let entry = entry.map_err(|e| remove_failed(home, Some(e)))?;
        let path = entry.path();
        if keep.as_deref().map(|k| same_path(&normalize(&path), k)) == Some(true) {
            continue;
        }
        remove_path(&path)?;
    }
    Ok(())
}

fn remove_path(path: &Path) -> Result<()> {
    let mut last: Option<std::io::Error> = None;
    for attempt in 0..3 {
        match remove_one(path) {
            Ok(()) => return Ok(()),
            Err(e) if attempt < 2 => {
                last = Some(e);
                std::thread::sleep(Duration::from_millis(400 * (attempt as u64 + 1)));
            }
            Err(e) => last = Some(e),
        }
    }
    Err(remove_failed(path, last))
}

fn remove_one(path: &Path) -> std::io::Result<()> {
    let meta = std::fs::symlink_metadata(path)?;
    if meta.is_dir() {
        std::fs::remove_dir_all(path)
    } else {
        std::fs::remove_file(path)
    }
}

fn remove_failed(path: &Path, err: Option<std::io::Error>) -> Error {
    Error::new(Code::StoreBusy, tf!(Key::SelfRemoveFail, path = path.display()))
        .detail(err.map(|e| e.to_string()).unwrap_or_default())
        .help(t(Key::SelfRemoveFailHelp1))
        .help(t(Key::SelfRemoveFailHelp2))
}

/// Deletes `home` after this process exits (the running exe is still loaded).
#[cfg(windows)]
fn schedule_remove(home: &Path) -> Result<()> {
    use std::os::windows::process::CommandExt;
    use std::process::{Command, Stdio};

    const DETACHED_PROCESS: u32 = 0x0000_0008;
    const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;

    // Give the process a moment to exit, then remove the tree, retrying while
    // the loader/antivirus releases the file. `raw_arg` keeps cmd's own quoting
    // intact (`args` would escape the nested quotes and break the command).
    let script = format!(
        "/C ping -n 3 127.0.0.1 >NUL & for /L %i in (1,1,5) do @(rmdir /S /Q \"{home}\" 2>NUL & ping -n 2 127.0.0.1 >NUL)",
        home = home.display()
    );
    Command::new("cmd")
        .raw_arg(script)
        .creation_flags(DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map(|_| ())
        .map_err(|e| remove_failed(home, Some(e)))
}

/// Unix can unlink a running executable, so no detached step is needed; the
/// `deferred` branch is Windows-only and never runs here.
#[cfg(not(windows))]
fn schedule_remove(home: &Path) -> Result<()> {
    remove_path(home)
}

fn confirm(yes: bool) -> Result<bool> {
    if yes {
        return Ok(true);
    }
    if !std::io::stdin().is_terminal() {
        return Err(Error::new(Code::Unsupported, t(Key::SelfNeedsYes))
            .help(t(Key::SelfNeedsYesHelp)));
    }
    print!("{}", t(Key::PinConfirm));
    std::io::stdout().flush().ok();
    let mut line = String::new();
    std::io::stdin()
        .read_line(&mut line)
        .map_err(|e| Error::new(Code::Store, t(Key::PickStdin)).detail(e.to_string()))?;
    let answer = line.trim();
    Ok(answer.eq_ignore_ascii_case("y") || answer.eq_ignore_ascii_case("yes"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn self_is_a_reserved_case_insensitive_target() {
        assert!(is_self("self"));
        assert!(is_self("SELF"));
        assert!(!is_self("node@20"));
    }

    #[test]
    fn self_must_be_the_only_target() {
        let err = run(vec!["self".into(), "node@20".into()], false, true).unwrap_err();
        assert_eq!(err.id(), "ROSE-E2000");
    }

    #[test]
    fn containment_uses_whole_components() {
        let base = std::env::temp_dir().join(format!("rose-self-{}", std::process::id()));
        let root = base.join(".rose");
        let sibling = base.join(".rose2");
        std::fs::create_dir_all(root.join("bin")).unwrap();
        std::fs::create_dir_all(&sibling).unwrap();
        std::fs::write(root.join("bin").join("rose.exe"), b"x").unwrap();
        std::fs::write(sibling.join("rose.exe"), b"x").unwrap();

        assert!(is_inside(&root.join("bin").join("rose.exe"), &root));
        assert!(is_inside(&root, &root));
        assert!(!is_inside(&sibling.join("rose.exe"), &root));
        assert!(check_home(&root).is_ok());

        std::fs::remove_dir_all(&base).ok();
    }

    #[test]
    fn check_home_refuses_a_root() {
        let root = if cfg!(windows) {
            PathBuf::from("C:\\")
        } else {
            PathBuf::from("/")
        };
        assert!(check_home(&root).is_err());
    }

    #[test]
    fn check_home_refuses_the_current_directory() {
        let cwd = std::env::current_dir().unwrap();
        assert!(check_home(&cwd).is_err());
    }

    #[test]
    fn remove_children_keeps_the_directory_holding_the_exe() {
        let base = std::env::temp_dir().join(format!("rose-self-keep-{}", std::process::id()));
        std::fs::create_dir_all(base.join("bin")).unwrap();
        std::fs::create_dir_all(base.join("versions").join("node")).unwrap();
        std::fs::write(base.join("bin").join("rose.exe"), b"x").unwrap();
        std::fs::write(base.join("config.toml"), b"x").unwrap();

        remove_children_except(&base, &base.join("bin").join("rose.exe")).unwrap();

        assert!(base.join("bin").join("rose.exe").exists());
        assert!(!base.join("versions").exists());
        assert!(!base.join("config.toml").exists());

        std::fs::remove_dir_all(&base).ok();
    }
}
