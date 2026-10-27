//! rose error taxonomy.
//!
//! Every user-facing failure renders rustc-style: a stable error ID, what
//! happened, and numbered remediation steps. Silence is for successes only -
//! environment problems fail loudly (docs/ARCHITECTURE.md section 6.3).
//!
//! ID namespaces:
//! - `ROSE-E1xxx` setup / PATH
//! - `ROSE-E2xxx` resolution / selection files
//! - `ROSE-E3xxx` download / network
//! - `ROSE-E4xxx` store / fs

// The taxonomy is built ahead of its consumers: setup/doctor (M1) will use
// Category/code()/id(), and runtimes/selection (M0/M1) will use Result. Until
// then, keep the API visible without dead-code noise.
#![allow(dead_code)]

use std::fmt;

use crate::intl::{t, Key};

/// Stable error codes. Variants map to documented failures; generic
/// placeholders exist until their crates define specific variants.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Code {
    /// ROSE-E1002 - another runtime install shadows rose's shims on PATH.
    PathCollision,
    /// ROSE-E1003 - a foreign `nvm` (e.g. nvm-windows) owns the alias name.
    ForeignNvm,
    /// ROSE-E1004 - `--lang` names an unsupported interface language.
    InvalidLocale,
    /// ROSE-E2000 - a version spec could not be parsed.
    InvalidSpec,
    /// ROSE-E2001 - spec parsed but resolves to no known version.
    VersionNotFound,
    /// ROSE-E2002 - a command/flag combination the CLI cannot honor.
    Unsupported,
    /// ROSE-E3001 - the remote dist index is unavailable (and no usable cache).
    IndexUnavailable,
    /// ROSE-E3002 - downloaded archive failed its SHA256 checksum.
    ChecksumMismatch,
    /// ROSE-E3003 - download failed.
    DownloadFailed,
    /// ROSE-E3004 - network/transport failure not tied to a specific resource.
    Network,
    /// ROSE-E3999 - download/network failure (placeholder).
    NetGeneric,
    /// ROSE-E4001 - requested version/tool is not installed locally.
    NotInstalled,
    /// ROSE-E4002 - store operation blocked, e.g. files in use on Windows.
    StoreBusy,
    /// ROSE-E4999 - store/fs failure (placeholder).
    Store,
}

impl Code {
    /// Stable, public error ID (never renumber, never reuse).
    pub fn id(self) -> &'static str {
        match self {
            Code::PathCollision => "ROSE-E1002",
            Code::ForeignNvm => "ROSE-E1003",
            Code::InvalidLocale => "ROSE-E1004",
            Code::InvalidSpec => "ROSE-E2000",
            Code::VersionNotFound => "ROSE-E2001",
            Code::Unsupported => "ROSE-E2002",
            Code::IndexUnavailable => "ROSE-E3001",
            Code::ChecksumMismatch => "ROSE-E3002",
            Code::DownloadFailed => "ROSE-E3003",
            Code::Network => "ROSE-E3004",
            Code::NetGeneric => "ROSE-E3999",
            Code::NotInstalled => "ROSE-E4001",
            Code::StoreBusy => "ROSE-E4002",
            Code::Store => "ROSE-E4999",
        }
    }

    /// Category namespace, used by `rose doctor` to group failures.
    pub fn category(self) -> Category {
        match self.id() {
            id if id.starts_with("ROSE-E1") => Category::SetupPath,
            id if id.starts_with("ROSE-E2") => Category::Resolution,
            id if id.starts_with("ROSE-E3") => Category::Network,
            _ => Category::Store,
        }
    }
}

/// Error category namespaces (docs/ARCHITECTURE.md section 6.3).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Category {
    SetupPath,
    Resolution,
    Network,
    Store,
}

/// A user-facing rose error: stable ID + title + detail lines + help steps.
///
/// Rendered rustc-style:
///
/// ```text
/// error[ROSE-E1002]: another Node.js install shadows rose's shims
///   |
///   |  `C:\Program Files\nodejs\node.exe` appears BEFORE `%ROSE_HOME%\bin` ...
///   |
///   help:
///     1. uninstall the other Node.js
///     2. then run `rose setup` again
/// ```
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Error {
    code: Code,
    title: String,
    details: Vec<String>,
    help: Vec<String>,
}

impl Error {
    pub fn new(code: Code, title: impl Into<String>) -> Self {
        Error { code, title: title.into(), details: Vec::new(), help: Vec::new() }
    }

    /// Adds a detail line shown inside the `|` block.
    pub fn detail(mut self, line: impl Into<String>) -> Self {
        self.details.push(line.into());
        self
    }

    /// Adds one numbered remediation step.
    pub fn help(mut self, step: impl Into<String>) -> Self {
        self.help.push(step.into());
        self
    }

    pub fn code(&self) -> Code {
        self.code
    }

    pub fn id(&self) -> &'static str {
        self.code.id()
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        writeln!(f, "{}[{}]: {}", t(Key::ErrLabel), self.code.id(), self.title)?;
        if !self.details.is_empty() || !self.help.is_empty() {
            writeln!(f, "  |")?;
            for d in &self.details {
                writeln!(f, "  |  {d}")?;
            }
            if !self.help.is_empty() {
                writeln!(f, "  |")?;
                writeln!(f, "  {}", t(Key::HelpLabel))?;
                for (i, h) in self.help.iter().enumerate() {
                    writeln!(f, "  {}. {h}", i + 1)?;
                }
            }
        }
        Ok(())
    }
}

impl std::error::Error for Error {}

/// rose result alias.
pub type Result<T> = std::result::Result<T, Error>;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn path_collision_renders_rustc_style() {
        let err = Error::new(Code::PathCollision, "another Node.js install shadows rose's shims")
            .detail("`C:\\Program Files\\nodejs\\node.exe` appears BEFORE `%ROSE_HOME%\\bin` on PATH")
            .help("uninstall the other Node.js")
            .help("then run `rose setup` again");

        let out = err.to_string();
        assert!(out.starts_with("error[ROSE-E1002]: another Node.js install shadows rose's shims\n"));
        assert!(out.contains("  |  `C:\\Program Files\\nodejs\\node.exe`"));
        assert!(out.contains("  help:\n  1. uninstall the other Node.js\n  2. then run `rose setup` again\n"));
    }

    #[test]
    fn ids_are_stable() {
        assert_eq!(Code::PathCollision.id(), "ROSE-E1002");
        assert_eq!(Code::ForeignNvm.id(), "ROSE-E1003");
    }

    #[test]
    fn categories_map_by_namespace() {
        assert_eq!(Code::PathCollision.category(), Category::SetupPath);
        assert_eq!(Code::Network.category(), Category::Network);
        assert_eq!(Code::Store.category(), Category::Store);
    }
}
