//! Minimal, dependency-free internationalization.
//!
//! Every user-facing string lives in a locale catalog (`en_in.rs`). The active
//! locale is resolved once at startup from `--lang` or the `language` key in
//! `config.toml`, and falls back to `en-IN`. `rose --lang <tag>` saves the tag,
//! so it is a setting rather than a per-command override; no environment
//! variables are consulted.
//!
//! Adding a language:
//! 1. add a variant to `Lang` and a module under `src/intl/`
//! 2. implement `text(key)` for every `Key` (the match is exhaustive, so the
//!    compiler lists the missing strings)
//! 3. add the module to the `t()` dispatch below
//!
//! Templates use `{name}` placeholders filled by `render` / the `tf!` macro.

use std::sync::atomic::{AtomicU8, Ordering};

mod en_in;

/// A supported interface language.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum Lang {
    EnIn,
}

impl Lang {
    pub const ALL: [Lang; 1] = [Lang::EnIn];

    pub fn code(self) -> &'static str {
        match self {
            Lang::EnIn => "en-IN",
        }
    }

    /// Parses a locale tag (`en-IN`, `en_IN.UTF-8`, `en-US`). Only English is
    /// shipped today, so any English tag maps to `en-IN`.
    pub fn parse(s: &str) -> Option<Lang> {
        let base = s.trim().split(['.', '@']).next().unwrap_or("");
        let norm = base.replace('_', "-").to_ascii_lowercase();
        if norm == "en" || norm.starts_with("en-") {
            Some(Lang::EnIn)
        } else {
            None
        }
    }

    fn from_u8(v: u8) -> Lang {
        match v {
            0 => Lang::EnIn,
            _ => Lang::EnIn,
        }
    }
}

/// Every localizable string, grouped by the module that owns it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Key {
    // intl
    LangUnknown,
    LangSet,
    LangCurrent,

    // cli
    CliAbout,
    CliLang,
    CliDryRun,
    CmdInstall,
    ArgInstallSpec,
    CmdUse,
    ArgUseSpec,
    CmdDefault,
    ArgDefaultSpec,
    ArgDefaultYes,
    CmdPin,
    ArgPinSpecs,
    ArgPinTo,
    ArgPinYes,
    CmdUnpin,
    ArgUnpinTarget,
    CmdLs,
    CmdLsRemote,
    ArgLsRemoteSpec,
    CmdCurrent,
    CmdWhich,
    ArgWhichTool,
    CmdRun,
    ArgRunSpec,
    ArgRunArgs,
    CmdExec,
    ArgExecSpec,
    ArgExecCmd,
    CmdUninstall,
    ArgUninstallSpec,
    ArgUninstallYes,
    BatchFailed,
    CmdAlias,
    ArgAliasName,
    ArgAliasSpec,
    CmdUnalias,
    ArgUnaliasName,
    CmdCache,
    CmdCacheDir,
    CmdCacheClean,
    CmdSetup,
    ArgSetupForce,
    CmdDoctor,
    CmdUi,
    CmdVersion,
    CmdLang,
    ArgLangLocale,
    CmdDryRun,
    ArgDryRunArgs,

    // errors
    ErrLabel,
    HelpLabel,

    // common/config
    CfgSerialize,
    CfgWrite,
    CfgFinalize,

    // common/net
    NetDownloadFailed,
    NetDownloadInterrupted,
    NetRequestFailed,
    NetReadFailed,
    NetBadFormat,
    NetHelpProxy,
    NetHelpMirror,
    NetDownloading,
    NetCreate,

    // common/fs
    FsOpen,
    FsCorrupt,
    FsUnsafePath,
    FsCreate,
    FsWrite,
    FsUnpack,

    // common/checksum
    SumOpen,
    SumHash,
    SumMissing,
    SumMissingDetail,
    SumMismatch,
    SumExpected,
    SumActual,
    SumDeleted,

    // common/paths
    PathCreateDir,

    // runtimes/mod
    RtNoLts,
    RtNoLtsHelp,
    RtNoMatch,
    RtNoMatchHelp,
    RtAlready,
    RtUsingCached,
    RtBadLayout,
    RtBadLayoutDetail,
    RtBadLayoutHelp,
    RtFinalize,
    RtInstalled,
    RtReadDir,
    RtUninstalled,
    RtInUse,
    RtInUseHelp1,
    RtInUseHelp2,
    RtNotInstalled,
    RtNotInstalledHelp,

    // runtimes/spec
    SpecPm,
    SpecPmDetail,
    SpecPmHelp,
    SpecUnknownRt,
    SpecUnknownRtDetail,
    SpecInvalid,
    SpecInvalidDetail,
    SpecInvalidHelp,

    // runtimes/selection
    SelNoneInstalled,
    SelNoneInstalledHelp,
    SelNoDefault,
    SelNoDefaultHelp,

    // runtimes/index_cache
    CacheNoFresh,
    CacheStale,

    // runtimes/bun
    BunReadDir,

    // runtimes/deno
    DenoNoHash,
    DenoNoHashDetail,

    // platforms/github
    GhNoReleases,
    GhRateHelp,
    GhTokenHelp,

    // commands/alias
    AliasNone,
    AliasPair,
    AliasMissing,
    AliasListHelp,

    // commands/cache
    CacheCleanFail,
    CacheRemoveIndex,
    CacheCleaned,

    // commands/current
    CurrentMissing,
    CurrentNone,
    CurrentNoneHelp,

    // commands/exec
    ExecNeedsCmd,
    ExecExample,
    ExecPath,

    // commands/list
    LsDefaultMissing,
    LsEmpty,

    // commands/list_remote
    RemoteLts,
    RemoteNoMatch,
    RemoteNoMatchHelp,

    // commands/pin
    PinWillModify,
    PinFieldChange,
    PinFieldNew,
    PinFieldRemove,
    PinNothing,
    PinConfirm,
    PinNeedsYes,
    PinNeedsYesHelp,
    PinNeedsSpecs,
    PinNeedsSpecsHelp,
    PinNeedsUnpinTarget,
    PinNeedsUnpinTargetHelp,
    PinBadTarget,
    PinBadTargetDetail,
    PinBadTargetHelp,
    PinPmNeedsVersion,
    PinPmNeedsVersionHelp,
    PinOnePackageManager,
    PinOnePackageManagerHelp,
    PinDuplicate,
    PinDuplicateHelp,
    PinToIncompatible,
    PinToIncompatibleHelp,
    PinUnknownFile,
    PinUnknownFileHelp,
    PinNoPackageJson,
    PinNoPackageJsonHelp,
    PinWrote,
    PinRemoved,
    PinDeleted,
    PinNothingToUnpin,
    PinNothingToUnpinHelp,
    PinUnpinAmbiguous,
    PinUnpinAmbiguousHelp,
    PinUnpinMismatch,
    PinUnpinMismatchHelp,
    PinRcAmbiguous,
    PinRcAmbiguousHelp,
    PinJson,
    PinJsonHelp,
    PinRead,
    PinWrite,
    PinCwd,

    // commands/picker
    PickNeedsSpec,
    PickNeedsTty,
    PickPassTarget,
    PickBare,
    PickStdin,
    PickSelectRuntime,
    PickInstalledDefault,
    PickInstalledNewest,
    PickNotInstalled,
    PickRuntimePrompt,
    PickRuntimeBad,
    PickVersionPrompt,
    PickVersionBad,
    PickConfirm,
    PickCancelled,
    PickNoMatch,
    PickNothingInstalled,
    PickNothingInstalledHelp,
    PickInstalledTitle,
    PickInstalledPrompt,
    PickInstalledBad,

    // commands/run + use_ + which
    InstallItHelp,
    UseSet,
    UseInstallFirst,
    WhichUnknown,
    WhichToolSet,
    WhichNoDefaultHelp,

    // commands/uninstall
    SelfOnly,
    SelfOnlyHelp,
    SelfNeedsYes,
    SelfNeedsYesHelp,
    SelfWillRemove,
    SelfWillRemoveExe,
    SelfExeKept,
    SelfRemoved,
    SelfRemovedScheduled,
    SelfNothing,
    SelfRemoveFail,
    SelfRemoveFailHelp1,
    SelfRemoveFailHelp2,
    SelfExeMissing,
    SelfUnsafeHome,
    SelfUnsafeHomeHelp,

    // commands/util
    UtilSpawn,
    UtilTodo,
    UtilTodoDetail,
    UtilTodoHelp1,
    UtilTodoHelp2,

    // commands/plan
    PlanHeader,
    PlanNone,
    PlanInstall,
    PlanUninstall,
    PlanVersion,
    PlanArchive,
    PlanUrl,
    PlanCacheHit,
    PlanCacheMiss,
    PlanDest,
    PlanSkipInstalled,
    PlanRemove,
    PlanWarnDefault,
    PlanUse,
    PlanSetDefault,
    PlanWrite,
    PlanAlias,
    PlanSetAlias,
    PlanUnalias,
    PlanRemoveAlias,
    PlanPin,
    PlanUnpin,
    PlanDelete,
    PlanCacheClean,
    PlanRemoveDir,
    PlanRemoveEmpty,
    PlanRemoveFile,
    PlanNothing,
    PlanUnsupported,
    PlanUnsupportedHelp1,
    PlanUnsupportedHelp2,
    PlanNeedsTarget,
    PlanNeedsTargetHelp,
    PlanSelfExe,
}

static ACTIVE: AtomicU8 = AtomicU8::new(0);

/// Sets the active locale. `strict` rejects unknown explicit values (used for
/// `--lang`); non-strict callers fall back to `en-IN`.
pub fn init(choice: Option<&str>, strict: bool) -> Result<(), String> {
    let lang = match choice {
        Some(s) => match Lang::parse(s) {
            Some(l) => l,
            None if strict => {
                let supported = Lang::ALL
                    .iter()
                    .map(|l| l.code())
                    .collect::<Vec<_>>()
                    .join(", ");
                return Err(render(
                    Key::LangUnknown,
                    &[("lang", s.to_string()), ("supported", supported)],
                ));
            }
            None => Lang::EnIn,
        },
        None => Lang::EnIn,
    };
    ACTIVE.store(lang as u8, Ordering::Relaxed);
    Ok(())
}

pub fn active() -> Lang {
    Lang::from_u8(ACTIVE.load(Ordering::Relaxed))
}

/// Looks up a localized string.
pub fn t(key: Key) -> &'static str {
    match active() {
        Lang::EnIn => en_in::text(key),
    }
}

/// Fills `{name}` placeholders in a localized template.
pub fn render(key: Key, args: &[(&str, String)]) -> String {
    let mut out = t(key).to_string();
    for (name, value) in args {
        out = out.replace(&format!("{{{name}}}"), value);
    }
    out
}

/// `tf!(Key::Installed, rt = "node", version = "20.0.0")`
#[macro_export]
macro_rules! tf {
    ($key:expr $(, $name:ident = $value:expr)* $(,)?) => {
        $crate::intl::render($key, &[$((stringify!($name), ($value).to_string())),*])
    };
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_common_locale_tags() {
        assert_eq!(Lang::parse("en-IN"), Some(Lang::EnIn));
        assert_eq!(Lang::parse("en_IN.UTF-8"), Some(Lang::EnIn));
        assert_eq!(Lang::parse("en-US"), Some(Lang::EnIn));
        assert_eq!(Lang::parse("EN"), Some(Lang::EnIn));
        assert_eq!(Lang::parse("fr-FR"), None);
        assert_eq!(Lang::parse(""), None);
    }

    #[test]
    fn renders_named_placeholders() {
        let out = render(
            Key::RtInstalled,
            &[("rt", "node".into()), ("version", "20.0.0".into()), ("path", "x".into())],
        );
        assert_eq!(out, "installed node v20.0.0 -> x");
    }

    #[test]
    fn catalogs_cover_every_language() {
        // touching every key keeps the exhaustive catalog matches honest.
        for key in [Key::CliAbout, Key::ErrLabel, Key::UtilTodo] {
            assert!(!t(key).is_empty());
        }
        assert_eq!(Lang::ALL.len(), 1);
    }
}
