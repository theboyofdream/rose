# rose

A fast, single-binary (< 1 MB) JS runtime and package manager version manager
for **Node, Bun, and Deno**, written in Zig.

## Features

- Single native executable (~676 KB), zero external DLLs or runtime deps.
- Manages **node**, **bun**, and **deno** (`install`, `uninstall`, `use`, `list`,
  `list-remote`, `current`, `which`, `run`, `exec`, `pin`, `unpin`, `alias`,
  `unalias`, `cache`, `setup`, `doctor`).
- Shims for `node`, `npm`, `npx`, `corepack`, `pnpm`, `yarn`, `bun`, `bunx`,
  and `deno` (`pnpm`/`yarn` route via Node/Corepack or installed globals).
- Auto-switches on project pins (`.node-version`, `.nvmrc`, `.bun-version`,
  `.deno-version`, `package.json`), falling back to global default, then latest
  installed.
- Persistent global package prefixes (`globals/`) injected automatically for
  `npm -g`, `pnpm -g`, `bun -g`, and `deno install -g`.
- Standard user-level OS storage (`%LOCALAPPDATA%\rose` on Windows,
  `~/.local/share/rose` on POSIX) -- no custom env vars needed.

## Quick Start

```sh
rose install node@20 bun@1.2 deno
rose --dry-run install node@20
rose use node@20
rose setup   # create shims and add them to your user PATH (restart terminal after)
rose list
rose list-remote node
rose pin node@20
rose run node@20 -v
rose exec node@20 -- npm -v
```

## Docs

- [docs/USAGE.md](docs/USAGE.md) - command reference and target specs
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) - design, shims, resolution, error codes
- [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) - build, E2E tests, data layout
- [docs/src-layout.md](docs/src-layout.md) - Zig source tree layout
- [docs/sessions.log](docs/sessions.log) - decisions and implementation log
