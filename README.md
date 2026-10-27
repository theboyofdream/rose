# rose

A JavaScript runtime version manager for **Node, Bun, and Deno** in a single
executable. Volta-style runtime architecture (shims + per-project resolution)
with nvm-style commands.

Status: M0 store/CLI and the bun/deno backends are implemented. Shims,
`setup`, `doctor`, `pin`, and the TUI are still stubs; see
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Build

```sh
cargo build
cargo test
```

Windows needs Visual Studio Build Tools (MSVC). Without them, use the GNU
toolchain:

```sh
cargo +stable-x86_64-pc-windows-gnu build
```

## Quick start

```sh
rose install node@20        # or: rose install lts
rose install bun@1.2
rose install deno
rose install node@20 bun@1.2   # several targets at once; failures don't stop the rest
rose use 20                 # set the global node default
rose ls                     # installed versions
rose ls-remote 20           # available versions
rose run node --version
rose exec 20 -- node -v
```

All data lives under `ROSE_HOME` (default `~/.rose`): `versions/`, `cache/`,
`tmp/`, and `config.toml`. No install scripts, no runtime dependencies.

## Languages

User-facing text comes from `src/intl/` (English/India today; the catalog is
ready for more locales). Pick a language with:

```sh
rose --lang en-IN ls
ROSE_LANG=en-IN rose ls
```

`--lang` wins over `ROSE_LANG`, then `LC_ALL`/`LANG`, then `language` in
`config.toml`, then `en-IN`. An unknown `--lang` fails with `ROSE-E1004`.

## Docs

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) - design, shims, resolution,
  error taxonomy, milestones.
- [docs/src-layout.md](docs/src-layout.md) - source tree and module rules.
- [docs/sessions.log](docs/sessions.log) - decisions and implementation log.
