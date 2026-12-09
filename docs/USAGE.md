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

- `--json` - structured JSON output
- `-y, --yes` - skip confirmation prompts
- `-n, --dry-run` - preview actions without modifying disk
- `-v, --version` - print version
- `-h, --help` - print help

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
rose setup                      Create shims in bin/ and print PATH instructions
rose doctor                     Check data dir, PATH shims, and installed counts
rose version                    Print version
rose help                       Print help
```

## Shims

Running `rose setup` creates shims in `<data_dir>/bin/`:
`node`, `npm`, `npx`, `corepack`, `pnpm`, `yarn`, `bun`, `bunx`, `deno`.

Add `<data_dir>/bin` and `<data_dir>/globals/bin` to your `PATH` to use them
directly. `rose setup` does not modify your system registry or shell profiles.
