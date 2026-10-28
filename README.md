# rose

A JavaScript runtime version manager for **Node, Bun, and Deno** in a single
executable. Volta-style runtime architecture with nvm-style commands.

## Features

- One executable for node, bun, and deno - no install scripts, no runtime
  dependencies, no shell hooks.
- nvm-style commands: `install`/`i`, `use`, `uninstall`/`rm`/`un`,
  `list`/`ls`, `list-remote`/`ls-remote`, `current`, `which`, `run`, `exec`,
  `alias`.
- Project pinning: `pin`/`unpin` write the selected version into the project's
  own config with a diff and explicit consent.
- Self-uninstall: `rose uninstall self` removes the binary and everything in
  `ROSE_HOME`, after a confirmation.
- Batch targets: `rose install node@20 bun@1.2`; a failure does not stop the
  rest.
- `--dry-run` previews installs, removals, config writes, and cache cleanup
  without downloading or changing anything.
- Global defaults per runtime, using the same resolution rules for every tool.
- Interface language saved in rose's own config - no environment variables.
- Cross-platform: Windows, macOS, and Linux.

## Quick start

```sh
rose install node@20        # or: rose install lts
rose install bun@1.2
rose install deno
rose install node@20 bun@1.2   # several targets at once
rose --dry-run install node@24  # preview: no download, no writes
rose use 20                 # set the global node default
rose pin node@20.11.1       # write it into the project, after a diff
rose unpin node             # remove what pin wrote
rose list                   # installed versions
rose list-remote 20         # available versions
rose run node --version
rose exec 20 -- node -v
```

State lives in one `ROSE_HOME` directory (default `~/.rose`).
Every command and variation is listed in [docs/USAGE.md](docs/USAGE.md).

Status: early development. See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for
build steps and what is still in progress.

## Docs

- [docs/USAGE.md](docs/USAGE.md) - command reference, targets, exit codes
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) - design, shims, resolution,
  error taxonomy, milestones
- [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) - build, status, data layout,
  language
- [docs/src-layout.md](docs/src-layout.md) - source tree and module rules
- [docs/sessions.log](docs/sessions.log) - decisions and implementation log
