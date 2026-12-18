# Usage

Command reference for `rose`.

## Target Specs

Targets accept `<runtime>@<version>`, bare `<runtime>` (latest), or bare
`<version>` / `lts` (defaults to `node` for nvm compatibility):

- `node@20` -> latest 20.x
- `node@20.20.2` -> exact 20.20.2
- `lts` / `lts/iron` -> latest LTS or LTS codename (node only)
- `bun@1.2` -> latest 1.2.x
- `deno` -> latest deno

## Global Flags

- `--json` - structured JSON output (one JSON object per command/target)
- `-y, --yes` - skip confirmation prompts
- `-n, --dry-run` - preview actions without modifying disk
- `-v, --version` - print version (only effective before the command)
- `-h, --help` - print help (only effective before the command)
- `--` - stop option parsing; the next argument is taken as the command
  (or as a literal positional argument after the command)

## Commands

```
rose install, i <target...>     Install one or more runtime versions
rose uninstall, rm <target...>  Remove installed versions (or `self`)
rose use, default <target>      Set global default version
rose list, ls [runtime]         List installed versions (* = global default)
rose list-remote, lsr [target]  List available remote versions (top 25)
rose current                    Show active resolved version per runtime
rose which <tool>               Show resolved executable path for a tool
rose run <target> [args...]     Run a runtime binary ad hoc
rose exec <target> [--] <cmd>   Run any command with runtime + globals on PATH
rose pin <target>               Write .node-version / .bun-version / .deno-version
rose unpin [runtime]            Remove project pin file
rose alias [name target]        List or save a version alias
rose unalias <name>             Remove a saved alias
rose cache <dir|clean>          Print or clean cache directory
rose setup                      Create shims in bin/ and add them to your user PATH
rose update self                Update rose to the latest GitHub release
rose doctor                     Check data dir, PATH shims, and installed counts
rose version                    Print version
rose help                       Print help
```

## Shims

`rose setup` creates shims in `<data_dir>/bin/`:
`node`, `npm`, `npx`, `corepack`, `pnpm`, `yarn`, `bun`, `bunx`, `deno`.
It also installs a persistent copy of `rose` itself into `bin/`, so the
downloaded/built executable can be deleted afterwards and `rose` still
resolves via the PATH entry. `rose uninstall self` removes the data dir
and scrubs the persisted PATH entry again.

`rose setup` (and the first successful `rose install` / `rose use`) also adds
only `<data_dir>/bin` to your user `PATH` (`globals/bin` is injected into the
environment of shimmed processes at runtime, not persisted):

- Windows: user `Path` in the registry (`HKCU\Environment`), for new terminals.
- POSIX: a marker-guarded `export PATH=...` line in `~/.profile`
  (and `~/.zshrc` when that file exists).

Restart your terminal afterwards so the new `PATH` applies; a running shell
cannot be changed by a child process. For the current PowerShell terminal
only: `$env:PATH = "<data_dir>\bin;" + $env:PATH`.

Set `ROSE_SKIP_PATH_SETUP=1` to create shims without touching the user
`PATH` (used by tests/CI).

## Self-update

`rose update self` checks the latest GitHub release of `rose`
(`https://api.github.com/repos/theboyofdream/rose/releases/latest`; set
`ROSE_UPDATE_API` to a full release-metadata URL to use a mirror or test
server), compares its `tag_name` (semver, prerelease-aware) with the running
version, and exits `0` without writing when already up to date.

When a newer release exists, the platform asset
`rose-<windows|macos|linux>-<x64|arm64>[.exe]` is downloaded to
`<root>/tmp/self-update/`, verified against `SHASUMS256.txt` from the same
release, and moved into place over the running executable. On Windows the
running image is renamed to `<exe>.old` before the new image is moved in; a
leftover `.old` file is removed by the next update. If `<root>/bin` exists,
shims are refreshed to the new binary.

- `--dry-run` prints the resolved asset, URL, and destination without
  downloading or replacing anything.
- `--json` prints `{"current":"...","latest":"...","updated":"true|false"}`
  (plus `"path"` when updated); dry-run prints
  `{"dry_run":true,"current":"...","latest":"...","asset":"...","url":"...","dest":"..."}`.
- Missing target (`rose update`) or extra args -> `ROSE-E2001`; any target
  other than `self` -> `ROSE-E2002`; missing asset/checksum -> `ROSE-E3003`;
  checksum mismatch -> `ROSE-E3002`; network/HTTP failure -> `ROSE-E3004`;
  invalid release metadata/version -> `ROSE-E3001`; replacement failure ->
  `ROSE-E4002`.

Releases must publish both the platform asset and `SHASUMS256.txt` (Node-style
`<sha256>  <filename>` lines).
