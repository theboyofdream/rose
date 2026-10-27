//! CLI schema (docs/src-layout.md): clap definitions only - no logic.
//! Handlers live in `commands/`; dispatch in `main.rs`.
//!
//! Help text comes from the intl catalog, so `rose --lang <tag> --help`
//! renders in that language. The `lang` field is pre-scanned in `main.rs`
//! before clap builds the help, then saved to `config.toml` after parsing.
//! The subcommand is optional so `rose --lang <tag>` on its own just saves.

use clap::{Parser, Subcommand};

use crate::intl::{t, Key};

#[derive(Parser)]
#[command(name = "rose", version, about = t(Key::CliAbout), arg_required_else_help = true)]
pub(crate) struct Cli {
    /// Interface language to save (e.g. `en-IN`).
    #[arg(long, global = true, value_name = "LOCALE", help = t(Key::CliLang))]
    pub(crate) lang: Option<String>,

    /// Print the plan without changing anything.
    #[arg(short = 'n', long, global = true, help = t(Key::CliDryRun))]
    pub(crate) dry_run: bool,

    #[command(subcommand)]
    pub(crate) command: Option<Command>,
}

#[derive(Subcommand)]
pub(crate) enum Command {
    #[command(about = t(Key::CmdInstall))]
    Install {
        #[arg(help = t(Key::ArgInstallSpec))]
        specs: Vec<String>,
    },
    #[command(about = t(Key::CmdUse))]
    Use {
        #[arg(help = t(Key::ArgUseSpec))]
        spec: Option<String>,
    },
    #[command(about = t(Key::CmdDefault))]
    Default {
        #[arg(help = t(Key::ArgDefaultSpec))]
        spec: Option<String>,
        #[arg(long, help = t(Key::ArgDefaultYes))]
        yes: bool,
    },
    #[command(about = t(Key::CmdPin))]
    Pin {
        #[arg(help = t(Key::ArgPinSpecs))]
        specs: Vec<String>,
        #[arg(long, help = t(Key::ArgPinTo))]
        to: Option<String>,
        #[arg(long, help = t(Key::ArgPinYes))]
        yes: bool,
    },
    #[command(about = t(Key::CmdUnpin))]
    Unpin {
        #[arg(help = t(Key::ArgUnpinTarget))]
        target: String,
    },
    #[command(about = t(Key::CmdLs))]
    Ls,
    #[command(about = t(Key::CmdLsRemote))]
    LsRemote {
        #[arg(help = t(Key::ArgLsRemoteSpec))]
        spec: Option<String>,
    },
    #[command(about = t(Key::CmdCurrent))]
    Current,
    #[command(about = t(Key::CmdWhich))]
    Which {
        #[arg(help = t(Key::ArgWhichTool))]
        tool: String,
    },
    #[command(about = t(Key::CmdRun))]
    Run {
        #[arg(help = t(Key::ArgRunSpec))]
        spec: String,
        #[arg(trailing_var_arg = true, allow_hyphen_values = true, help = t(Key::ArgRunArgs))]
        args: Vec<String>,
    },
    #[command(about = t(Key::CmdExec))]
    Exec {
        #[arg(help = t(Key::ArgExecSpec))]
        spec: String,
        #[arg(trailing_var_arg = true, allow_hyphen_values = true, help = t(Key::ArgExecCmd))]
        cmd: Vec<String>,
    },
    #[command(about = t(Key::CmdUninstall))]
    Uninstall {
        #[arg(help = t(Key::ArgUninstallSpec))]
        specs: Vec<String>,
    },
    #[command(about = t(Key::CmdAlias))]
    Alias {
        #[arg(help = t(Key::ArgAliasName))]
        name: Option<String>,
        #[arg(help = t(Key::ArgAliasSpec))]
        spec: Option<String>,
    },
    #[command(about = t(Key::CmdUnalias))]
    Unalias {
        #[arg(help = t(Key::ArgUnaliasName))]
        name: String,
    },
    #[command(about = t(Key::CmdCache))]
    Cache {
        #[command(subcommand)]
        op: CacheOp,
    },
    #[command(about = t(Key::CmdSetup))]
    Setup {
        #[arg(long, help = t(Key::ArgSetupForce))]
        force: bool,
    },
    #[command(about = t(Key::CmdDoctor))]
    Doctor,
    #[command(about = t(Key::CmdUi))]
    Ui,
}

#[derive(Subcommand)]
pub(crate) enum CacheOp {
    #[command(about = t(Key::CmdCacheDir))]
    Dir,
    #[command(about = t(Key::CmdCacheClean))]
    Clean,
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

    #[test]
    fn install_and_uninstall_accept_multiple_targets() {
        let cli = Cli::try_parse_from(["rose", "install"]).expect("bare install opens the picker");
        match cli.command {
            Some(Command::Install { specs }) => assert!(specs.is_empty()),
            _ => panic!("expected install"),
        }

        let cli = Cli::try_parse_from(["rose", "install", "node@20", "bun@1"]).unwrap();
        match cli.command {
            Some(Command::Install { specs }) => assert_eq!(specs, ["node@20", "bun@1"]),
            _ => panic!("expected install"),
        }

        assert!(Cli::try_parse_from(["rose", "uninstall"]).is_ok());
        let cli = Cli::try_parse_from(["rose", "uninstall"]).unwrap();
        match cli.command {
            Some(Command::Uninstall { specs }) => assert!(specs.is_empty()),
            _ => panic!("expected uninstall"),
        }

        let cli = Cli::try_parse_from(["rose", "uninstall", "node@20", "bun@1"]).unwrap();
        match cli.command {
            Some(Command::Uninstall { specs }) => assert_eq!(specs, ["node@20", "bun@1"]),
            _ => panic!("expected uninstall"),
        }
    }

    #[test]
    fn bare_rose_shows_help_but_lang_alone_parses() {
        assert!(Cli::try_parse_from(["rose"]).is_err());

        let cli = Cli::try_parse_from(["rose", "--lang", "en-IN"]).unwrap();
        assert_eq!(cli.lang.as_deref(), Some("en-IN"));
        assert!(cli.command.is_none());

        let cli = Cli::try_parse_from(["rose", "--lang=en-US", "ls"]).unwrap();
        assert_eq!(cli.lang.as_deref(), Some("en-US"));
        assert!(matches!(cli.command, Some(Command::Ls)));
    }

    #[test]
    fn dry_run_is_global_and_off_by_default() {
        let cli = Cli::try_parse_from(["rose", "ls"]).unwrap();
        assert!(!cli.dry_run);

        for argv in [
            ["rose", "--dry-run", "install", "node@20"],
            ["rose", "install", "node@20", "--dry-run"],
            ["rose", "install", "node@20", "-n"],
        ] {
            let cli = Cli::try_parse_from(argv).unwrap();
            assert!(cli.dry_run, "not parsed in {argv:?}");
            assert!(matches!(cli.command, Some(Command::Install { .. })));
        }
    }

    #[test]
    fn help_text_is_localized() {
        use clap::CommandFactory;
        let help = Cli::command().render_help().to_string();
        assert!(help.contains("JS runtime version manager"));
        assert!(help.contains("Interface language"));
    }
}
