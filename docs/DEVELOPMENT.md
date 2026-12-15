# Development

Contributor notes for rose.

## Status

Zig 0.17.0 single-binary implementation (< 1 MB, zero external DLLs).
Uses native Windows WinHTTP for TLS/OS certs on Windows and `std.http.Client` on POSIX.
All core CLI commands (`install`, `uninstall`, `use`, `list`, `list-remote`, `current`, `which`, `run`, `exec`, `pin`, `unpin`, `alias`, `unalias`, `cache`, `setup`, `doctor`, `version`, `help`) and shims (`node`, `npm`, `npx`, `corepack`, `pnpm`, `yarn`, `bun`, `bunx`, `deno`) are implemented.

## Build & E2E Tests

```sh
# Build release binary (<= 1 MB) -> zig-out/bin/rose.exe
zig run scripts/build.zig

# Run E2E tests against the built binary (isolated temp data dir)
zig run scripts/e2e.zig
# E2E/dev scripts set ROSE_SKIP_PATH_SETUP=1 so tests never modify the host PATH

# Run dev command in an isolated temp data dir
zig run scripts/dev.zig -- --help
```

## Data Layout

No `ROSE_HOME` env var is required. Standard user-level OS directories are used:
- Windows: `%LOCALAPPDATA%\rose\` (`versions/`, `globals/`, `bin/`, `cache/`, `tmp/`, `config.json`)
- POSIX: `$XDG_DATA_HOME/rose/` or `~/.local/share/rose/`
