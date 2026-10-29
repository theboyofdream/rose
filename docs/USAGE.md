# Usage

Command reference for rose 0.0.1. `rose help` lists the commands;
`rose help <command>` shows that command's arguments. Build and status notes
are in [DEVELOPMENT.md](DEVELOPMENT.md).

## Command map

| command           | alias         | variations                          |
| ----------------- | ------------- | ----------------------------------- |
| `install`         | `i`           | picker, `<target>`, `<target>...`   |
| `use` / `default` | -             | picker, `<target>`                  |
| `uninstall`       | `rm`, `un`    | picker, `<target>...`, `self`       |
| `list`            | `ls`          | -                                   |
| `list-remote`     | `lsr`         | -, `[filter]`                       |
| `current`         | -             | -                                   |
| `which`           | -             | `<tool>`                            |
| `run`             | -             | `<target> [args...]`                |
| `exec`            | -             | `<target> [--] <command> [args...]` |
| `alias`           | -             | -, `<name>`, `<name> <spec>`        |
| `unalias`         | -             | `<name>`                            |
| `cache`           | -             | `dir`, `clean`                      |
| `setup`           | -             | `[--force]`                         |
| `pin`             | -             | `[specs...] [--to FILE] [--yes]`    |
| `unpin`           | -             | `[targets...] [--to FILE] [--yes]`  |
| `doctor`          | -             | -                                   |
| `ui`              | -             | -                                   |
| `help`            | -             | -, `[command]`                      |
| `version`         | -             | -                                   |
| `lang`            | -             | -, `<LOCALE>`                       |
| `dry-run`         | -             | `<command> [args...]`               |

Aliases are printed by `rose help`. Global flags: `-v`/`--version`,
`-n`/`--dry-run`, and `--json`. Every implemented state-changing
command accepts `--dry-run`; see [Dry run](#dry-run). `pin`/`unpin` accept
`node`, `bun`, `deno`, `pnpm`, `yarn`, and `npm`.

## Dry run

```sh
rose --dry-run install node@20       # -n also works
rose install node@20 --dry-run       # so does the trailing form
rose dry-run install node@20         # subcommand form
rose use 20 -n
rose uninstall node@20 -n
rose uninstall self -n
rose alias lts 20 -n
rose pin node@20 -n
rose unpin node -n
rose cache clean -n
```

Each supported command resolves its targets and prints the plan instead of
executing it:

```text
PLAN (dry run - nothing changed)
  install node@20
    version  20.19.0
    archive  node-v20.19.0-win-x64.zip
    url      https://nodejs.org/dist/v20.19.0/node-v20.19.0-win-x64.zip
    cache    miss (download required)
    dest     ~/.rose/versions/node/20.19.0
```

```text
PLAN (dry run - nothing changed)
  use 20
    version  20.19.0
    set      defaults.node  18.20.4 -> 20.19.0
    write    ~/.rose/config.json
```

```text
PLAN (dry run - nothing changed)
  cache clean
    remove   ~/.rose/cache/dist  (3 item(s), 74.1 MiB)
    remove   ~/.rose/cache/node-index.json  (1 item, 1.2 MiB)
```

```text
PLAN (dry run - nothing changed)
  pin node@20
    version  20.19.0
rose will modify:
  .nvmrc
    .nvmrc  (new) 20.19.0
    write    .nvmrc
```

Rules:

- Supported: `install`, `uninstall` (including `self`), `use`, `default`,
  `pin`, `unpin`, `alias <name> <spec>`, `unalias`, and `cache clean`.
- Nothing is written: no downloads, no unpack, no `config.json` change, and no
  index cache file. A cold index is fetched into memory only; a stale cache is
  still used when offline.
- Resolution matches the real command, so bad specs fail with the same errors
  (`ROSE-E2000`, `ROSE-E2001`). Batches keep going and still print the
  `N of M targets failed` summary.
- Pickers are skipped: a dry run needs an explicit target (`ROSE-E2000`).
- `run` and `exec` reject the flag (`ROSE-E2002`, exit 2); there is no preview
  for spawning a child. Put global flags before the subcommand when child
  arguments are involved.
- Read-only commands (`list`, `list-remote`, `current`, `which`, `cache dir`,
  `doctor`, alias listing/showing) ignore the flag and run normally.
- Plan lines go to stdout; errors stay on stderr.

## Targets

Every `<target>` uses the same grammar:

| input        | meaning                                     |
| ------------ | ------------------------------------------- |
| `node@20`    | node, highest 20.x                          |
| `node@lts`   | node, newest LTS release                    |
| `node@latest`| node, newest release                        |
| `bun@1.2`    | bun, highest 1.2.x                          |
| `deno@2.1.3` | deno, exactly 2.1.3                         |
| `node`       | node, newest available                      |
| `bun`        | bun, newest available                       |
| `20`         | node, highest 20.x (bare spec = node)       |
| `lts`        | node, newest LTS line                       |
| `lts/iron`   | node, newest iron release                   |
| `latest`     | node, newest release                        |
| `v20.11.1`   | node, exactly 20.11.1                       |

Rules:

- `@` splits runtime and version spec; the runtime name is case-insensitive.
- A bare name that is not a runtime is a node version spec.
- No semver ranges yet: `20.x`, `>=18`, `^20` are rejected.
- LTS specs apply to node only.
- `pnpm`, `yarn`, `npm`, `corepack` are rejected (`ROSE-E2000`): rose manages
  runtimes, not package managers.
- Unknown runtimes (`python@3`) are rejected (`ROSE-E2000`).

How a target resolves:

| commands                          | resolves against          |
| --------------------------------- | ------------------------- |
| `install`                         | remote index              |
| `use`, `uninstall`, `run`, `exec` | installed versions first  |

- `lts`, `lts/*` pick the newest **installed** LTS release; `lts/iron` the
  newest installed release from that line.
- `latest` picks the newest **installed** release.
- `20`, `20.11`, `v20.11.1` match installed versions.
- When nothing installed matches, the remote index is consulted only to name
  the exact version in the `ROSE-E4001` install hint.
- This matches nvm: `nvm install` goes remote, `nvm use` stays local.

## install

```sh
rose install                       # interactive picker (terminal on stdin)
rose install node@20               # highest 20.x
rose install lts/iron
rose install bun@1.2
rose install deno
rose install node@20 bun@1.2 deno  # batch
```

- A bare `rose install` asks for runtime, version filter, and confirmation.
  In a pipe or CI it fails with `ROSE-E2000`; pass a target instead.
- Targets run in order; one failure does not stop the rest. A final
  `N of M targets failed` summary is printed and the exit code is 1.
- An already-installed version prints "already installed" and counts as a
  success.
- Archives are cached in `cache/dist` and reused; every archive is checksum
  verified before unpacking.
- Progress and install lines go to stderr.

## use / default

```sh
rose use 20          # global node default -> highest installed 20.x
rose use bun@1.2
rose use bun         # highest installed bun
rose use             # interactive picker
rose default 20      # exact synonym of use
```

- Writes `defaults` in `config.json`, one value per runtime.
- The chosen version must already be installed; otherwise `ROSE-E4001` with
  an `rose install ...` hint.
- The highest installed match wins, including `lts`, `lts/*`, `lts/iron`, and
  `latest` (nvm-compatible: `use` never picks a newer remote release).
- The remote index is only consulted when nothing installed matches, to name
  the version in the error hint.
- Bare runtime (`rose use node`) means highest installed.
- No automatic install.

## uninstall

```sh
rose uninstall                    # picker: installed runtimes + versions
rose uninstall node@20            # highest installed 20.x
rose uninstall node@20 bun@1.2    # batch
rose uninstall self               # remove rose + everything in ROSE_HOME
rose uninstall self --yes         # non-interactive
rose uninstall self --dry-run     # print what would be removed
```

- Bare `rose uninstall` picks from **installed** versions only: runtime menu,
  then a numbered version list (`*` marks the default, blank picks the
  newest). Pipes/CI fail with `ROSE-E2000`; pass a target there.
- Each target resolves to the highest matching installed version:
  `node@lts` removes the newest installed LTS, `node@latest` the newest
  installed release.
- Failures continue the batch; exit code 1 when any target failed.
- Windows in-use files are retried 3 times, then `ROSE-E4002`.
- The default is not cleared: `list` and `current` will flag it as missing.

`self`:

- `self` must be the only target. It removes the whole `ROSE_HOME`: installed
  versions, cache, tmp, shims, `bin/rose.exe`/`nvm.exe` when present, and
  `config.json`.
- It prints the directory and installed-version count, then asks
  `Continue? [y/N]`. Declining prints `Nothing changed.`; a non-terminal
  without `--yes` fails with `ROSE-E2002`.
- The binary is removed only when it lives inside `ROSE_HOME`. A binary
  elsewhere (a dev build or a package-manager install) is left in place and
  named in the output; delete it yourself.
- On Windows the running binary cannot be deleted in place: everything else
  is removed now and a detached `cmd` removes the remaining directory after
  this process exits.
- PATH is not edited: `rose setup` is still a stub. If you added
  `ROSE_HOME\bin` to PATH manually, remove that entry yourself.
- `self` refuses to run when `ROSE_HOME` is a filesystem root, your user home,
  or the current directory (`ROSE-E4999`).

## list / current / which

```sh
rose list              # node:  v20.19.0 *  v18.20.4
rose current           # defaults per runtime + installed state
rose which node        # absolute path for the default node
rose which npm
```

`list`:

- One line per runtime, newest first; `*` marks the configured default.
- A configured but removed default shows `(default vX not installed)`.
- Nothing installed anywhere shows `(nothing installed - try: rose install lts)`.

`current`:

- Prints each configured default, flagged when its version dir is gone.
- Exits 1 with a help block when no default is configured.

`which`:

- Prints the absolute path for `node`, `npm`, `npx`, `bun`, `bunx`, or `deno`.
- Uses the configured default only; it errors when the default is missing or
  not installed.
- Unknown tools fail with `ROSE-E2000`.

## list-remote

```sh
rose list-remote              # full node index (alias: rose lsr)
rose lsr 20                   # short alias: node 20.x
rose list-remote 20.11        # node 20.11.x
rose list-remote v20.11.1     # one node release
rose list-remote lts          # accepted; prints the full index for now
rose list-remote lts/iron     # one node LTS line
rose list-remote bun          # full bun index
rose list-remote bun@1.2      # bun 1.2.x
rose list-remote deno@2       # deno 2.x
```

- Output is `v<version> (lts/<name>)   <date>`, newest first.
- An empty filter prints the whole node index.
- No match fails with `ROSE-E2001`.
- The index is cached for 24 hours under `cache/`; a failed refresh falls back
  to the stale cache with a warning.

## run

```sh
rose run node@20 --version
rose run node@20 script.js
rose run bun@1.2 index.ts
rose run deno@2 eval "1+1"
rose run node                 # configured default node
```

- Runs only the runtime's primary binary (`node`, `bun`, `deno`).
- Everything after the target is passed to the child verbatim; `--` is
  optional.
- A bare runtime means the configured default; an explicit spec prefers the
  highest installed match, including `lts` and `latest`.
- `npm`, `npx`, `bunx` are not run targets; use
  `rose exec <target> -- npm ...` instead.
- The child's exit code is forwarded.

## exec

```sh
rose exec 20 -- node -v
rose exec 20 -- npm --version
rose exec bun@1.2 -- bun test
rose exec deno -- deno run main.ts
```

- Prepends that version's bin directory to `PATH`, so sibling tools (`npm`,
  `npx`, `bunx`) resolve to the same version.
- Targets resolve like `run`: installed-first, including `lts`/`latest`.
- The version must be installed (`ROSE-E4001` otherwise).
- A missing command fails with `ROSE-E2000`.
- The child's exit code is forwarded.

## alias / unalias

```sh
rose alias               # list all aliases
rose alias lts 20        # create or overwrite
rose alias lts           # show one
rose unalias lts         # delete
```

- Aliases live in `config.json` under `aliases`.
- Names and specs are stored as plain strings; no validation.
- Setting or removing an alias is silent on success.
- Aliases are not expanded by `install`/`use`/`run` yet; they are stored for
  the nvm-compatible flow that lands with the shims.

## cache

```sh
rose cache dir      # print <ROSE_HOME>/cache
rose cache clean    # remove downloaded archives, tmp staging, index caches
```

`clean` prints how many items (directories/files) were removed.

## Language

```sh
rose lang                # print the saved language
rose lang en             # activate and save `en`
```

- The language is saved in `config.json`; there are no language environment
  variables.
- Invalid tags fail with `ROSE-E1004` (exit 1) and leave the saved value
  untouched.
- `en` is the default and canonical tag supported today.

## pin / unpin

```sh
rose pin node@20.11.1          # package.json engines.node
rose pin bun@1.2               # .bun-version
rose pin deno@2                # .deno-version
rose pin pnpm@9.15.4           # package.json packageManager
rose pin node@20 pnpm@9        # several specs in one transaction
rose pin node@20 --to .nvmrc   # force a destination file
rose pin node@20 --yes         # skip the consent prompt
rose pin node@20 --dry-run     # print the diff, write nothing
rose unpin node                # remove what pin wrote
rose unpin pnpm
rose unpin node --to .nvmrc    # disambiguate when several files declare it
```

- Specs: `node@<spec>`, `bun@<spec>`, `deno@<spec>`, and
  `pnpm@<version>`, `yarn@<version>`, `npm@<version>`.
- Only one of pnpm/yarn/npm can be pinned at a time: `packageManager` holds
  one value.
- Runtime specs resolve to an exact version; package-manager versions are
  written as given.
- Pin updates the project's existing selection file first:
  - node: `.nvmrc` > `.node-version` > `.tool-versions` >
    `package.json:engines.node`
  - bun: `.bun-version` > `.tool-versions` (bun entry)
  - deno: `.deno-version` > `.tool-versions` (deno entry)
  - pnpm/yarn/npm: `package.json:packageManager`
- With no selection file, node uses `package.json` when present, else creates
  `.nvmrc`; bun/deno create `.bun-version`/`.deno-version`.
- It prints the exact diff and asks before writing. `--yes` skips the prompt;
  declining writes nothing; a non-terminal without `--yes` is an error.
- JSON edits preserve formatting and key order; writes are atomic.
- `unpin <target>` removes only exact version pins. If several files declare
  the target, pass `--to FILE`; non-exact values are left alone.

## setup

```sh
rose setup [--force]              # deploy shims into <ROSE_HOME>/bin and verify PATH
```

Copies runtime executable shims (`node.exe`, `npm.exe`, `npx.exe`, `bun.exe`, `bunx.exe`, `deno.exe`) into `<ROSE_HOME>/bin` and verifies if `<ROSE_HOME>/bin` is present on the user's `PATH`.

## doctor

```sh
rose doctor                       # inspect environment, shims, and foreign managers
```

Inspects `ROSE_HOME`, checks PATH shims, verifies whether foreign node binaries shadow Rose shims, detects foreign version managers (nvm-windows, Volta, fnm), and lists installed runtimes.

## ui

```sh
rose ui                           # launch interactive TUI dashboard
```

Launches the interactive FTXUI dashboard (also launched by bare `rose` in interactive terminals).

## Saved state

`<ROSE_HOME>/config.json` (default `~/.rose/config.json`):

```json
{
  "language": "en",
  "defaults": {
    "node": "20.19.0"
  },
  "aliases": {
    "lts": "20"
  }
}
```

Data directories: `versions/<runtime>/<version>/`, `cache/dist/`,
`cache/<runtime>-index.json`, `tmp/`.

## Environment

| variable             | effect                                   |
| -------------------- | ---------------------------------------- |
| `ROSE_HOME`          | data directory (default `~/.rose`)       |
| `ROSE_NODE_MIRROR`   | node dist base URL instead of nodejs.org |
| `HTTPS_PROXY`, `HTTP_PROXY`, `ALL_PROXY` | outbound proxy (lowercase accepted) |

No language environment variables exist.

## Known gaps

- Aliases are stored but not expanded by target specs.
- `list-remote lts`, `lts/*`, and `latest` print the whole index; only
  `lts/<name>` filters by line.

## Exit codes

| code    | meaning                                             |
| ------- | --------------------------------------------------- |
| `0`     | success                                             |
| `1`     | command failure, including a partial batch          |
| `2`     | CLI usage error, unsupported `--dry-run`, or unsupported `--lang` |
| child   | `run`/`exec` forward the child process exit code    |

Failures render rustc-style:

```text
error[ROSE-E2000]: `banana` is not a valid version spec
  |
  |  accepted: 20 | 20.11 | 20.11.1 | v20.11.1 | lts | lts/<name> | latest | node
  |
  help:
    1. run `rose list-remote` to see available versions
```

Common IDs: `ROSE-E1004` language, `ROSE-E2000` bad spec, `ROSE-E2001` no
match, `ROSE-E2002` unsupported command/flag, `ROSE-E3001` index unavailable,
`ROSE-E3002` checksum mismatch, `ROSE-E3003` download failed, `ROSE-E3004`
network, `ROSE-E4001` not installed, `ROSE-E4002` files in use, `ROSE-E4999`
store/fs.
