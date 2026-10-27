//! Version spec parsing and resolution against a runtime's dist index.
//!
//! Target grammar (docs/ARCHITECTURE.md section 5.2): `<runtime>@<spec>` (`node@20`,
//! `bun@1.2`, `deno@2`) with bare specs implying node ("20", "lts/iron") and
//! bare runtimes implying latest ("bun", "deno"). Version spec forms: exact
//! ("v20.11.1", "20", "20.11"), lts identifiers ("lts/iron", "lts/*", "lts",
//! node only), "latest", "node". Semver ranges (">=18 <21") arrive with the
//! resolver in M1.

use serde::{Deserialize, Serialize};

use crate::common::errors::{Code, Error, Result};
use crate::intl::Key;
use crate::tf;

use super::Runtime;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TargetSpec {
    pub runtime: Runtime,
    pub spec: Spec,
    /// True when the user typed a bare runtime name ("bun") - install treats
    /// it as "latest from remote"; use prefers highest installed; run/exec
    /// fall back to the configured default, like the shims will.
    pub bare_runtime: bool,
}

/// Parses a command-line target: `node@20`, `bun@1.2`, `deno`, `20`, `lts/iron`.
pub fn parse_target(input: &str) -> Result<TargetSpec> {
    let t = input.trim();
    if let Some((rt_str, ver_str)) = t.split_once('@') {
        match rt_str.to_ascii_lowercase().as_str() {
            "pnpm" | "yarn" | "npm" | "corepack" => {
                return Err(Error::new(
                    Code::InvalidSpec,
                    tf!(Key::SpecPm, name = rt_str),
                )
                .detail(crate::intl::t(Key::SpecPmDetail))
                .help(crate::intl::t(Key::SpecPmHelp)));
            }
            other => {
                let rt = Runtime::parse(other).ok_or_else(|| {
                    Error::new(Code::InvalidSpec, tf!(Key::SpecUnknownRt, name = other))
                        .detail(crate::intl::t(Key::SpecUnknownRtDetail))
                })?;
                return Ok(TargetSpec { runtime: rt, spec: parse(ver_str)?, bare_runtime: false });
            }
        }
    }
    // bare runtime name -> latest of that runtime
    if let Some(rt) = Runtime::parse(t) {
        return Ok(TargetSpec { runtime: rt, spec: Spec::Latest, bare_runtime: true });
    }
    // otherwise: a node version spec
    Ok(TargetSpec { runtime: Runtime::Node, spec: parse(t)?, bare_runtime: false })
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Spec {
    /// Highest installed-or-available version with this major ("20")
    Major(u64),
    /// Highest with this major.minor ("20.11")
    Minor(u64, u64),
    /// Exact version ("20.11.1", "v20.11.1")
    Patch(String),
    /// A specific LTS line ("lts/iron")
    Lts(String),
    /// Newest LTS line ("lts", "lts/*")
    LtsLatest,
    /// Newest overall ("latest", "node")
    Latest,
}

#[derive(Debug, Deserialize, Serialize)]
pub struct IndexEntry {
    pub version: String,
    #[serde(default)]
    pub date: String,
    #[serde(default)]
    pub npm: String,
    /// `false` or the lts codename ("iron"); typed loosely on purpose.
    #[serde(default)]
    pub lts: Option<serde_json::Value>,
}

impl IndexEntry {
    /// Version without the leading `v` ("20.11.1").
    pub fn clean(&self) -> &str {
        self.version.trim_start_matches('v')
    }

    pub fn lts_name(&self) -> Option<&str> {
        self.lts.as_ref().and_then(|v| v.as_str())
    }

    pub fn is_lts(&self) -> bool {
        self.lts_name().is_some()
    }
}

/// (major, minor, patch) from "v20.11.1" / "20.11.1".
pub fn parse_version(v: &str) -> Option<(u64, u64, u64)> {
    let t = v.trim().trim_start_matches('v');
    let mut it = t.split('.');
    let major = it.next()?.parse().ok()?;
    let minor = it.next()?.parse().ok()?;
    let patch = it.next()?.parse().ok()?;
    if it.next().is_some() {
        return None;
    }
    Some((major, minor, patch))
}

pub fn parse(input: &str) -> Result<Spec> {
    let invalid = || {
        Err(Error::new(
            Code::InvalidSpec,
            tf!(Key::SpecInvalid, input = input),
        )
        .detail(crate::intl::t(Key::SpecInvalidDetail))
        .help(crate::intl::t(Key::SpecInvalidHelp)))
    };

    let t = input.trim();
    if t.is_empty() {
        return invalid();
    }
    match t.to_ascii_lowercase().as_str() {
        "latest" | "node" => return Ok(Spec::Latest),
        "lts" | "lts/*" | "*" => return Ok(Spec::LtsLatest),
        s if s.starts_with("lts/") => {
            let name = s.trim_start_matches("lts/").trim();
            if name.is_empty() || name.contains('/') {
                return invalid();
            }
            return Ok(Spec::Lts(name.to_string()));
        }
        _ => {}
    }

    let bare = t.trim_start_matches('v');
    let parts: Vec<&str> = bare.split('.').collect();
    match parts.as_slice() {
        [a] => a.parse::<u64>().map(Spec::Major).map_err(|_| ()),
        [a, b] => a
            .parse::<u64>()
            .ok()
            .zip(b.parse::<u64>().ok())
            .map(|(x, y)| Spec::Minor(x, y))
            .ok_or(()),
        [a, b, c] => match (a.parse::<u64>(), b.parse::<u64>(), c.parse::<u64>()) {
            (Ok(x), Ok(y), Ok(z)) => Ok(Spec::Patch(format!("{x}.{y}.{z}"))),
            _ => Err(()),
        },
        _ => Err(()),
    }
    .map_err(|_| ())
    .or_else(|_| invalid())
}

/// Resolves a spec against the node index (sorted newest-first as served by
/// nodejs.org, but we sort defensively anyway).
pub fn resolve(spec: &Spec, index: &[IndexEntry]) -> Option<String> {
    let mut entries: Vec<&IndexEntry> = index.iter().collect();
    entries.sort_by_key(|e| parse_version(&e.version).unwrap_or((0, 0, 0)));
    entries.reverse(); // newest first

    let found = match spec {
        Spec::Latest => entries.first().map(|e| e.clean().to_string()),
        Spec::LtsLatest => entries.iter().find(|e| e.is_lts()).map(|e| e.clean().to_string()),
        Spec::Lts(name) => entries
            .iter()
            .find(|e| e.lts_name().map(|n| n.eq_ignore_ascii_case(name)).unwrap_or(false))
            .map(|e| e.clean().to_string()),
        Spec::Major(m) => entries
            .iter()
            .find(|e| parse_version(&e.version).map(|v| v.0 == *m).unwrap_or(false))
            .map(|e| e.clean().to_string()),
        Spec::Minor(m, n) => entries
            .iter()
            .find(|e| {
                parse_version(&e.version)
                    .map(|v| v.0 == *m && v.1 == *n)
                    .unwrap_or(false)
            })
            .map(|e| e.clean().to_string()),
        Spec::Patch(p) => entries
            .iter()
            .find(|e| parse_version(e.clean()) == parse_version(p))
            .map(|e| e.clean().to_string()),
    }?;
    Some(found)
}

/// Highest installed version matching `spec`. The index is used only to map a
/// version to its LTS line, because installed dirs carry no metadata.
/// `installed` is expected newest-first, as returned by `runtimes::installed`.
pub fn resolve_installed(
    spec: &Spec,
    installed: &[String],
    index: &[IndexEntry],
) -> Option<String> {
    let lts_of = |v: &str| {
        index
            .iter()
            .find(|e| e.clean() == v)
            .and_then(|e| e.lts_name())
    };
    match spec {
        Spec::Latest => installed.first().cloned(),
        Spec::LtsLatest => installed.iter().find(|v| lts_of(v).is_some()).cloned(),
        Spec::Lts(name) => installed
            .iter()
            .find(|v| lts_of(v).map(|n| n.eq_ignore_ascii_case(name)).unwrap_or(false))
            .cloned(),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(v: &str, lts: Option<&str>) -> IndexEntry {
        IndexEntry {
            version: v.to_string(),
            date: String::new(),
            npm: "10.0.0".to_string(),
            lts: lts.map(serde_json::Value::from),
        }
    }

    fn index() -> Vec<IndexEntry> {
        // intentionally unsorted, like a hand-built fixture
        vec![
            entry("v18.20.4", Some("hydrogen")),
            entry("v22.14.0", Some("jod")),
            entry("v23.9.0", None),
            entry("v20.19.0", Some("iron")),
            entry("v20.11.1", Some("iron")),
            entry("v22.20.0", Some("jod")),
            entry("v24.0.0", None),
        ]
    }

    #[test]
    fn parses_all_spec_forms() {
        assert_eq!(parse("20").unwrap(), Spec::Major(20));
        assert_eq!(parse("20.11").unwrap(), Spec::Minor(20, 11));
        assert_eq!(parse("v20.11.1").unwrap(), Spec::Patch("20.11.1".into()));
        assert_eq!(parse("LTS/IRON").unwrap(), Spec::Lts("iron".into()));
        assert_eq!(parse("lts/*").unwrap(), Spec::LtsLatest);
        assert_eq!(parse("latest").unwrap(), Spec::Latest);
        assert_eq!(parse("node").unwrap(), Spec::Latest);
        assert!(parse("banana").is_err());
        assert!(parse("").is_err());
        assert!(parse("20.x").is_err());
    }

    #[test]
    fn resolves_major_minor_patch_lts() {
        let idx = index();
        assert_eq!(resolve(&Spec::Major(20), &idx).as_deref(), Some("20.19.0"));
        assert_eq!(resolve(&Spec::Minor(20, 11), &idx).as_deref(), Some("20.11.1"));
        assert_eq!(resolve(&Spec::Patch("v20.11.1".to_string()), &idx).as_deref(), Some("20.11.1"));
        assert_eq!(resolve(&Spec::LtsLatest, &idx).as_deref(), Some("22.20.0"));
        assert_eq!(resolve(&Spec::Lts("iron".to_string()), &idx).as_deref(), Some("20.19.0"));
        assert_eq!(resolve(&Spec::Lts("IRON".to_string()), &idx).as_deref(), Some("20.19.0"));
        assert_eq!(resolve(&Spec::Latest, &idx).as_deref(), Some("24.0.0"));
        assert_eq!(resolve(&Spec::Major(19), &idx), None);
    }

    #[test]
    fn resolve_installed_prefers_installed_lts_and_latest() {
        let idx = index();
        // newest-first, like runtimes::installed
        let installed = vec![
            "22.14.0".to_string(),
            "20.19.0".to_string(),
            "18.20.4".to_string(),
        ];
        assert_eq!(
            resolve_installed(&Spec::LtsLatest, &installed, &idx).as_deref(),
            Some("22.14.0")
        );
        assert_eq!(
            resolve_installed(&Spec::Lts("iron".into()), &installed, &idx).as_deref(),
            Some("20.19.0")
        );
        assert_eq!(
            resolve_installed(&Spec::Latest, &installed, &idx).as_deref(),
            Some("22.14.0")
        );
        // no installed LTS member -> None (caller falls back to the index hint)
        let no_lts = vec!["16.0.0".to_string()];
        assert_eq!(resolve_installed(&Spec::LtsLatest, &no_lts, &idx), None);
        assert_eq!(resolve_installed(&Spec::Lts("iron".into()), &no_lts, &idx), None);
        assert_eq!(resolve_installed(&Spec::Latest, &[], &idx), None);
        // major/minor stay on the caller's installed scan
        assert_eq!(resolve_installed(&Spec::Major(20), &installed, &idx), None);
    }

    #[test]
    fn version_tuple_parsing() {
        assert_eq!(parse_version("v20.11.1"), Some((20, 11, 1)));
        assert_eq!(parse_version("20.11.1"), Some((20, 11, 1)));
        assert_eq!(parse_version("20.11"), None);
    }

    #[test]
    fn parses_runtime_qualified_targets() {
        let t = parse_target("node@20").unwrap();
        assert_eq!(t.runtime, Runtime::Node);
        assert_eq!(t.spec, Spec::Major(20));

        let t = parse_target("bun@1.2").unwrap();
        assert_eq!(t.runtime, Runtime::Bun);
        assert_eq!(t.spec, Spec::Minor(1, 2));

        let t = parse_target("deno").unwrap();
        assert_eq!(t.runtime, Runtime::Deno);
        assert_eq!(t.spec, Spec::Latest);

        let t = parse_target("BUN@latest").unwrap();
        assert_eq!(t.runtime, Runtime::Bun);
        assert_eq!(t.spec, Spec::Latest);

        // bare version spec implies node
        assert_eq!(parse_target("20").unwrap().runtime, Runtime::Node);
        assert_eq!(parse_target("lts/iron").unwrap().runtime, Runtime::Node);
        assert_eq!(parse_target("v20.11.1").unwrap().spec, Spec::Patch("20.11.1".into()));
    }

    #[test]
    fn package_managers_are_not_runtimes() {
        let err = parse_target("pnpm@9").expect_err("pnpm must be rejected");
        assert_eq!(err.id(), "ROSE-E2000");
        assert!(parse_target("yarn@1").is_err());
        assert!(parse_target("npm@9").is_err());
    }

    #[test]
    fn unknown_runtimes_fail_loud() {
        let err = parse_target("python@3").expect_err("unknown runtime");
        assert_eq!(err.id(), "ROSE-E2000");
    }

    #[test]
    fn bare_runtime_flag_drives_command_semantics() {
        // install: latest from remote | use: highest installed | run: default
        assert!(parse_target("bun").unwrap().bare_runtime);
        assert!(parse_target("deno").unwrap().bare_runtime);
        // qualified or bare version specs are never "bare runtime"
        assert!(!parse_target("bun@1.2").unwrap().bare_runtime);
        assert!(!parse_target("bun@latest").unwrap().bare_runtime);
        assert!(!parse_target("20").unwrap().bare_runtime);
        // bare node behaves like bare bun/deno (latest for install, etc.)
        assert!(parse_target("node").unwrap().bare_runtime);
    }
}
