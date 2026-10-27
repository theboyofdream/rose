//! rose CLI — nvm-flavored command surface over the rose core.
//!
//! The binary answers to both `rose` and `nvm` (docs/ARCHITECTURE.md §5.1):
//! the alias is just another name for this same binary, so argv[0] only
//! decides how we print our own name in messages. Command parsing is identical.

use clap::{Parser, Subcommand};

mod errors;
use errors::{Code, Error};

/// Which name the user invoked us by (`rose` or `nvm`).
fn invoked_as() -> &'static str {
    std::env::args()
        .next()
        .map(|a| {
            let base = std::path::Path::new(&a)
                .file_stem()
                .and_then(|s| s.to_str())
                .unwrap_or("rose");
            match base {
                "nvm" => "nvm",
                _ => "rose",
            }
        })
        .unwrap_or("rose")
}

#[derive(Parser)]
#[command(name = "rose", version, about = "JS runtime version manager (node/bun/deno) — volta-style auto-switching, nvm-style CLI")]
struct Cli {
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Install a runtime version (e.g. `rose install 20`, `rose install bun@1.2`)
    Install {
        /// Version spec; bare = node, `<runtime>@<spec>` = that runtime
        spec: Option<String>,
    },
    /// Switch the GLOBAL default version (nvm semantics)
    Use {
        /// Version spec, e.g. `20` or `bun@1.2`; interactive picker if omitted
        spec: Option<String>,
    },
    /// Synonym of `use` (explicit intent, scriptable)
    Default {
        spec: Option<String>,
        /// Skip confirmation prompts (non-interactive)
        #[arg(long)]
        yes: bool,
    },
    /// Write the version into the project's own config, with explicit consent
    Pin {
        /// Specs to pin, e.g. `node@20.11.1 pnpm@9`
        specs: Vec<String>,
        /// Force a destination file (e.g. `.nvmrc`)
        #[arg(long)]
        to: Option<String>,
        /// Skip the consent prompt (non-interactive; diff is still printed)
        #[arg(long)]
        yes: bool,
    },
    /// Remove what `rose pin` wrote
    Unpin {
        /// What to unpin: node | bun | deno | pnpm
        target: String,
    },
    /// Installed versions, grouped by runtime
    Ls,
    /// Versions available on the remote index
    LsRemote {
        /// Optional runtime-qualified spec filter
        spec: Option<String>,
    },
    /// What a shim would resolve to right now (all runtimes)
    Current,
    /// Absolute path that would be executed for a tool
    Which { tool: String },
    /// Run node of a given version ad hoc
    Run {
        spec: String,
        /// Arguments passed to node
        args: Vec<String>,
    },
    /// Run any command with that version's bin on PATH
    Exec {
        spec: String,
        /// Command and arguments (after `--`)
        #[arg(last = true)]
        cmd: Vec<String>,
    },
    /// Uninstall a version
    Uninstall { spec: String },
    /// Named aliases (nvm-style, e.g. `default -> 20`)
    Alias {
        /// Existing alias to inspect
        name: Option<String>,
        /// Version spec to point the alias at
        spec: Option<String>,
    },
    /// Delete a named alias
    Unalias { name: String },
    /// Download cache operations
    Cache {
        #[command(subcommand)]
        op: CacheOp,
    },
    /// Install/refresh shims + PATH (idempotent, prints diff)
    Setup {
        /// Proceed despite collisions (collision still reprinted via doctor)
        #[arg(long)]
        force: bool,
    },
    /// Environment diagnostics (PATH order, shim integrity, corepack conflicts)
    Doctor,
    /// Full-screen TUI dashboard (opt-in)
    Ui,
}

#[derive(Subcommand)]
enum CacheOp {
    /// Print the cache directory
    Dir,
    /// Remove downloaded archives / stale index
    Clean,
}

fn main() {
    let bin = invoked_as();
    let cli = Cli::parse();

    let code = match cli.command {
        Command::Install { .. } => todo_cmd(bin, "install"),
        Command::Use { .. } => todo_cmd(bin, "use"),
        Command::Default { .. } => todo_cmd(bin, "default"),
        Command::Pin { .. } => todo_cmd(bin, "pin"),
        Command::Unpin { .. } => todo_cmd(bin, "unpin"),
        Command::Ls => todo_cmd(bin, "ls"),
        Command::LsRemote { .. } => todo_cmd(bin, "ls-remote"),
        Command::Current => todo_cmd(bin, "current"),
        Command::Which { .. } => todo_cmd(bin, "which"),
        Command::Run { .. } => todo_cmd(bin, "run"),
        Command::Exec { .. } => todo_cmd(bin, "exec"),
        Command::Uninstall { .. } => todo_cmd(bin, "uninstall"),
        Command::Alias { .. } => todo_cmd(bin, "alias"),
        Command::Unalias { .. } => todo_cmd(bin, "unalias"),
        Command::Cache { op: CacheOp::Dir } => todo_cmd(bin, "cache dir"),
        Command::Cache { op: CacheOp::Clean } => todo_cmd(bin, "cache clean"),
        Command::Setup { .. } => todo_cmd(bin, "setup"),
        Command::Doctor => todo_cmd(bin, "doctor"),
        Command::Ui => todo_cmd(bin, "ui"),
    };

    std::process::exit(code);
}

/// Placeholder until each command is implemented in its milestone
/// (docs/ARCHITECTURE.md §10). Prints the failure in the §6.3 format so the
/// UX of "everything fails loudly with a fix" exists from day one.
fn todo_cmd(bin: &str, name: &str) -> i32 {
    let err = Error::new(
        Code::Store,
        format!("`{bin} {name}` is not implemented yet"),
    )
    .detail("this command ships in an upcoming milestone of the M0–M6 plan")
    .help("see docs/ARCHITECTURE.md §10 for the milestone map")
    .help("check `rose --help` for what exists today");
    eprintln!("{err}");
    1
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn help_parses_all_subcommands() {
        use clap::CommandFactory;
        let mut cmd = Cli::command();
        cmd.build();
        let names: Vec<&str> = cmd.get_subcommands().map(|c| c.get_name()).collect();
        for expected in [
            "install", "use", "default", "pin", "unpin", "ls", "ls-remote", "current",
            "which", "run", "exec", "uninstall", "alias", "unalias", "cache", "setup",
            "doctor", "ui",
        ] {
            assert!(names.contains(&expected), "missing subcommand: {expected}");
        }
    }
}
