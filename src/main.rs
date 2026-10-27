//! rose entry point: argv[0] detection + dispatch only.
//!
//! The binary answers to both `rose` and `nvm` (docs/ARCHITECTURE.md 5.1):
//! the alias is just another name for this same binary, so argv[0] only
//! decides how we print our own name in messages. CLI schema is in `cli.rs`;
//! handlers live in `commands/`.

use clap::Parser;

mod cli;
mod commands;
mod common;
mod constants;
mod intl;
mod platforms;
mod runtimes;

use cli::{CacheOp, Cli, Command};
use commands::util::{report, report_batch};

/// Reads `--lang <tag>` / `--lang=<tag>` before clap builds help text, so the
/// help itself is rendered in the requested language.
fn lang_flag() -> Option<String> {
    let mut args = std::env::args().skip(1);
    while let Some(a) = args.next() {
        if a == "--" {
            break;
        }
        if a == "--lang" {
            return args.next();
        }
        if let Some(v) = a.strip_prefix("--lang=") {
            return Some(v.to_string());
        }
    }
    None
}

/// Locale from the environment or config, in priority order.
fn env_or_config_lang() -> Option<String> {
    for var in ["ROSE_LANG", "LC_ALL", "LC_MESSAGES", "LANG"] {
        if let Ok(v) = std::env::var(var) {
            let v = v.trim();
            if !v.is_empty() && v != "C" && v != "POSIX" {
                return Some(v.to_string());
            }
        }
    }
    common::config::Config::load().language
}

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

fn main() {
    let explicit = lang_flag();
    let choice = explicit.clone().or_else(env_or_config_lang);
    if let Err(title) = intl::init(choice.as_deref(), explicit.is_some()) {
        let err = common::errors::Error::new(common::errors::Code::InvalidLocale, title);
        eprintln!("{err}");
        std::process::exit(2);
    }

    let bin = invoked_as();
    let cli = Cli::parse();
    // clap already saw the flag during the pre-scan; keep the field live.
    if let Some(l) = cli.lang.as_deref() {
        let _ = intl::init(Some(l), true);
    }

    let code = match cli.command {
        Command::Install { specs } => report_batch(commands::install::run(specs)),
        Command::Use { spec } => report(commands::use_::run(spec, "use")),
        Command::Default { spec, .. } => report(commands::use_::run(spec, "default")),
        Command::Pin { .. } => commands::pin::run(bin),
        Command::Unpin { .. } => commands::pin::run_unpin(bin),
        Command::Ls => report(commands::ls::run()),
        Command::LsRemote { spec } => report(commands::ls_remote::run(spec)),
        Command::Current => report(commands::current::run()),
        Command::Which { tool } => report(commands::which::run(&tool)),
        Command::Run { spec, args } => report(commands::run::run(&spec, &args)),
        Command::Exec { spec, cmd } => report(commands::exec::run(&spec, &cmd)),
        Command::Uninstall { specs } => report_batch(commands::uninstall::run(specs)),
        Command::Alias { name, spec } => report(commands::alias::run(name, spec)),
        Command::Unalias { name } => report(commands::alias::run_unalias(&name)),
        Command::Cache { op } => report(match op {
            CacheOp::Dir => commands::cache::run_dir(),
            CacheOp::Clean => commands::cache::run_clean(),
        }),
        Command::Setup { .. } => commands::setup::run(bin),
        Command::Doctor => commands::doctor::run(bin),
        Command::Ui => commands::ui::run(bin),
    };

    std::process::exit(code);
}
