# Source layout

rose is one crate and one executable. Modules are compile-time boundaries,
not packages. Keep dependencies pointing downward: `commands` -> `runtimes`
-> `common`/`platforms`. Nothing below `commands` prints CLI help or parses
argv.

```
src/
|- main.rs                 # entry point: argv[0] alias + command dispatch
|- cli.rs                  # clap schema only (no logic)
|- constants.rs            # compile-time constants
|- commands/               # one module per user-facing command
|  |- mod.rs
|  |- alias.rs             # alias + unalias
|  |- cache.rs             # cache dir + clean
|  |- current.rs
|  |- doctor.rs            # stub until M1/M4
|  |- exec.rs
|  |- install.rs
|  |- list.rs
|  |- list_remote.rs
|  |- picker.rs            # interactive install/use selection
|  |- pin.rs               # pin + unpin (project writes, consent-gated)
|  |- run.rs
|  |- setup.rs             # stub until M1
|  |- ui.rs                # stub until M5
|  |- uninstall.rs          # uninstall versions + `self`
|  |- use_.rs              # `use` + `default` (keyword-safe module name)
|  |- util.rs              # report/spawn_forward/todo_cmd
|  `- which.rs
|- common/                 # reusable, command-agnostic helpers
|  |- mod.rs
|  |- checksum.rs          # sha256 + distro checksum formats
|  |- config.rs            # <ROSE_HOME>/config.toml
|  |- errors.rs            # ROSE-Exxxx taxonomy + rendering
|  |- fs.rs                # zip/tar.gz unpacking
|  |- json_edit.rs         # format-preserving JSON field edits
|  |- net.rs               # HTTP agent, proxy, download, fetch
|  `- paths.rs             # <ROSE_HOME> layout
|- intl/                   # user-facing strings + locale resolution
|  |- mod.rs               # Lang, Key, init/active/t/render + `tf!`
|  `- en_in.rs             # English (India) catalog
|- platforms/              # OS facts + distribution channels
|  |- mod.rs               # compile-time OS selection
|  |- win32.rs             # Windows
|  |- darwin.rs            # macOS
|  |- linux.rs             # Linux (distro families not distinguished)
|  `- github.rs            # GitHub releases (bun/deno)
`- runtimes/               # runtime model, backends, install/selection
   |- mod.rs               # Backend trait + shared install flow
   |- model.rs             # Runtime enum, tools, layout, capabilities
   |- selection.rs         # installed-preferred + run/exec resolution
   |- spec.rs              # target/version parsing + index resolution
   |- index_cache.rs       # 24h cache + stale fallback + GitHub mapping
   |- node/mod.rs          # nodejs.org backend
   |- bun/mod.rs           # oven-sh/bun backend
   `- deno/mod.rs          # denoland/deno backend
```

## Rules

- `commands/`: user-facing behavior only. One CLI command family per file.
  A command module may print, prompt, and return a `Result<()>`; reusable
  logic goes one layer down.
- `runtimes/`: everything about runtimes and versions. New runtime = new
  `runtimes/<name>/mod.rs` implementing `Backend`, plus a `Runtime` variant.
  The backend map in `runtimes/mod.rs` is the only place that wires them.
  `runtimes/model.rs` owns per-runtime layout (`versions_dir`, `version_dir`,
  `tool_path`, `index_cache_path`, `version_path_dirs`) and capabilities
  (`tools`, `primary_tool`, `supports_lts`). `common/paths.rs` owns only the
  shared `ROSE_HOME` layout (`home`, `bin`, `cache`, `dist`, `tmp`, `config`).
  Menus and pickers iterate `Runtime::ALL`; do not hardcode runtime lists.
- `platforms/`: only OS/arch facts and distribution channels. Add a new OS
  file and a `#[cfg(target_os = "...")]` arm in `mod.rs`. Linux distro
  families are intentionally one module until an asset actually differs.
- `common/`: reusable helpers with no CLI knowledge. If a helper starts
  needing `clap` or command output, it belongs in `commands/`.
- `intl/`: every user-facing string. Add a locale by adding a `Lang` variant,
  a catalog module, and a `t()` arm. The catalog match is exhaustive, so the
  compiler lists missing keys. Use `t(Key::...)` for static text and
  `tf!(Key::..., name = value)` for templates.
- `cli.rs` and `main.rs`: schema and dispatch only. Adding a command touches
  `cli.rs`, `commands/mod.rs`, `main.rs`, and one new command module.
- Files are ASCII. Docs are ASCII. No prose literals in `commands/`,
  `runtimes/`, `common/`, or `platforms/` - route them through `intl/`.

## Language

The language is a saved setting in `config.toml`, not a per-run flag and not an
environment variable:

```sh
rose --lang en-IN      # validate + save, then exit
rose --lang en-IN list # save, then run the command
```

Startup order: `config.toml` `language` > `en-IN`. `--lang` is strict (unknown
tag = ROSE-E1004, saved value unchanged); a stored tag that no longer parses
falls back to `en-IN` silently. `--lang` is pre-scanned, so `rose --lang <tag>
help` renders in that language (help never writes config: only a real run
saves the tag). Only `en-IN` ships today; the catalog is ready for more.

```toml
# ~/.rose/config.toml
language = "en-IN"
```

## Build

Build and test commands live in [DEVELOPMENT.md](DEVELOPMENT.md).
