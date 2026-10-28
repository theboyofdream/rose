//! rose entry point: argv[0] detection + dispatch only.
//!
//! The binary answers to both `rose` and `nvm` (docs/ARCHITECTURE.md 5.1):
//! the alias is just another name for this same binary, so argv[0] only
//! decides how we print our own name in messages. CLI schema is in `cli.rs`;
//! handlers live in `commands/`.

use clap::{CommandFactory, Parser};

mod cli;
mod commands;
mod common;
mod constants;
mod intl;
mod platforms;
mod runtimes;

use cli::{CacheOp, Cli, Command};
use commands::util::{report, report_batch};
use common::config::Config;
use common::errors::{Code, Error, Result};
use intl::Key;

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

/// Locale already saved in `config.toml`; there are no language env vars.
fn config_lang() -> Option<String> {
    Config::load().language
}

/// Saves the active locale as the canonical tag and returns it.
fn persist_language() -> Result<String> {
    let tag = intl::active().code().to_string();
    let mut cfg = Config::load();
    cfg.set_language(&tag);
    cfg.save()?;
    Ok(tag)
}

/// `rose dry-run <command>` is sugar for `rose --dry-run <command>`. Rewrite
/// argv before clap parses it so global flags (including `--lang`) keep
/// working; nested forms collapse into one dry run.
fn expand_dry_run(argv: &mut Vec<String>) -> bool {
    let mut i = 1;
    let mut flagged = false;
    while i < argv.len() {
        let token = argv[i].clone();
        match token.as_str() {
            "--lang" => i += 2,
            "--dry-run" | "-n" => {
                flagged = true;
                i += 1;
            }
            "--help" | "-h" | "--version" | "-v" => i += 1,
            a if a.starts_with("--lang=") => i += 1,
            "dry-run" => {
                argv.remove(i);
                if !flagged {
                    argv.insert(1, "--dry-run".to_string());
                }
                return true;
            }
            _ => break,
        }
    }
    false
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

/// An explicit `--lang` names an unsupported language: fail before doing work.
fn fail_locale(title: String) -> ! {
    let err = Error::new(Code::InvalidLocale, title);
    eprintln!("{err}");
    std::process::exit(2);
}

fn main() {
    let mut argv: Vec<String> = std::env::args().collect();
    while expand_dry_run(&mut argv) {}
    std::process::exit(run(argv));
}

fn run(argv: Vec<String>) -> i32 {
    let explicit = lang_flag();
    let stored = config_lang();
    let choice = explicit.as_deref().or(stored.as_deref());
    if let Err(title) = intl::init(choice, explicit.is_some()) {
        fail_locale(title);
    }

    let bin = invoked_as();
    let mut cli = Cli::parse_from(argv.clone());
    let dry_run = cli.dry_run;

    // `--lang` is a setter, not a one-shot override: save the canonical tag so
    // the next run starts in that language. Paired with a subcommand it also
    // runs that subcommand; on its own it only confirms.
    let saved = match cli.lang.take() {
        Some(tag) => {
            if let Err(title) = intl::init(Some(&tag), true) {
                fail_locale(title);
            }
            match persist_language() {
                Ok(tag) => Some(tag),
                Err(e) => {
                    eprintln!("{e}");
                    return 1;
                }
            }
        }
        None => None,
    };

    match cli.command {
        None => {
            // `arg_required_else_help` guards bare `rose`, so this is the
            // `rose --lang <tag>` case.
            match saved {
                Some(tag) => {
                    println!("{}", crate::tf!(Key::LangSet, lang = tag));
                    0
                }
                None => {
                    let _ = Cli::command().print_help();
                    2
                }
            }
        }
        Some(Command::Install { specs }) => report_batch(commands::install::run(specs, dry_run)),
        Some(Command::Use { spec }) => report(commands::use_::run(spec, "use", dry_run)),
        Some(Command::Default { spec, .. }) => {
            report(commands::use_::run(spec, "default", dry_run))
        }
        Some(Command::Pin { specs, to, yes }) => {
            report(commands::pin::run(specs, to, yes, dry_run))
        }
        Some(Command::Unpin { targets, to, yes }) => {
            report(commands::pin::run_unpin(targets, to, yes, dry_run))
        }
        Some(Command::List) => report(commands::list::run()),
        Some(Command::ListRemote { spec }) => report(commands::list_remote::run(spec)),
        Some(Command::Current) => report(commands::current::run()),
        Some(Command::Which { tool }) => report(commands::which::run(&tool)),
        Some(Command::Run { .. }) if dry_run => commands::plan::unsupported("run"),
        Some(Command::Run { spec, args }) => report(commands::run::run(&spec, &args)),
        Some(Command::Exec { .. }) if dry_run => commands::plan::unsupported("exec"),
        Some(Command::Exec { spec, cmd }) => report(commands::exec::run(&spec, &cmd)),
        Some(Command::Uninstall { specs, yes }) => {
            report_batch(commands::uninstall::run(specs, yes, dry_run))
        }
        Some(Command::Alias { name, spec }) => {
            report(commands::alias::run(name, spec, dry_run))
        }
        Some(Command::Unalias { name }) => report(commands::alias::run_unalias(&name, dry_run)),
        Some(Command::Cache { op }) => report(match op {
            CacheOp::Dir => commands::cache::run_dir(),
            CacheOp::Clean => commands::cache::run_clean(dry_run),
        }),
        Some(Command::Setup { .. }) => commands::setup::run(bin),
        Some(Command::Doctor) => commands::doctor::run(bin),
        Some(Command::Ui) => commands::ui::run(bin),
        Some(Command::Version) => {
            println!("{bin} {}", env!("CARGO_PKG_VERSION"));
            0
        }
        Some(Command::Lang { locale }) => match locale {
            Some(tag) => {
                if let Err(title) = intl::init(Some(&tag), true) {
                    fail_locale(title);
                }
                match persist_language() {
                    Ok(tag) => {
                        println!("{}", crate::tf!(Key::LangSet, lang = tag));
                        0
                    }
                    Err(e) => {
                        eprintln!("{e}");
                        1
                    }
                }
            }
            None => {
                println!(
                    "{}",
                    crate::tf!(Key::LangCurrent, lang = intl::active().code())
                );
                0
            }
        },
        // Pre-scan normally rewrites `dry-run` before clap sees it; this
        // fallback keeps the variant honest if a caller parses `Cli` directly.
        Some(Command::DryRun { args }) => {
            let mut nested = vec![argv[0].clone(), "--dry-run".to_string()];
            nested.extend(args);
            run(nested)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::expand_dry_run;

    fn expand(args: &[&str]) -> Vec<String> {
        let mut argv: Vec<String> = args.iter().map(|s| s.to_string()).collect();
        while expand_dry_run(&mut argv) {}
        argv
    }

    #[test]
    fn dry_run_subcommand_becomes_the_flag() {
        assert_eq!(
            expand(&["rose", "dry-run", "install", "node@20"]),
            ["rose", "--dry-run", "install", "node@20"]
        );
        assert_eq!(
            expand(&["rose", "--lang", "en-IN", "dry-run", "list"]),
            ["rose", "--dry-run", "--lang", "en-IN", "list"]
        );
        assert_eq!(
            expand(&["rose", "-n", "dry-run", "list"]),
            ["rose", "-n", "list"]
        );
        assert_eq!(
            expand(&["rose", "dry-run", "dry-run", "list"]),
            ["rose", "--dry-run", "list"]
        );
    }

    #[test]
    fn dry_run_as_a_value_is_left_alone() {
        assert_eq!(
            expand(&["rose", "install", "dry-run"]),
            ["rose", "install", "dry-run"]
        );
        assert_eq!(
            expand(&["rose", "lang", "dry-run"]),
            ["rose", "lang", "dry-run"]
        );
    }
}
