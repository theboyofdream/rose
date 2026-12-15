# rose

**One tiny binary. Every JavaScript runtime. Zero friction.**

`rose` is a fast, single-binary version manager for **Node.js, Bun, and Deno** --
written in Zig, under 1 MB, with zero runtime dependencies, on Windows, macOS,
and Linux.

Install a runtime once. Switch versions instantly. Pin them per project.
Never think about PATH, shims, or shell startup files again.

```sh
$ rose install node@20 bun@1.2 deno
Installed node@20.11.1 -> ...\rose\versions\node\20.11.1
...

$ rose use node@20
Now using node@20.11.1 (global default)

$ node -v
v20.11.1

$ rose pin node@22        # this project now auto-switches to Node 22
Pinned node -> 22 in .node-version

$ rose current
node: 22.x ...
```

## Why rose?

Managing JS runtimes usually means juggling a different tool per runtime, shell
scripts to `source`, symlink directories that need admin rights, and global
packages that vanish when you switch versions. rose replaces all of that with
one executable:

- **Node, Bun, and Deno in one tool** -- one command surface, one data dir,
  one mental model.
- **No shell hooks, no admin rights.** rose is a real binary plus plain
  executable shims. It works the same in PowerShell, cmd, bash, and zsh --
  nothing to `source`, no startup-file hacks, no symlink privileges.
- **One PATH entry.** `rose setup` adds a single directory (`bin/`, holding
  the shims) to your user PATH. Global-package folders are injected by the
  shims at runtime -- never persisted. Your PATH stays clean.
- **Project auto-switching.** Walk into a project with a `.node-version`,
  `.nvmrc`, `.bun-version`, `.deno-version`, or `package.json` pin and the
  right version is already active. Falls back to your global default, then to
  the latest installed version.
- **Globals that stick.** `npm -g`, `pnpm -g`, `bun -g`, and `deno install -g`
  packages live in persistent prefixes, injected automatically -- they survive
  version switches instead of being reinstalled per version.
- **Tiny and self-contained.** One native binary (~730 KB), no DLLs, no
  runtime, no package manager underneath. Downloads are SHA-256 verified
  before extraction.
- **Scriptable and agent-friendly.** Every command supports `--json`,
  state-changing commands support `--dry-run` previews that touch nothing on
  disk, and errors are structured (`ROSE-E2001`, ...) instead of stack traces.

### rose vs. the usual ways

| | rose | nvm | Volta |
|---|---|---|---|
| Node, Bun **and** Deno in one tool | Yes | No (Node only) | No (Node only) |
| No shell scripts to source | Yes | No | Yes |
| Per-project auto-switching | Yes | Yes (`.nvmrc`) | Yes |
| Global packages survive version switches | Yes, automatic | Manual (`--copy-packages`) | Managed by Volta |
| Single < 1 MB binary, zero deps | Yes | No | No |
| Windows, macOS, Linux | Yes | Yes* | Yes |

\* Windows support in the nvm world is the separate nvm-windows project, with
its own symlink-directory model (and admin requirements).

## Quick start

### 1. Get rose

rose ships as one executable. Build it from source (Zig 0.17):

```sh
git clone https://github.com/theboyofdream/rose.git
cd rose
zig run scripts/build.zig     # builds ReleaseSmall, verifies <= 1 MB
```

### 2. Wire up the shims

Run setup from the built/downloaded executable, wherever it is:

```sh
./zig-out/bin/rose setup      # installs a persistent rose copy + shims in bin/
```

This creates the shims **and** installs a persistent copy of `rose` itself
into `<data_dir>/bin/`, adding that single directory to your user PATH -- so
afterwards you can delete the downloaded/built executable and `rose` still
resolves. Restart your terminal, then `node`, `npm`, `npx`, `corepack`,
`pnpm`, `yarn`, `bun`, `bunx`, and `deno` all resolve through rose.

### 3. Install and switch runtimes

```sh
rose install node@20 bun@1.2 deno   # latest LTS-style resolution per spec
rose use node@20                    # set the global default
rose list                           # what's installed (* = default)
rose list-remote node               # what's available upstream
rose pin node@20                    # pin this project (.node-version)
rose current                        # what will actually run here?
rose run node@20 -v                 # run a version ad hoc
rose exec node@20 -- npm -v         # or any command, with that runtime on PATH
```

Target specs are forgiving: `node@20` (latest 20.x), `node@20.11.1` (exact),
`node@lts`, `lts/iron`, bare `deno` (latest), or a bare version like `20`
(defaults to Node, nvm-compatible).

## Features

- **Full lifecycle** for node, bun, and deno: `install`, `uninstall`, `use`,
  `list`, `list-remote`, `current`, `which`, `run`, `exec`, `pin`, `unpin`,
  `alias`, `unalias`, `cache`, `setup`, `doctor` -- install also wires shims
  and PATH automatically on first success.
- **Shims for everything:** `node`, `npm`, `npx`, `corepack`, `pnpm`, `yarn`,
  `bun`, `bunx`, `deno`. `pnpm`/`yarn` route through Corepack when not
  installed directly.
- **Automatic resolution, in order:** project pin -> global default -> latest
  installed. `rose current` shows the result, and warns when a pin names a
  version that isn't installed instead of silently falling back.
- **Aliases:** `rose alias prod node@20.11.1`, then `rose use prod`,
  `rose run prod -v` -- chains included, invalid targets rejected up front.
- **Verified downloads:** SHA-256 checksums from `SHASUMS256.txt` (Node, Bun)
  and `.sha256sum` (Deno, both Windows and POSIX formats); traversal-safe
  archive extraction (zip and tar.gz); corrupt cached indexes are detected
  and refetched rather than trusted.
- **One PATH entry, ever:** only the shim `bin/` is persisted to your user
  PATH. Runtime dirs and global prefixes stay inside rose's own data dir,
  injected at runtime instead of sprayed across your PATH. `rose setup`
  also removes the leftover second entry older versions used to add, and
  `rose doctor` flags it if present.
- **Standard storage, no env vars to configure:** `%LOCALAPPDATA%\rose` on
  Windows, `~/.local/share/rose` on POSIX. No `ROSE_HOME` needed.
- **Structured everything:** `--json` output, `--dry-run` previews,
  `ROSE-E####` error codes with actionable help text, and a `doctor` command
  that checks PATH, shims, config health, and installed versions.

## How resolution works

```
 any shimmed command (node, bun, deno, ...)
        |
        v
 project pin? (.node-version / .nvmrc / .bun-version / .deno-version /
   package.json volta+engines) -- walk up from the current directory
        |
        v
 global default (config.json) ----> matching installed version
        |
        v
 latest installed version
 then run the real binary with rose's globals injected on PATH
```

## Command cheat sheet

| Command | What it does |
|---|---|
| `rose install <target...>` | Install runtime versions (checksum-verified) |
| `rose uninstall <target...>` | Remove installed versions (or `self`) |
| `rose use <target>` | Set the global default version |
| `rose list [runtime]` | List installed versions (`*` = default) |
| `rose list-remote [target]` | List available remote versions |
| `rose current` | Show the version that will run per runtime |
| `rose which <tool>` | Show the resolved executable path |
| `rose run <target> [args...]` | Run a runtime binary ad hoc |
| `rose exec <target> -- <cmd...>` | Run any command with that runtime on PATH |
| `rose pin <target>` / `rose unpin [runtime]` | Write/remove project pin files |
| `rose alias [name target]` / `rose unalias <name>` | Save/remove version aliases |
| `rose cache <dir\|clean>` | Inspect or clear the download cache |
| `rose setup` | Create shims; persist the single shim PATH entry |
| `rose doctor` | Check PATH, shims, config, and installed versions |
| `rose --json ...` | Same commands, structured JSON output |
| `rose --dry-run ...` | Preview changes without modifying disk |

## Docs

- [docs/USAGE.md](docs/USAGE.md) - command reference and target specs
- [docs/BEHAVIOR.md](docs/BEHAVIOR.md) - storage layout, shim/PATH behavior, globals across version switches, errors
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) - design, shims, resolution, error codes
- [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) - build, E2E tests, data layout
- [docs/src-layout.md](docs/src-layout.md) - Zig source tree layout
- [docs/sessions.log](docs/sessions.log) - decisions and implementation log

## Development

```sh
zig run scripts/build.zig     # ReleaseSmall build + <= 1 MB check
zig run scripts/e2e.zig       # end-to-end tests vs. the built binary (isolated)
zig run scripts/dev.zig -- --help   # run rose in an isolated data dir
```

E2E tests run in a throwaway user-data directory with PATH modification
disabled -- they never touch your machine's real PATH or registry.
