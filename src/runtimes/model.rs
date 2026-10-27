//! Runtime model: the JS runtimes rose manages and their tool sets.

use std::path::PathBuf;

use crate::common::paths;
use crate::platforms;

/// A runtime rose can install and dispatch.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Runtime {
    Node,
    Bun,
    Deno,
}

impl Default for Runtime {
    fn default() -> Self {
        Runtime::Node
    }
}

impl std::fmt::Display for Runtime {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(self.as_str())
    }
}

impl Runtime {
    pub const ALL: [Runtime; 3] = [Runtime::Node, Runtime::Bun, Runtime::Deno];

    pub fn as_str(self) -> &'static str {
        match self {
            Runtime::Node => "node",
            Runtime::Bun => "bun",
            Runtime::Deno => "deno",
        }
    }

    /// The binary a `rose run <rt>` invocation executes.
    pub fn primary_tool(self) -> &'static str {
        match self {
            Runtime::Node => "node",
            Runtime::Bun => "bun",
            Runtime::Deno => "deno",
        }
    }

    /// Companion tools shipped in the runtime's version dir (5.1 shim set).
    pub fn tools(self) -> &'static [&'static str] {
        match self {
            Runtime::Node => &["node", "npm", "npx"],
            Runtime::Bun => &["bun", "bunx"],
            Runtime::Deno => &["deno"],
        }
    }

    /// True when the runtime has Node-style LTS lines (`lts`, `lts/iron`).
    pub fn supports_lts(self) -> bool {
        matches!(self, Runtime::Node)
    }

    /// Directory holding every installed version of this runtime.
    pub fn versions_dir(self) -> PathBuf {
        paths::versions_dir(self.as_str())
    }

    /// Directory of one installed version.
    pub fn version_dir(self, version: &str) -> PathBuf {
        paths::version_dir(self.as_str(), version)
    }

    /// Per-runtime dist-index cache file.
    pub fn index_cache_path(self) -> PathBuf {
        paths::index_cache_path(self.as_str())
    }

    /// Path of `tool` inside an installed version. Node's npm/npx are scripts
    /// (`.cmd` on Windows, plain file under `bin/` on Unix); bun/deno ship
    /// binaries at the version root.
    pub fn tool_path(self, version: &str, tool: &str) -> PathBuf {
        let vdir = self.version_dir(version);
        match (self, tool) {
            (Runtime::Node, "node") if cfg!(windows) => vdir.join("node.exe"),
            (Runtime::Node, "node") => vdir.join("bin").join("node"),
            (Runtime::Node, _) if cfg!(windows) => {
                vdir.join(format!("{tool}{}", platforms::node_script_suffix()))
            }
            (Runtime::Node, _) => vdir.join("bin").join(tool),
            // bun's zips ship no separate bunx binary - `bunx` is the bun
            // binary dispatching on argv[0]; fall back to it.
            (Runtime::Bun, "bunx") => {
                let direct = vdir.join(format!("bunx{}", platforms::exe_suffix()));
                if direct.exists() {
                    direct
                } else {
                    vdir.join(format!("bun{}", platforms::exe_suffix()))
                }
            }
            (_, tool) => vdir.join(format!("{tool}{}", platforms::exe_suffix())),
        }
    }

    /// The executable `rose run <target>` spawns.
    pub fn primary_tool_path(self, version: &str) -> PathBuf {
        self.tool_path(version, self.primary_tool())
    }

    /// Dirs to prepend to PATH so children resolve this version's tools.
    pub fn version_path_dirs(self, version: &str) -> Vec<PathBuf> {
        let d = self.version_dir(version);
        match self {
            Runtime::Node if !cfg!(windows) => vec![d.join("bin")],
            _ => vec![d],
        }
    }

    pub fn parse(s: &str) -> Option<Runtime> {
        let t = s.trim().to_ascii_lowercase();
        Runtime::ALL.into_iter().find(|r| r.as_str() == t)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_runtime_names() {
        assert_eq!(Runtime::parse("node"), Some(Runtime::Node));
        assert_eq!(Runtime::parse("BUN"), Some(Runtime::Bun));
        assert_eq!(Runtime::parse("deno"), Some(Runtime::Deno));
        assert_eq!(Runtime::parse("pnpm"), None);
    }

    #[test]
    fn tool_sets_match_shim_set() {
        // the 5.1 safety property, derived from the model itself:
        // - every tool belongs to exactly one runtime (no overlap, no gaps)
        // - each runtime's own primary tool is in its set
        let mut all: Vec<&str> =
            Runtime::ALL.iter().flat_map(|r| r.tools().iter().copied()).collect();
        let before = all.len();
        all.sort_unstable();
        all.dedup();
        assert_eq!(all.len(), before, "a tool is listed by two runtimes");
        for rt in Runtime::ALL {
            assert!(
                rt.tools().contains(&rt.primary_tool()),
                "{} is missing its own primary tool",
                rt.as_str()
            );
        }
    }

    #[test]
    fn tools_owned_by_exactly_one_runtime() {
        // iterate the full tool set derived from the model - no hardcoded list
        for tool in Runtime::ALL.iter().flat_map(|rt| rt.tools().iter().copied()) {
            let owners: Vec<Runtime> = Runtime::ALL
                .into_iter()
                .filter(|rt| rt.tools().contains(&tool))
                .collect();
            assert_eq!(owners.len(), 1, "{tool} must belong to exactly one runtime");
        }
    }
}
