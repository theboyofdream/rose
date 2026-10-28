# Development

Contributor notes for rose. User-facing usage is in [USAGE.md](USAGE.md); the
pitch and quick start are in [README.md](../README.md); the design is in
[ARCHITECTURE.md](ARCHITECTURE.md).

## Status

M0 store/CLI and the bun/deno backends are implemented. Shims, `setup`,
`doctor`, and the TUI are still stubs; `pin`/`unpin` are implemented. See
[ARCHITECTURE.md](ARCHITECTURE.md) section 10 for the milestone map.

## Build

```sh
cargo build
cargo test
```

Windows needs Visual Studio Build Tools (MSVC). Without them, use the GNU
toolchain for both build and test:

```sh
cargo +stable-x86_64-pc-windows-gnu build
cargo +stable-x86_64-pc-windows-gnu test --all-targets
```

Commits are checked with warnings denied:

```sh
RUSTFLAGS=-D warnings cargo check --all-targets
```

## Data layout

All state lives under `ROSE_HOME` (default `~/.rose`): `versions/`, `cache/`,
`tmp/`, and `config.toml`. No install scripts, no runtime dependencies.

## Language

The interface language is a saved setting in `<ROSE_HOME>/config.toml`; there
are no language environment variables. Set it once and every later run uses
it:

```sh
rose --lang en-IN      # save en-IN, no subcommand needed
rose --lang en-IN list # save, then run `list`
```

Any use of `--lang` is saved (canonical tag: `en-US` is stored as `en-IN`).
Startup reads the saved `language` and falls back to `en-IN`. An unknown tag
fails with `ROSE-E1004` and leaves the saved value untouched. `rose --lang
<tag> help` renders in the given tag but does not save it.

Only `en-IN` ships today; [src-layout.md](src-layout.md#language) explains how
to add a locale.
