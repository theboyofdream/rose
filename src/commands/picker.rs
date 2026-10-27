//! Interactive target selection for bare `rose install` / `rose use`.
//!
//! v0 keeps this dependency-free line-based UX (runtime menu -> version filter
//! -> confirm). The ratatui picker (ARCHITECTURE section 6.4) replaces it in M5
//! with the same outcome: a TargetSpec fed into the same command path.
//!
//! Non-TTY environments (pipes, CI) never reach the prompts - they get a
//! section 6.3 usage error instead (tested in trap #13).

use std::io::{IsTerminal, Write};

use crate::common::config;
use crate::common::errors::{Code, Error, Result};
use crate::intl::Key;
use crate::runtimes::{self, spec, Runtime};
use crate::tf;

pub fn usage_error(action: &str) -> Error {
    Error::new(Code::InvalidSpec, tf!(Key::PickNeedsSpec, action = action))
        .detail(crate::intl::t(Key::PickNeedsTty))
        .help(tf!(Key::PickPassTarget, action = action))
        .help(tf!(Key::PickBare, action = action))
}

/// Full flow: runtime menu, then version filter + confirm.
pub fn pick_target(action: &str) -> Result<crate::runtimes::spec::TargetSpec> {
    if !std::io::stdin().is_terminal() {
        return Err(usage_error(action));
    }
    let runtime = pick_runtime()?;
    let spec = pick_version(runtime)?;
    Ok(spec::TargetSpec { runtime, spec, bare_runtime: false })
}

/// Installed-only flow for `rose uninstall`: runtime menu, then a numbered
/// list of installed versions (no remote index). Returns an exact version.
pub fn pick_installed_target(action: &str) -> Result<crate::runtimes::spec::TargetSpec> {
    if !std::io::stdin().is_terminal() {
        return Err(usage_error(action));
    }
    if !any_installed()? {
        return Err(Error::new(Code::NotInstalled, crate::intl::t(Key::PickNothingInstalled))
            .help(crate::intl::t(Key::PickNothingInstalledHelp)));
    }
    let runtime = pick_installed_runtime()?;
    let version = pick_installed_version(runtime, action)?;
    Ok(spec::TargetSpec {
        runtime,
        spec: spec::Spec::Patch(version),
        bare_runtime: false,
    })
}

fn any_installed() -> Result<bool> {
    for rt in Runtime::ALL {
        if !runtimes::installed(rt)?.is_empty() {
            return Ok(true);
        }
    }
    Ok(false)
}

fn read_line(prompt: &str) -> Result<String> {
    print!("{prompt}");
    std::io::stdout().flush().ok();
    let mut buf = String::new();
    std::io::stdin().read_line(&mut buf).map_err(|e| {
        Error::new(Code::Store, crate::intl::t(Key::PickStdin)).detail(e.to_string())
    })?;
    Ok(buf.trim().to_string())
}

fn pick_runtime() -> Result<Runtime> {
    let cfg = config::Config::load();
    loop {
        println!("{}", crate::intl::t(Key::PickSelectRuntime));
        for (i, rt) in Runtime::ALL.iter().enumerate() {
            let installed = runtimes::installed(*rt).unwrap_or_default();
            let info = match (installed.first(), cfg.default_version(rt.as_str())) {
                (Some(v), Some(d)) if v == d => tf!(
                    Key::PickInstalledDefault,
                    count = installed.len(),
                    version = d
                ),
                (Some(v), _) => tf!(
                    Key::PickInstalledNewest,
                    count = installed.len(),
                    version = v
                ),
                (None, _) => crate::intl::t(Key::PickNotInstalled).to_string(),
            };
            println!("  [{}] {:<5} {info}", i + 1, rt.as_str());
        }
        let ans = read_line(&tf!(
            Key::PickRuntimePrompt,
            max = Runtime::ALL.len(),
            default = Runtime::default().as_str()
        ))?;
        let rt = parse_choice(&ans);
        match rt {
            Some(rt) => return Ok(rt),
            None => {
                let names: Vec<&str> = Runtime::ALL.iter().map(|r| r.as_str()).collect();
                println!(
                    "{}",
                    tf!(Key::PickRuntimeBad, max = Runtime::ALL.len(), names = names.join(", "))
                );
            }
        }
    }
}

/// Maps a menu answer to a runtime: blank = default, `1..=N` = index into
/// `Runtime::ALL`, otherwise a runtime name.
fn parse_choice(ans: &str) -> Option<Runtime> {
    if ans.is_empty() {
        return Some(Runtime::default());
    }
    if let Ok(n) = ans.parse::<usize>() {
        return n.checked_sub(1).and_then(|i| Runtime::ALL.get(i)).copied();
    }
    Runtime::parse(ans)
}

/// Reuses the runtime menu, but a runtime with nothing installed loops back
/// instead of moving on to an empty version list.
fn pick_installed_runtime() -> Result<Runtime> {
    loop {
        let rt = pick_runtime()?;
        if !runtimes::installed(rt)?.is_empty() {
            return Ok(rt);
        }
        println!("{}", tf!(Key::SelNoneInstalled, rt = rt.as_str()));
    }
}

/// Numbered installed-version list; blank picks the newest.
fn pick_installed_version(rt: Runtime, action: &str) -> Result<String> {
    let installed = runtimes::installed(rt)?;
    let cfg = config::Config::load();
    let default = cfg.default_version(rt.as_str());
    println!(
        "{}",
        tf!(Key::PickInstalledTitle, rt = rt.as_str(), action = action)
    );
    for (i, v) in installed.iter().enumerate() {
        let mark = if default.map(String::as_str) == Some(v.as_str()) {
            " *"
        } else {
            ""
        };
        println!("  [{}] v{v}{mark}", i + 1);
    }
    let fallback = installed[0].clone();
    loop {
        let ans = read_line(&tf!(
            Key::PickInstalledPrompt,
            max = installed.len(),
            default = fallback
        ))?;
        match parse_version_choice(&ans, &installed) {
            Some(v) => return Ok(v),
            None => println!(
                "{}",
                tf!(
                    Key::PickInstalledBad,
                    max = installed.len(),
                    versions = installed.join(", ")
                )
            ),
        }
    }
}

/// Maps a picker answer to an installed version: blank = newest (first),
/// `1..=N` = menu index, otherwise an exact version (leading `v` optional).
fn parse_version_choice(ans: &str, installed: &[String]) -> Option<String> {
    let ans = ans.trim();
    if ans.is_empty() {
        return installed.first().cloned();
    }
    if let Ok(n) = ans.parse::<usize>() {
        if let Some(v) = n.checked_sub(1).and_then(|i| installed.get(i)) {
            return Some(v.clone());
        }
    }
    let t = ans.trim_start_matches('v');
    installed.iter().find(|v| v.as_str() == t).cloned()
}

fn pick_version(rt: Runtime) -> Result<spec::Spec> {
    loop {
        let filter = read_line(&tf!(Key::PickVersionPrompt, rt = rt.as_str()))?;
        let spec = if filter.is_empty() {
            spec::Spec::Latest
        } else {
            match spec::parse(&filter) {
                Ok(s) => s,
                Err(_) => {
                    println!("{}", tf!(Key::PickVersionBad, filter = filter));
                    continue;
                }
            }
        };
        let index = runtimes::fetch_index(rt)?;
        match spec::resolve(&spec, &index) {
            Some(v) => {
                let lts = index
                    .iter()
                    .find(|e| e.clean() == v)
                    .and_then(|e| e.lts_name())
                    .map(|n| tf!(Key::RemoteLts, name = n))
                    .unwrap_or_default();
                let ans = read_line(&tf!(
                    Key::PickConfirm,
                    rt = rt.as_str(),
                    version = v,
                    lts = lts
                ))?;
                if ans.is_empty() || ans.eq_ignore_ascii_case("y") || ans.eq_ignore_ascii_case("yes") {
                    return Ok(spec);
                }
                println!("{}", crate::intl::t(Key::PickCancelled));
            }
            None => {
                println!("{}", tf!(Key::PickNoMatch, rt = rt.as_str(), filter = filter));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn runtime_choice_is_index_based() {
        assert_eq!(parse_choice(""), Some(Runtime::default()));
        assert_eq!(parse_choice("1"), Some(Runtime::ALL[0]));
        assert_eq!(parse_choice("3"), Some(Runtime::ALL[2]));
        assert_eq!(parse_choice("0"), None);
        assert_eq!(parse_choice("99"), None);
        assert_eq!(parse_choice("bun"), Some(Runtime::Bun));
        assert_eq!(parse_choice("BUN"), Some(Runtime::Bun));
        assert_eq!(parse_choice("nope"), None);
    }

    #[test]
    fn version_choice_is_index_or_exact() {
        let installed = vec!["20.20.2".to_string(), "20.20.1".to_string()];
        assert_eq!(parse_version_choice("", &installed).as_deref(), Some("20.20.2"));
        assert_eq!(parse_version_choice("2", &installed).as_deref(), Some("20.20.1"));
        assert_eq!(parse_version_choice("20.20.1", &installed).as_deref(), Some("20.20.1"));
        assert_eq!(parse_version_choice("v20.20.1", &installed).as_deref(), Some("20.20.1"));
        assert_eq!(parse_version_choice("0", &installed), None);
        assert_eq!(parse_version_choice("9", &installed), None);
        assert_eq!(parse_version_choice("20", &installed), None);
    }
}
