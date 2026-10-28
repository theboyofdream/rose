//! English (India) catalog - the base locale and fallback.

use super::Key;

pub fn text(key: Key) -> &'static str {
    match key {
        // intl
        Key::LangUnknown => "unsupported language `{lang}` (supported: {supported})",
        Key::LangSet => "interface language set to {lang}",
        Key::LangCurrent => "interface language: {lang}",

        // cli
        Key::CliAbout => {
            "JS runtime version manager (node/bun/deno) - volta-style auto-switching, nvm-style CLI"
        }
        Key::CliLang => {
            "Interface language (e.g. `en-IN`); saved for future runs by `rose lang <LOCALE>` or `--lang`"
        }
        Key::CliDryRun => {
            "Print the plan (versions, URLs, paths, config changes) without changing anything"
        }
        Key::CmdInstall => {
            "Install a runtime version (e.g. `rose install node@20`, `bun@1.2`, `deno`)"
        }
        Key::ArgInstallSpec => "One or more target specs; bare = interactive picker",
        Key::CmdUse => "Switch the GLOBAL default version (nvm semantics)",
        Key::ArgUseSpec => "Target spec, e.g. `20` or `bun@1.2`; interactive picker if omitted",
        Key::CmdDefault => "Synonym of `use` (explicit intent, scriptable)",
        Key::ArgDefaultSpec => "Target spec; interactive picker if omitted",
        Key::ArgDefaultYes => "Skip confirmation prompts (non-interactive)",
        Key::CmdPin => "Write the version into the project's own config, with explicit consent",
        Key::ArgPinSpecs => "Specs to pin, e.g. `node@20.11.1 pnpm@9`",
        Key::ArgPinTo => "Force a destination file (e.g. `.nvmrc`)",
        Key::ArgPinYes => "Skip the consent prompt (non-interactive; diff is still printed)",
        Key::CmdUnpin => "Remove what `rose pin` wrote",
        Key::ArgUnpinTarget => "What to unpin: node | bun | deno | pnpm | yarn | npm",
        Key::CmdLs => "Installed versions, grouped by runtime",
        Key::CmdLsRemote => "Versions available on the remote index",
        Key::ArgLsRemoteSpec => "Optional target filter (e.g. `20`, `bun`, `bun@1.2`, `lts/iron`)",
        Key::CmdCurrent => "Configured defaults per runtime and whether they are installed",
        Key::CmdWhich => "Absolute path that would be executed for a tool",
        Key::ArgWhichTool => "Tool name (node, npm, npx, bun, bunx, deno)",
        Key::CmdRun => "Run a runtime binary of a given version ad hoc",
        Key::ArgRunSpec => "Target spec, e.g. `node@20`",
        Key::ArgRunArgs => "Arguments passed to the runtime (trailing, may start with `-`)",
        Key::CmdExec => "Run any command with that version's bin on PATH",
        Key::ArgExecSpec => "Target spec, e.g. `20` or `bun@1.2`",
        Key::ArgExecCmd => "Command and arguments (trailing, may start with `-`)",
        Key::CmdUninstall => "Uninstall one or more versions, or rose itself (`self`)",
        Key::ArgUninstallSpec => {
            "One or more target specs (e.g. `node@20 bun@1.2`), or `self`; bare = interactive picker"
        }
        Key::ArgUninstallYes => "Skip the confirmation prompt for `self` (non-interactive)",
        Key::BatchFailed => "{failed} of {total} targets failed",
        Key::CmdAlias => "Named aliases (nvm-style, e.g. `default -> 20`)",
        Key::ArgAliasName => "Existing alias to inspect",
        Key::ArgAliasSpec => "Version spec to point the alias at",
        Key::CmdUnalias => "Delete a named alias",
        Key::ArgUnaliasName => "Alias to delete",
        Key::CmdCache => "Download cache operations",
        Key::CmdCacheDir => "Print the cache directory",
        Key::CmdCacheClean => "Remove downloaded archives / stale index",
        Key::CmdSetup => "Install/refresh shims + PATH (idempotent, prints diff)",
        Key::ArgSetupForce => "Proceed despite collisions (collision still reprinted via doctor)",
        Key::CmdDoctor => "Environment diagnostics (PATH order, shim integrity, corepack conflicts)",
        Key::CmdUi => "Full-screen TUI dashboard (opt-in)",
        Key::CmdVersion => "Print the version and exit",
        Key::CmdLang => "Show the saved interface language, or save a new one",
        Key::ArgLangLocale => "Locale to save, e.g. `en-IN`; omitted = show the current one",
        Key::CmdDryRun => "Run a command in dry-run mode (same as `--dry-run`)",
        Key::ArgDryRunArgs => "Command and arguments, e.g. `install node@20`",

        // errors
        Key::ErrLabel => "error",
        Key::HelpLabel => "help:",

        // common/config
        Key::CfgSerialize => "cannot serialize config",
        Key::CfgWrite => "cannot write `{path}`",
        Key::CfgFinalize => "cannot finalize `{path}`",

        // common/net
        Key::NetDownloadFailed => "download failed: {url}",
        Key::NetDownloadInterrupted => "download interrupted: {url}",
        Key::NetRequestFailed => "request failed: {url}",
        Key::NetReadFailed => "read failed: {url}",
        Key::NetBadFormat => "unexpected format: {url}",
        Key::NetHelpProxy => "check your network / proxy (HTTP_PROXY, HTTPS_PROXY)",
        Key::NetHelpMirror => {
            "for node, set ROSE_NODE_MIRROR to a reachable mirror, then retry"
        }
        Key::NetDownloading => "  downloading {name} ({mb} MB)",
        Key::NetCreate => "cannot create `{path}`",

        // common/fs
        Key::FsOpen => "cannot open `{path}`",
        Key::FsCorrupt => "corrupt archive `{path}`",
        Key::FsUnsafePath => "archive contains unsafe path",
        Key::FsCreate => "cannot create `{path}`",
        Key::FsWrite => "cannot write `{path}`",
        Key::FsUnpack => "cannot unpack `{path}`",

        // common/checksum
        Key::SumOpen => "cannot open `{path}`",
        Key::SumHash => "cannot hash `{path}`",
        Key::SumMissing => "no checksum listed for `{asset}`",
        Key::SumMissingDetail => "the distro's checksum file does not cover this asset",
        Key::SumMismatch => "checksum mismatch for `{asset}`",
        Key::SumExpected => "expected sha256 {want}",
        Key::SumActual => "actual   sha256 {got}",
        Key::SumDeleted => "the cached download was deleted; retry the install",

        // common/paths
        Key::PathCreateDir => "cannot create directory `{path}`",

        // runtimes/mod
        Key::RtNoLts => "`{rt}` has no LTS lines",
        Key::RtNoLtsHelp => "use a version spec, e.g. `rose install <rt>@<major>`",
        Key::RtNoMatch => "no {rt} version matches the spec",
        Key::RtNoMatchHelp => "run `rose list-remote` to see available versions",
        Key::RtAlready => "{rt} v{version} is already installed",
        Key::RtUsingCached => "  using cached archive {path}",
        Key::RtBadLayout => "unexpected archive layout",
        Key::RtBadLayoutDetail => "no directory to install from `{path}`",
        Key::RtBadLayoutHelp => "the archive layout may have changed upstream; report this",
        Key::RtFinalize => "cannot finalize install of {rt} v{version}",
        Key::RtInstalled => "installed {rt} v{version} -> {path}",
        Key::RtReadDir => "cannot read `{path}`",
        Key::RtUninstalled => "uninstalled {rt} v{version}",
        Key::RtInUse => "cannot remove {rt} v{version} - files are in use",
        Key::RtInUseHelp1 => "close terminals/editors running this version, then retry",
        Key::RtInUseHelp2 => "check Task Manager for lingering processes",
        Key::RtNotInstalled => "{rt} v{version} is not installed",
        Key::RtNotInstalledHelp => "run `rose list` to see installed versions",

        // runtimes/spec
        Key::SpecPm => "`{name}` is a package manager, not a runtime",
        Key::SpecPmDetail => {
            "rose never installs or shims package managers (anti-volta rule, section 2)"
        }
        Key::SpecPmHelp => "pin package managers per-project instead: `rose pin pnpm@9`",
        Key::SpecUnknownRt => "unknown runtime `{name}`",
        Key::SpecUnknownRtDetail => "rose manages: node, bun, deno",
        Key::SpecInvalid => "`{input}` is not a valid version spec",
        Key::SpecInvalidDetail => {
            "accepted: 20 | 20.11 | 20.11.1 | v20.11.1 | lts | lts/<name> | latest | node"
        }
        Key::SpecInvalidHelp => "run `rose list-remote` to see available versions",

        // runtimes/selection
        Key::SelNoneInstalled => "no {rt} versions installed",
        Key::SelNoneInstalledHelp => "install one: `rose install {rt}`",
        Key::SelNoDefault => "no default {rt} version configured",
        Key::SelNoDefaultHelp => "set one: `rose use {rt}`",

        // runtimes/index_cache
        Key::CacheNoFresh => "no fresh cache",
        Key::CacheStale => {
            "warning: {rt} index fetch failed; using stale cache ({path})"
        }

        // runtimes/bun
        Key::BunReadDir => "cannot read `{path}`",

        // runtimes/deno
        Key::DenoNoHash => "no checksum in sidecar for `{asset}`",
        Key::DenoNoHashDetail => "expected a `Hash : <hex>` line in the .sha256sum sidecar",

        // platforms/github
        Key::GhNoReleases => "no releases found for {repo}",
        Key::GhRateHelp => "GitHub API rate limits apply (60 req/h unauthenticated)",
        Key::GhTokenHelp => "set GITHUB_TOKEN or ROSE_GITHUB_TOKEN to raise the limit",

        // commands/alias
        Key::AliasNone => "(no aliases - try: rose alias lts 20)",
        Key::AliasPair => "{name} -> {spec}",
        Key::AliasMissing => "no alias named `{name}`",
        Key::AliasListHelp => "list aliases: `rose alias`",

        // commands/cache
        Key::CacheCleanFail => "cannot clean `{path}`",
        Key::CacheRemoveIndex => "cannot remove index cache",
        Key::CacheCleaned => "cleaned ({count} item(s))",

        // commands/current
        Key::CurrentMissing => "v{version} (not installed - run: rose install {rt}@{version})",
        Key::CurrentNone => "no default versions configured",
        Key::CurrentNoneHelp => "set one per runtime: `rose use 20` or `rose use bun@1`",

        // commands/exec
        Key::ExecNeedsCmd => "`rose exec` needs a command",
        Key::ExecExample => "example: `rose exec 20 -- node -v`",
        Key::ExecPath => "cannot build PATH for exec",

        // commands/list
        Key::LsDefaultMissing => "(default v{version} not installed)",
        Key::LsEmpty => "(nothing installed - try: rose install lts)",

        // commands/list_remote
        Key::RemoteLts => " (lts/{name})",
        Key::RemoteNoMatch => "no remote versions match the filter",
        Key::RemoteNoMatchHelp => "run `rose list-remote` without a filter",

        // commands/pin
        Key::PinWillModify => "rose will modify:",
        Key::PinFieldChange => "    {field}  {old} -> {new}",
        Key::PinFieldNew => "    {field}  (new) {new}",
        Key::PinFieldRemove => "    {field}  {old} -> (removed)",
        Key::PinNothing => "Nothing changed.",
        Key::PinConfirm => "Continue? [y/N]: ",
        Key::PinNeedsYes => "`rose pin`/`rose unpin` need confirmation but stdin is not a terminal",
        Key::PinNeedsYesHelp => "re-run with `--yes` to apply the change non-interactively",
        Key::PinNeedsSpecs => "`rose pin` needs at least one spec",
        Key::PinNeedsSpecsHelp => "example: `rose pin node@20` or `rose pin node@20 pnpm@9`",
        Key::PinNeedsUnpinTarget => "`rose unpin` needs a target",
        Key::PinNeedsUnpinTargetHelp => "example: `rose unpin node` or `rose unpin pnpm`",
        Key::PinBadTarget => "`{name}` cannot be pinned or unpinned",
        Key::PinBadTargetDetail => "supported: node, bun, deno, pnpm, yarn, npm",
        Key::PinBadTargetHelp => {
            "examples: `rose pin node@20`, `rose pin pnpm@9`, `rose unpin node`"
        }
        Key::PinPmNeedsVersion => "`{name}` needs an explicit version",
        Key::PinPmNeedsVersionHelp => "example: `rose pin {name}@9`",
        Key::PinOnePackageManager => {
            "only one package manager can be pinned at a time"
        }
        Key::PinOnePackageManagerHelp => {
            "`package.json` has one `packageManager` field; pick pnpm, yarn, or npm"
        }
        Key::PinDuplicate => "`{name}` is specified more than once",
        Key::PinDuplicateHelp => "pin each runtime/package manager once per transaction",
        Key::PinToIncompatible => "`{file}` cannot hold a `{name}` pin",
        Key::PinToIncompatibleHelp => {
            "node: .nvmrc, .node-version, .tool-versions, package.json | bun: .bun-version, .tool-versions | deno: .deno-version, .tool-versions | pnpm/yarn/npm: package.json"
        }
        Key::PinUnknownFile => "unknown pin destination `{file}`",
        Key::PinUnknownFileHelp => {
            "use .nvmrc, .node-version, .bun-version, .deno-version, .tool-versions, or package.json"
        }
        Key::PinNoPackageJson => "no `package.json` found in `{dir}`",
        Key::PinNoPackageJsonHelp => {
            "create one first (`npm init -y`), or pin a runtime with `--to <file>`"
        }
        Key::PinWrote => "pinned {name} {version} in {path}",
        Key::PinRemoved => "unpinned {name} from {path}",
        Key::PinDeleted => "removed {path}",
        Key::PinNothingToUnpin => "nothing to unpin for `{name}`",
        Key::PinNothingToUnpinHelp => {
            "no selection file declares it; check the project files"
        }
        Key::PinUnpinAmbiguous => "`{name}` is declared in more than one file: {files}",
        Key::PinUnpinAmbiguousHelp => "pick one: `rose unpin {name} --to <file>`",
        Key::PinUnpinMismatch => "`{field}` in `{path}` is `{current}`, not `{expected}`",
        Key::PinUnpinMismatchHelp => {
            "run `rose unpin {name}` without a version to remove the current pin"
        }
        Key::PinRcAmbiguous => "`{path}` does not look like an exact version pin",
        Key::PinRcAmbiguousHelp => "edit the file manually, or unpin with an exact version",
        Key::PinJson => "cannot edit `{path}`: {detail}",
        Key::PinJsonHelp => "fix the JSON syntax, then retry",
        Key::PinRead => "cannot read `{path}`",
        Key::PinWrite => "cannot write `{path}`",
        Key::PinCwd => "cannot read the current directory",

        // commands/uninstall
        Key::SelfOnly => "`self` must be the only `rose uninstall` target",
        Key::SelfOnlyHelp => "run `rose uninstall self` on its own; uninstall versions separately",
        Key::SelfNeedsYes => "`rose uninstall self` needs confirmation but stdin is not a terminal",
        Key::SelfNeedsYesHelp => "re-run with `--yes` to remove rose non-interactively",
        Key::SelfWillRemove => "rose will remove `{home}` ({count} installed version(s))",
        Key::SelfWillRemoveExe => {
            "rose will remove `{home}` ({count} installed version(s)), including the running binary"
        }
        Key::SelfExeKept => "left `{exe}` in place (outside ROSE_HOME) - delete it manually",
        Key::SelfRemoved => "removed `{home}`",
        Key::SelfRemovedScheduled => {
            "removed `{home}`; the running binary finishes deleting after this process exits"
        }
        Key::SelfNothing => "nothing to remove",
        Key::SelfRemoveFail => "cannot remove `{path}`",
        Key::SelfRemoveFailHelp1 => "close terminals/editors using these runtimes, then retry",
        Key::SelfRemoveFailHelp2 => "or delete the directory manually",
        Key::SelfExeMissing => "cannot locate the running rose executable",
        Key::SelfUnsafeHome => {
            "refusing to remove `{home}` - it is a root, your home directory, or the current directory"
        }
        Key::SelfUnsafeHomeHelp => {
            "point ROSE_HOME at rose's own directory (default `~/.rose`), then retry"
        }

        // commands/picker
        Key::PickNeedsSpec => "`rose {action}` needs a version spec",
        Key::PickNeedsTty => "interactive selection requires a terminal (stdin+stdout)",
        Key::PickPassTarget => {
            "pass a target: `rose {action} 20` | `rose {action} bun@1.2` | `rose {action} deno`"
        }
        Key::PickBare => "bare `rose {action}` in a terminal opens the picker",
        Key::PickStdin => "cannot read from stdin",
        Key::PickSelectRuntime => "select a runtime:",
        Key::PickInstalledDefault => "{count} installed, default v{version}",
        Key::PickInstalledNewest => "{count} installed, newest v{version}",
        Key::PickNotInstalled => "not installed",
        Key::PickRuntimePrompt => "runtime [1-{max}, or name, blank = {default}]: ",
        Key::PickRuntimeBad => "  ? pick 1-{max}, or one of: {names}",
        Key::PickVersionPrompt => {
            "version filter for {rt} (e.g. 20 / 1.2 / lts / blank = latest): "
        }
        Key::PickVersionBad => "  ? `{filter}` is not a version filter - try `20`, `1.2`, `lts`",
        Key::PickConfirm => "install {rt} v{version}{lts}? [Y/n]: ",
        Key::PickCancelled => "  cancelled - pick another filter",
        Key::PickNoMatch => "  ? no {rt} version matches `{filter}` - try again",
        Key::PickNothingInstalled => "no installed versions to choose from",
        Key::PickNothingInstalledHelp => "install one first: `rose install lts`",
        Key::PickInstalledTitle => "select a {rt} version to {action}:",
        Key::PickInstalledPrompt => {
            "version [1-{max}, or exact version, blank = v{default}]: "
        }
        Key::PickInstalledBad => "  ? pick 1-{max}, or one of: {versions}",

        // commands/run + use_ + which
        Key::InstallItHelp => "install it: `rose install {rt}@{version}`",
        Key::UseSet => "default {rt} set to v{version}",
        Key::UseInstallFirst => "install it first: `rose install {rt}@{version}`",
        Key::WhichUnknown => "unknown tool `{tool}`",
        Key::WhichToolSet => "rose manages a fixed runtime tool set: {tools}",
        Key::WhichNoDefaultHelp => "set one: `rose use {rt}@<version>`",

        // commands/util
        Key::UtilSpawn => "cannot spawn `{program}`",
        Key::UtilTodo => "`{bin} {name}` is not implemented yet",
        Key::UtilTodoDetail => "this command ships in an upcoming milestone of the M0-M6 plan",
        Key::UtilTodoHelp1 => "see docs/ARCHITECTURE.md section 10 for the milestone map",
        Key::UtilTodoHelp2 => "check `rose help` for what exists today",

        // commands/plan
        Key::PlanHeader => "PLAN (dry run - nothing changed)",
        Key::PlanNone => "(none)",
        Key::PlanInstall => "  install {target}",
        Key::PlanUninstall => "  uninstall {target}",
        Key::PlanVersion => "    version  {version}",
        Key::PlanArchive => "    archive  {asset}",
        Key::PlanUrl => "    url      {url}",
        Key::PlanCacheHit => "    cache    hit",
        Key::PlanCacheMiss => "    cache    miss (download required)",
        Key::PlanDest => "    dest     {path}",
        Key::PlanSkipInstalled => "    skip     already installed",
        Key::PlanRemove => "    remove   {path}",
        Key::PlanWarnDefault => {
            "    warn     this is the current default - `rose current` will flag it as missing"
        }
        Key::PlanUse => "  {action} {target}",
        Key::PlanSetDefault => "    set      defaults.{rt}  {old} -> {new}",
        Key::PlanWrite => "    write    {path}",
        Key::PlanAlias => "  alias {name} {spec}",
        Key::PlanSetAlias => "    set      aliases.{name}  {old} -> {new}",
        Key::PlanUnalias => "  unalias {name}",
        Key::PlanRemoveAlias => "    remove   aliases.{name} = {old}",
        Key::PlanPin => "  pin {target}",
        Key::PlanUnpin => "  unpin {target}",
        Key::PlanDelete => "    delete   {path}",
        Key::PlanCacheClean => "  cache clean",
        Key::PlanRemoveDir => "    remove   {path}  ({count} item(s), {size})",
        Key::PlanRemoveEmpty => "    remove   {path}  (empty)",
        Key::PlanRemoveFile => "    remove   {path}  (1 item, {size})",
        Key::PlanNothing => "    nothing to remove",
        Key::PlanUnsupported => "`--dry-run` is not supported for `{cmd}`",
        Key::PlanUnsupportedHelp1 => {
            "dry run covers state-changing commands: install, uninstall, use, default, pin, unpin, alias, unalias, cache clean"
        }
        Key::PlanUnsupportedHelp2 => "remove `--dry-run` and run the command for real",
        Key::PlanNeedsTarget => "`rose {action} --dry-run` needs an explicit target",
        Key::PlanNeedsTargetHelp => "pass one: `rose --dry-run {action} 20`",
        Key::PlanSelfExe => "    keep     {path}  (outside ROSE_HOME - delete it manually)",
    }
}
