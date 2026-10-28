//! CLI command handlers: one module per user-facing command.
//!
//! Modules here translate parsed `cli::Command` values into calls on
//! `runtimes`, `common`, and `platforms`. They own printing and exit codes;
//! reusable logic belongs one layer down.

pub(crate) mod alias;
pub(crate) mod cache;
pub(crate) mod current;
pub(crate) mod doctor;
pub(crate) mod exec;
pub(crate) mod install;
pub(crate) mod list;
pub(crate) mod list_remote;
pub(crate) mod picker;
pub(crate) mod pin;
pub(crate) mod plan;
pub(crate) mod run;
pub(crate) mod setup;
pub(crate) mod ui;
pub(crate) mod uninstall;
pub(crate) mod use_;
pub(crate) mod util;
pub(crate) mod which;
