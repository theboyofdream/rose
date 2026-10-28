//! Runtime model: the JS runtimes rose manages and their tool sets.
//!
//! The shim set is a fixed, known list (docs/ARCHITECTURE.md 5.1). Each
//! runtime owns ONE tool table (`Tool`: name + layout); `tools`,
//! `primary_tool`, and `tool_path` all derive from it, so a tool cannot be
//! listed without also defining where it lives inside a version dir.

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

/// How a tool is laid out inside `versions/<runtime>/<version>/`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum ToolLayout {
    /// Binary at the version root (bun, deno).
    VersionRoot,
    /// Node's own binary: `node.exe` on Windows, `bin/node` elsewhere.
    NodeBinary,
    /// Node's launcher scripts (npm/npx): `<tool>.cmd` on Windows,
    /// `bin/<tool>` elsewhere.
    NodeScript,
    /// bunx: use a real bunx binary when shipped, else the bun binary
    /// (bun dispatches on argv[0]).
    Bunx,
}

/// One shim-able tool: its name plus how to find it in a version dir.
#[derive(Debug, Clone, Copy)]
struct Tool {
    name: &'static str,
    layout: ToolLayout,
}

// The first entry of each table is the runtime's primary tool (`rose run`).
const NODE_TOOLS: &[Tool] = &[
    Tool { name: "node", layout: ToolLayout::NodeBinary },
    Tool { name: "npm", layout: ToolLayout::NodeScript },
    Tool { name: "npx", layout: ToolLayout::NodeScript },
];

const BUN_TOOLS: &[Tool] = &[
    Tool { name: "bun", layout: ToolLayout::VersionRoot },
    Tool { name: "bunx", layout: ToolLayout::Bunx },
];

const DENO_TOOLS: &[Tool] = &[Tool { name: "deno", layout: ToolLayout::VersionRoot }];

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

    /// The binary a `rose run <rt>` invocation executes (first table entry).
    pub fn primary_tool(self) -> &'static str {
        self.tool_table()
            .first()
            .map(|t| t.name)
            .expect("every runtime has at least one tool")
    }

    /// The fixed shim set for this runtime, in primary-first order.
    pub fn tools(self) -> impl Iterator<Item = &'static str> {
        self.tool_table().iter().map(|t| t.name)
    }

    /// The single source of truth for tool names and layouts.
    fn tool_table(self) -> &'static [Tool] {
        match self {
            Runtime::Node => NODE_TOOLS,
            Runtime::Bun => BUN_TOOLS,
            Runtime::Deno => DENO_TOOLS,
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

    /// Path of `tool` inside an installed version. Layout comes from the
    /// runtime's tool table; unknown tools fall back to the version root.
    pub fn tool_path(self, version: &str, tool: &str) -> PathBuf {
        let vdir = self.version_dir(version);
        let exe = platforms::exe_suffix();
        let spec = self.tool_table().iter().find(|t| t.name == tool);
        match spec.map(|t| (t.name, t.layout)) {
            Some((name, ToolLayout::NodeBinary)) => {
                if cfg!(windows) {
                    vdir.join(format!("{name}{exe}"))
                } else {
                    vdir.join("bin").join(name)
                }
            }
            Some((name, ToolLayout::NodeScript)) => {
                if cfg!(windows) {
                    vdir.join(format!("{name}{}", platforms::node_script_suffix()))
                } else {
                    vdir.join("bin").join(name)
                }
            }
            // bun's zips ship no separate bunx binary - `bunx` is the bun
            // binary dispatching on argv[0]; fall back to it.
            Some((name, ToolLayout::Bunx)) => {
                let direct = vdir.join(format!("{name}{exe}"));
                if direct.exists() {
                    direct
                } else {
                    vdir.join(format!("{}{exe}", self.primary_tool()))
                }
            }
            Some((name, ToolLayout::VersionRoot)) => vdir.join(format!("{name}{exe}")),
            None => vdir.join(format!("{tool}{exe}")),
        }
    }

    /// The executable `rose run <target>` spawns.
    pub fn primary_tool_path(self, version: &str) -> PathBuf {
        self.tool_path(version, self.primary_tool())
    }

    /// Dirs to prepend to PATH so children resolve this version's tools.
    /// Node keeps its tools in `bin/` on Unix; bun/deno live at the root.
    pub fn version_path_dirs(self, version: &str) -> Vec<PathBuf> {
        let d = self.version_dir(version);
        let has_bin_dir = self
            .tool_table()
            .iter()
            .any(|t| matches!(t.layout, ToolLayout::NodeBinary | ToolLayout::NodeScript));
        if !cfg!(windows) && has_bin_dir {
            vec![d.join("bin")]
        } else {
            vec![d]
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
        let mut all: Vec<&str> = Runtime::ALL.iter().flat_map(|r| r.tools()).collect();
        let before = all.len();
        all.sort_unstable();
        all.dedup();
        assert_eq!(all.len(), before, "a tool is listed by two runtimes");
        for rt in Runtime::ALL {
            assert!(
                rt.tools().any(|t| t == rt.primary_tool()),
                "{} is missing its own primary tool",
                rt.as_str()
            );
        }
    }

    #[test]
    fn tools_owned_by_exactly_one_runtime() {
        // iterate the full tool set derived from the model - no hardcoded list
        for tool in Runtime::ALL.iter().flat_map(|rt| rt.tools()) {
            let owners: Vec<Runtime> = Runtime::ALL
                .into_iter()
                .filter(|rt| rt.tools().any(|t| t == tool))
                .collect();
            assert_eq!(owners.len(), 1, "{tool} must belong to exactly one runtime");
        }
    }

    #[test]
    fn primary_tool_is_the_first_table_entry() {
        for rt in Runtime::ALL {
            assert_eq!(rt.tools().next(), Some(rt.primary_tool()), "{}", rt.as_str());
        }
    }

    #[test]
    fn tool_paths_follow_their_layout() {
        let version = "__rose_test_do_not_create__";
        for rt in Runtime::ALL {
            let vdir = rt.version_dir(version);
            for spec in rt.tool_table() {
                let rel = rt
                    .tool_path(version, spec.name)
                    .strip_prefix(&vdir)
                    .expect("tool path is inside the version dir")
                    .to_path_buf();
                let exe = platforms::exe_suffix();
                let want = match spec.layout {
                    ToolLayout::VersionRoot => PathBuf::from(format!("{}{exe}", spec.name)),
                    ToolLayout::NodeBinary => {
                        if cfg!(windows) {
                            PathBuf::from(format!("{}{exe}", spec.name))
                        } else {
                            PathBuf::from("bin").join(spec.name)
                        }
                    }
                    ToolLayout::NodeScript => {
                        if cfg!(windows) {
                            PathBuf::from(format!(
                                "{}{}",
                                spec.name,
                                platforms::node_script_suffix()
                            ))
                        } else {
                            PathBuf::from("bin").join(spec.name)
                        }
                    }
                    // no bunx binary exists at this fake version, so bunx
                    // falls back to the runtime's primary tool
                    ToolLayout::Bunx => PathBuf::from(format!("{}{exe}", rt.primary_tool())),
                };
                assert_eq!(rel, want, "{} {}", rt.as_str(), spec.name);
            }
        }
    }

    #[test]
    fn which_help_lists_every_managed_tool() {
        // intl help is static text, so guard it against tool-table drift
        let help = crate::intl::t(crate::intl::Key::ArgWhichTool);
        for tool in Runtime::ALL.iter().flat_map(|rt| rt.tools()) {
            assert!(help.contains(tool), "`{tool}` is missing from ArgWhichTool help");
        }
    }

    #[test]
    fn path_dirs_follow_the_bin_layout() {
        let version = "__rose_test_do_not_create__";
        for rt in Runtime::ALL {
            let has_bin_dir = rt
                .tool_table()
                .iter()
                .any(|t| matches!(t.layout, ToolLayout::NodeBinary | ToolLayout::NodeScript));
            let want = if !cfg!(windows) && has_bin_dir {
                rt.version_dir(version).join("bin")
            } else {
                rt.version_dir(version)
            };
            assert_eq!(rt.version_path_dirs(version), vec![want], "{}", rt.as_str());
        }
    }
}
