# rose - Architecture Plan

A JavaScript-runtime version manager - **Node, Bun, and Deno** - that combines
**Volta's runtime architecture** (shims + exec-time resolution -> true automatic
per-project switching, no shell hooks) with **nvm's command-line DX**
(`rose install 20`, `rose list`, `rose use`, ...).

The binary answers to **both `rose` and `nvm`** - same tool, same commands
(section 5.1). Existing nvm muscle memory works as-is.

Project constraint: rose **reads** the config files projects already have
(`.nvmrc`, `.node-version`, `.bun-version`, `.tool-versions`, `package.json`). It
never adds new config keys of its own, and the only write into a project is the
explicit, user-confirmed `rose pin` (section 6.1).

---

## 1. Design pillars

| Pillar | Meaning |
|---|---|
| **Auto-switch at exec time** | Version selection happens inside the shim, per invocation, based on CWD. No `nvm use` required, no shell profile hooks, works in every shell/IDE/task runner identically. (Borrowed from Volta.) |
| **Passthrough execution** | Shims are dumb re-executors. They pick a Node version and exec the real binary with identical argv/env. They never interpret commands, wrap lifecycle scripts, inject environment, or sit between parent and child processes. (Anti-Volta - this is the pnpm fix.) |
| **Never touch package managers at runtime** | rose shims **only** `node`, `npm`, `npx`. It never shims `pnpm`, `yarn`, `corepack`, never fetches a package manager on demand, never intercepts `npm i -g`. Package managers do whatever corepack/pnpm already do. |
| **Read-only toward projects - except explicit pin** | rose never writes to project files as a side effect. The *only* code path allowed to write into a project is `rose pin`, which requires explicit consent (section 6.1) and writes only standard fields other tools already understand. |
| **Every JS runtime** | Node, Bun, Deno share one shim/resolver machinery with per-runtime distro backends and selection files. Adding a runtime never means adding a new interception layer - only a new passthrough target. |
| **Fail loud, fail with a fix** | Environment problems (PATH collisions, a shadowing install, permission issues) are **hard errors** with an error ID, the offending PATH entry, and the exact remediation steps - never silent workarounds that leave the user on the wrong runtime (section 6.3). |
| **Terminal UI where it pays** | Interactive flows - version pickers, the pin diff/consent screen, doctor diagnostics, a dashboard - use **ratatui**. The shim hot path never links UI code, plain-text output remains the default for pipes/CI, and non-TTY runs degrade gracefully to text (section 6.4). |
| **nvm DX, volta internals** | Verb names and mental model come from nvm (`install/use/ls/ls-remote/alias/run/exec/which/pin`), and the tool is invocable as `nvm` as well as `rose`. Underneath, resolution is volta-style shims. |
| **Windows first-class** | Not a port. PATH/PATHEXT semantics, admin-less install, hardlinks instead of symlinks, in-use-file handling are core design inputs. |

---

## 2. Lessons from Volta's failures (what we explicitly avoid)

Volta is now end-of-maintenance (Nov 2025). Its breakages came from *ambition beyond
version selection*:

1. **Wrapping package managers with its own runner.** Volta's shim had special-case
   `run`-module logic for `npm`/`yarn`/`pnpm` (and only pnpm support was still an open
   issue after years - volta-cli#737). Its JS wrapper re-parsed manifests and injected
   its own execution context, which diverged from real package-manager behavior.
2. **Colliding with corepack.** `corepack enable` wrote shims for `yarn`/`pnpm` that
   Volta had already shadowed, so `packageManager:` in `package.json` silently did the
   wrong thing (volta-cli#987, #1200).
3. **Intercepting `npm i -g`.** Globals were relocated into Volta's internal image dirs
   and pinned to a Node version, surprising users and diverging from npm semantics.
4. **Writing project config silently.** `volta pin node@20` wrote a `volta:` section
   into `package.json` without consent-style flow. Projects got coupled to the manager.

**rose rules derived from these:**

- Shims exist for a fixed, known set of *runtime* tools only: `node`, `npm`, `npx`,
  `bun`, `bunx`, `deno`. Never a package manager, never a global package, never
  "whatever is in node_modules" - the set grows only when a runtime is added.
- `npm`/`npx` shims are byte-for-byte *what npm's own launcher does* (spawn
  `node npm-cli.js`), just choosing which Node runs it.
- Global installs behave like stock npm into the active Node version's prefix
  (nvm semantics) - predictable, documented, never intercepted.
- If we detect corepack-created shims earlier on PATH, `rose doctor` warns; we never
  shadow or delete them.
- Project writes happen only via `rose pin`, with a diff + yes/no confirmation shown
  to the user before anything is modified (section 6.1). Every other command is read-only
  toward the project.

Why passthrough is *sufficient* for consistency: when `npm run build` spawns a child
`node`, the child is resolved via PATH -> hits our `node` shim -> gets the project's
version. So lifecycle scripts stay version-consistent **without** Volta's runner,
because the OS does the resolution for us. Volta wrapped npm because its global-bin
shims didn't participate in project resolution; ours all do.

---

## 3. Technology choice

**Rust, single static binary.** Reasons:

- Shim latency *is* the product. Every `node` invocation pays shim startup. Rust
  (~1-3 ms cold) keeps shims invisible; Go is acceptable, Node/bash shims are not.
- No runtime dependencies on the very Node versions being managed (survives
  corrupted/self-upgrading Node installs).
- Same rationale Volta had; we keep the good part.
- Cross-compiles cleanly for `x86_64/aarch64` x `windows/linux/macOS`.
- First-class TUI stack: `ratatui` + `crossterm` are mature, cross-platform
  (Windows Terminal/conhost included), and live in a dedicated module behind a
  feature flag so the
  shim dispatch path never links UI code - shim startup stays dependency-free.

---

## 4. Layout on disk

```
%ROSE_HOME%\                       (default: ~\.rose, overridable via ROSE_HOME)
|- bin\                            # shims + rose.exe - THE ONLY PATH ENTRY
|  |- rose.exe                     # the real binary
|  |- nvm.exe                      # alias hardlink - both names work (section 5.1)
|  |- node.exe                     # shim (hardlink/copy of the dispatch binary)
|  |- npm.exe, npm.cmd             # shim (+ .cmd stub for tools that exec npm.cmd)
|  |- npx.exe, npx.cmd
|  |- bun.exe, bunx.exe            # shim
|  `- deno.exe                     # shim
|- versions\
|  |- node\
|  |  |- 22.14.0\                  # full stock dist layout, untouched
|  |  |  |- node.exe
|  |  |  |- npm.cmd, npx.cmd       # stock launchers, never modified
|  |  |  `- node_modules\npm\      # stock npm - global prefix for this version
|  |  `- 20.18.1\
|  |- bun\
|  |  `- 1.2.10\                   # single static binary (+ companion tools)
|  `- deno\
|     `- 2.1.4\                    # single static binary
|- cache\
|  |- node-index.json              # nodejs.org dist index (TTL 24h, offline-safe)
|  |- bun-index.json               # GitHub releases index (per-runtime cache)
|  |- deno-index.json
|  `- dist\                        # downloaded archives before unpack
|- tmp\                            # staging for atomic installs
`- config.toml                     # per-runtime default versions, mirror, proxy
```

Properties:

- **Version dirs are stock, read-only in spirit.** rose never modifies a downloaded
  Node distribution (no patching npm, no wrapper scripts inside - unlike Volta).
- **npm globals live inside each version's prefix** (`...\22.14.0\node_modules`) - same
  as nvm. Switching versions switches globals. Documented, expected, honest.
- **One PATH entry** (`%ROSE_HOME%\bin`) added to the *user* PATH (never system), by
  `rose setup` (idempotent).

---

## 5. The shim (the core mechanism)

### 5.1 Dispatch

One binary, busybox-style: `argv[0]` basename selects mode. The same binary
installed as `node.exe` behaves as the node shim, as `bun.exe` behaves as the bun
shim, and as `nvm.exe` behaves as the full CLI - **`rose` and `nvm` are aliases of
one tool**, created as hardlinks/copies by `rose setup` so nvm users keep their
muscle memory. On Windows, shims are **hardlinks or copies** (symlinks need
admin/dev-mode); on Unix, symlinks to one shim binary.

The shim set is a **fixed, known list** - the safety property that keeps us out of
Volta's runner business. It grows only when a *runtime* is added, never
per-package-manager or per-global-package:

```
node   -> resolve(CWD) -> exec versions\node\<v>\node.exe <argv...>   (pure passthrough)
npm    -> resolve(CWD) -> exec versions\node\<v>\node.exe
                          versions\node\<v>\node_modules\npm\bin\npm-cli.js <argv...>
npx    -> same shape, npx-cli.js
bun    -> resolve(CWD) -> exec versions\bun\<v>\bun.exe <argv...>     (pure passthrough)
bunx   -> exec the bun dist's own bunx entry (bun dispatches on argv[0]); shim
         forwards argv[0] as "bunx" so bun's internal dispatch stays stock
deno   -> resolve(CWD) -> exec versions\deno\<v>\deno.exe <argv...>   (pure passthrough)
```

Also emit `npm.cmd`/`npx.cmd` batch stubs (two lines, calling the shim exe) because
Windows tools sometimes invoke `npm.cmd` *by exact name*, which PATH search for
`npm.exe` won't satisfy.

### 5.2 Resolution algorithm (run on every shim invocation)

```
1. dir = CWD; walk up to filesystem root:
     first directory containing any selection file wins   (nearest file wins)
2. Within that directory, per-runtime precedence (each runtime resolves
   independently; a project can pin node AND bun AND deno):

     runtime | selection files, highest first
     --------+-----------------------------------------------------------
     node    | .nvmrc > .node-version > .tool-versions > package.json
             |   package.json inside itself: volta.node (legacy, read-only)
             |                                > engines.node
     bun     | .bun-version > .tool-versions > package.json*
     deno    | .deno-version > .tool-versions
     * bun runs npm projects too; if no bun-specific file exists, the bun
       shim uses bun's default (never silently inherits the node pin -
       a project pinning node 20 says nothing about which bun it wants)

   `.tool-versions` (asdf format) is parsed for any runtime:
       nodejs 20.11.1 / bun 1.2.10 / deno 2.1.4
3. Parse the spec:
     exact ("v20.11.1", "20", "1.2")    -> that version (install-on-demand, section 5.4)
     lts/*, lts/iron, node, latest      -> node-only, resolved against cached
                                          dist index
     semver range (">=18 <21", "~20")   -> highest INSTALLED match;
                                          else highest available + prompt
4. No selection file found -> that runtime's default from config.toml
   (set by `rose use <spec>`, e.g. `rose use bun@1.2`), else the only
   installed version, else instructive error.
5. Version not installed -> fail fast with the exact command to run:
     "This project wants Node 20.11.1 (.nvmrc). Run: rose install 20.11.1"
   Opt-in auto-install via config.toml (`auto_install = true`) - never default-on.
```

Notes:

- Walking up is ~10 `stat` calls; **no resolution cache** in v1 - caching is a
  correctness hazard (Volta's session cache caused stale-version bugs) and
  unnecessary at this cost.
- `engines.node` is *advisory* by default (warning on mismatch), strict only if the
  project's own `.npmrc` has `engine-strict=true` - mirroring npm's behavior, since
  engines is npm's field, not ours.
- Reading `volta.node` is a courtesy for projects previously pinned with Volta so
  rose is a drop-in; rose itself never writes a `volta:` section.

### 5.3 Environment passthrough contract

The shim is allowed to change **exactly one thing**: which Node binary runs.
Everything else - argv, stdio, cwd, env vars (except setting `npm_config_prefix` for
the npm shim so globals land in the version dir) - is forwarded untouched. No
`NODE_ENV`, no `NODE_OPTIONS` injection, no `PATH` rewriting of the child. If a bug
report can't be reproduced with stock npm+node, it's our bug.

### 5.4 Install-on-demand (volta's best idea, kept but safe)

`rose install 20.11.1`:

1. Download from nodejs.org (or `ROSE_NODE_MIRROR`) -> `tmp/` staging
2. Verify SHA256 against signed `SHASUMS256.txt`
3. Unpack -> `tmp/...` -> **atomic rename** into `versions/node/20.11.1/`
4. Concurrent/racing installs: second renamer sees the dir exists and wins-nothing
   gracefully. A crash mid-install leaves only `tmp/` residue (GC'd next run).

Shims may trigger this in `auto_install` mode but still **fail closed** by default.

---

## 6. CLI (nvm-flavored DX)

```
rose install <spec>...     # node:  20 | 20.11 | lts/iron | lts/* | latest  (alias: rose i)
rose install bun@1.2       # bun / deno use runtime-qualified specs:
rose install deno@latest   #   bare spec => node, `<runtime>@<spec>` => that runtime
                           # several specs = batch; a failure does not stop the rest
                           # (exit 1 if any target failed)
rose use <spec>            # switch the GLOBAL default version (nvm semantics) - section 6.2
rose use bun@1.2           # per-runtime: `rose use bun@1` sets bun's default
rose pin [node@<spec>] [bun@<spec>] [deno@<spec>] [pnpm@<spec>]...
                           # write the version into the project's own config,
                           # with explicit consent - section 6.1
rose default <spec>        # synonym of `use` (explicit intent, scriptable, --yes)
rose list                  # installed, grouped by runtime (marks: default *, project ->)
                           # alias: rose ls
rose list-remote [runtime@spec]  # alias: rose lsr
rose current               # what a shim would resolve to right now (all runtimes)
rose which <tool>          # absolute path that would be executed
rose run <spec> [args]     # run node of a given version ad hoc
rose exec <spec> -- <cmd>  # run any command with that version's bin on PATH
rose uninstall [spec]... # bare = picker of installed versions
                           # aliases: rose rm, rose un
                           # several specs = batch; same continue-on-error rules
rose uninstall self        # remove rose + all data in ROSE_HOME (consent-gated)
rose alias [name] [spec] / rose unalias <name>
rose cache dir|clean
rose setup                 # install/refresh shims + PATH (idempotent, prints diff)
rose doctor                # PATH order, shim integrity, corepack conflicts, mirrors
rose (interactive TTY)    # full-screen TUI dashboard (when run bare without args) - section 6.4
rose help [command]        # command reference
rose version               # same as -v/--version
rose lang [LOCALE]         # show or save the interface language
rose dry-run <cmd>...      # same as --dry-run
```

Interactive pickers: `rose use` / `rose install` / `rose uninstall` / `rose pin`
with **no spec** open a version picker instead of erroring (section 6.4).
`-n`/`--dry-run` prints the plan for implemented state-changing commands and
touches nothing (USAGE.md "Dry run"); read-only commands ignore it.
Resolution: `install` uses the remote index; `use`/`uninstall`/`run`/`exec`
prefer installed versions, including LTS/latest lines (nvm behavior).
`nvm <anything>`
behaves identically to `rose <anything>` - the alias exists for nvm users, and
`nvm doctor` is the same doctor. If a *different* `nvm` (e.g. nvm-windows) already
owns that name, setup fails loudly with the collision error below rather than
silently shadowing it.

Philosophy carried from Volta: **silence is a feature.** Shims never print anything
on success; `ROSE_DEBUG=1` prints the resolution trace (dir walked, file read, spec
parsed, version chosen) for support. Silence applies to *successes*; environment
*problems* get the opposite treatment (section 6.3).

### 6.1 `rose pin` - the only project write, always consented

Pinning makes a project *declare* its version in the files it already uses. The
resolver (section 5.2) then picks it up like any other selection file. Pin is
**interactive and consent-gated**: no write happens without the user seeing exactly
what will change and agreeing.

```
rose pin node@20.11.1
rose pin pnpm@9.15.4
rose pin node@20 pnpm@9         # both in one transaction
rose pin node@20 --to .nvmrc    # force a destination file
```

Flow:

1. **Resolve destination.**
   - *Node spec:* if the project already has a selection file, update **that** file
     (`.nvmrc` > `.node-version` > `.tool-versions` > `package.json:engines.node`).
     If none exists, use `package.json -> engines.node` (exact version string) when
     the project has a `package.json`, else create `.nvmrc`; `--to <file>` overrides.
   - *Bun spec:* update `.bun-version` if present, else an existing `bun` line in
     `.tool-versions`, else create `.bun-version` (`--to .tool-versions` forces it).
   - *Deno spec:* update `.deno-version` if present, else an existing `deno` line in
     `.tool-versions`, else create `.deno-version` (`--to .tool-versions` forces it).
   - *Package-manager spec:* `package.json -> "packageManager"` - the **corepack
     standard field**. This is deliberately *not* a volta-style mechanism: corepack
     and pnpm already honor this field natively, so pinning pnpm@9 records intent
     and corepack delivers it. rose never shims, fetches, or launches the package
     manager itself. `pnpm`, `yarn`, and `npm` are accepted; enabling corepack
     remains the user's job (`corepack enable`). Only one package manager can be
     pinned at a time - `packageManager` holds a single value.
2. **Show the diff and ask.** Nothing is written before this step completes:

   ```
   rose will modify:
     package.json
       engines.node  >=18 -> 20.11.1
   Continue? [y/N]
   ```

   `--yes` skips the prompt for non-interactive/CI use (still prints the diff).
   Declining (or `n`/EOF) -> **no write, clean exit**, message: "Nothing changed."
   A non-TTY without `--yes` is an error, never a silent decline.
3. **Write safely.** JSON edits preserve existing formatting/key order (format-preserving
   JSON edit, not re-serialize); rc files are line-rewritten. Atomic write via
   temp-file + rename. Never adds a `volta:`/`rose:` section, comments, or
   non-standard keys.
4. **`rose unpin <runtime|package-manager>`** removes only exact version pins; a
   semver range is refused. When several files declare the target, `--to <file>`
   picks one. Non-exact values are left alone - same consent rule as pin.

This keeps the spirit of "no extra config": pin writes only fields the ecosystem
already standardizes on (`.nvmrc`/`.bun-version`/`.deno-version` content,
`engines.node`, `packageManager`) - creating a selection file only when the user
explicitly confirmed it - and only when the user says yes.

### 6.2 `rose use` - global default switch (nvm semantics)

Because shims make per-project switching automatic, `use`'s job is only the
**global default**: the version used when CWD has no selection file - exactly the
"switch my machine's node" role nvm's `use` plays.

- `rose use 20` -> sets the default in `config.toml`, prints
  `default Node set to 20.11.1` and, if the current dir *does* have a selection
  file, notes: `(this project pins 22.14.0 via .nvmrc)`.
- `rose default` is a synonym, useful for scripts, accepting `--yes`.
- Shell-hook integration (opt-in, fnm-style) remains available via `rose env` for
  users who want directory-tracked session overrides on top of this model.

### 6.3 Fail loud - error taxonomy (collisions are errors, not warnings)

An ambiguous environment produces subtly-wrong runtime versions later, which is
far worse than a loud failure now. So environment problems are **hard errors**,
never warnings-then-continue. Every error follows a rustc-style format: a stable
ID, the precise offending value, and remediation steps.

```
error[ROSE-E1002]: another Node.js install shadows rose's shims
  |
  |  `C:\Program Files\nodejs\node.exe` appears BEFORE `%ROSE_HOME%\bin` on PATH,
  |  so `node` would run Node 22.16.0 from that install - not the version rose
  |  resolves for your projects.
  |
  |  offending PATH entries (in order):
  |    1. C:\Program Files\nodejs\
  |    2. %ROSE_HOME%\bin\
  |
  help:
  1. uninstall the other Node.js (Settings -> Apps, or its own uninstaller)
  2. or remove `C:\Program Files\nodejs\` from PATH (System -> Environment Variables)
  3. then run `rose setup` again
```

Rules:

- **`rose setup` hard-fails** on: an earlier-on-PATH `node`/`bun`/`deno` from
  another install, an existing foreign `nvm`/`nvm.exe` (nvm-windows), or a shim
  dir we don't own. It never edits system PATH, never deletes other installs, and
  never proceeds "with a warning" - the user fixes the cause, then re-runs.
- **`rose doctor`** runs the same checks non-destructively (exit code != 0 on any
  failure) for CI and support bundles.
- **Shims fail loud at resolution too**: a selection file that is unreadable,
  unparseable, or specifies a version that can't be fetched is an error naming the
  exact file and line - the shim never silently falls back to a different version
  (a wrong-but-running node is the worst outcome; hard-stopping is kind).
- Error IDs are namespaced and documented: `ROSE-E1xxx` setup/PATH, `ROSE-E2xxx`
  resolution/selection files, `ROSE-E3xxx` download/network, `ROSE-E4xxx` store/fs.
- `--force` exists on `setup` only for the explicit "I know, put rose first
  anyway" case, and it *reprints* the collision and its remediation every run via
  `doctor` so the situation never becomes invisible.

### 6.4 Terminal UI (ratatui)

The TUI serves interactive moments; it never replaces plain text, and it never
touches the shim path.

**Two rendering modes**

1. **Inline (default interactive mode).** Pickers, confirmations, and progress
   render *below* the prompt in the normal scrollback (no alt-screen), then
   collapse to a one-line result when done - like `gh` and `npm init -y` hybrids.
   Used by: version pickers, pin consent, install progress, `doctor` summary.
2. **Full-screen.** Bare `rose` in an interactive TTY launches the alt-screen dashboard: installed versions
   per runtime, defaults, remote index browser with lazy fetch, project
   resolution view (what would `node`/`bun`/`deno` resolve to in the current dir
   and why). Read-mostly; mutations (install/use) launch through the same core
   APIs as the CLI, shown as inline progress and confirmed the same way.

**TTY and scriptability rules**

- Interactive UI activates only when **stdin and stdout are TTYs** and the command
  genuinely needs a decision. Otherwise (pipes, CI, `nvm use` in scripts) output
  is plain text, always.
- Non-interactive `pin` requires `--yes` (already section 6.1) - a prompt that would
  hang CI is a bug class we test for (section 9 trap 13).
- `ROSE_NONINTERACTIVE=1` or `--no-interaction` forces plain text everywhere.
- Plain text is a *feature* to preserve: nvm's DX is text-first, and every TUI
  flow must have an equivalent textual path (picker -> same as passing the spec).

**UI inventory (each maps 1:1 to a CLI capability, no UI-only features)**

| View | Trigger | Notes |
|---|---|---|
| Version picker | `rose use`, `install`, `uninstall`, `pin` with no spec | fuzzy search, runtime tabs (node/bun/deno), installed vs remote (uninstall: installed only), lts groups |
| Pin consent screen | `rose pin` (interactive) | renders the actual diff (section 6.1) with syntax highlighting, y/n/abort |
| Install progress | `rose install <spec>` | per-runtime multi-bar (download -> verify -> unpack), interruptible with clear resume semantics |
| Doctor report | `rose doctor` (TTY) | grouped pass/fail panels with the section 6.3 error rendering, remediation selectable |
| Migration wizard | `rose migrate-from nvm/volta/fnm` | scans old manager dirs, shows what will be imported, consent per item |
| Dashboard | bare `rose` (interactive TTY) | the alt-screen view described above |

**Implementation rules**

- the TUI lives in `tui.rs` behind the `tui` feature, depending on
  `ratatui` + `crossterm` only; core logic stays in `runtimes/` and `common/`
  so TUI and CLI are two thin frontends over the same operations.
- Panic-safe terminal restore (drop guard + panic hook) - a crashed TUI must
  never leave the user's terminal in raw mode.
- Event loop handles resize, Ctrl+C (mapped to explicit abort semantics, never a
  half-completed write), and Windows input quirks (crossterm handles conhost and
  Windows Terminal).
- The shim dispatch path **does not link TUI code** at all (feature-gated out
  of the shim build target).

---

## 7. Windows hardening checklist (v1 scope, not afterthought)

- Shims: exe + `.cmd` stubs; hardlink-first, copy-fallback (no symlink privilege).
- PATH: user PATH only; `rose setup` **hard-fails** (section 6.3) if any other
  `node.exe`/`bun.exe`/`deno.exe` would shadow our shims - it prints the offending
  PATH entries and remediation, never silently reorders system PATH.
- In-use files: we never modify a version dir in place - upgrades are new dirs; old
  dirs are uninstalled only when no process holds them (retry w/ backoff on
  `ERROR_SHARING_VIOLATION`, then clear error message).
- Long paths, Unicode CWDs, spaces in paths (treated as normal inputs).
- Installer: single portable `rose-setup.exe` (no admin), plus `winget`/`scoop`
  manifests; Unix: one-line curl script + Homebrew formula.
- Shell matrix tested: cmd, PowerShell, pwsh 7, git-bash, and (Unix) bash/zsh/fish.

---

## 8. Module structure (single crate)

**rose is one executable - and one source package.** The whole product is a
single `rose.exe` (shims and the `nvm` alias are hardlinks/copies of it), and
the source is a single Cargo crate with internal modules as compile-time
boundaries:

```
rose/
|- Cargo.toml
|- README.md
|- docs/
|  |- ARCHITECTURE.md   # this document
|  |- DEVELOPMENT.md    # build, status, data layout, language
|  |- USAGE.md          # command reference
|  |- src-layout.md     # source tree + module rules
|  `- sessions.log      # decisions and implementation log
|- src/
|  |- main.rs           # argv[0] alias + command dispatch
|  |- cli.rs            # clap schema only
|  |- constants.rs      # compile-time constants
|  |- commands/         # one module per command (install, use_, pin, ...)
|  |- common/           # errors, config, paths, fs, net, checksum
|  |- intl/             # locale catalogs + `t`/`tf!` (en-IN base)
|  |- platforms/        # win32.rs, darwin.rs, linux.rs, github.rs
|  `- runtimes/         # model (layout+capabilities), spec, selection, node/bun/deno
`- tests/               # planned end-to-end suites (shims, pin, volta traps)
```

Key dependencies: `clap` (CLI), `serde`+`toml`+`serde_json` (state/index),
`sha2` (checksums), `ureq` (downloads with proxy support), `zip`/`flate2`/`tar`
(archive unpacking), `dirs` (home directory). The shim code path stays
dependency-lean for startup latency; the shim build target excludes TUI code.

All user-facing text lives in `src/intl/` (currently `en-IN`). The language is
a saved setting, not an environment variable: `rose --lang <tag>` validates the
tag and writes `language` in `config.toml`; startup reads that key and falls
back to `en-IN`. Clap help strings also come from the catalog, so `rose
--lang <tag> help` renders before clap parses (help does not save the tag).

---

## 9. Regression suite: "the volta traps"

CI must include end-to-end tests reproducing every documented Volta/pnpm failure:

1. `corepack enable` + project with `packageManager: "pnpm@9"` -> `pnpm install` works.
2. `pnpm dlx` and `pnpm store` - untouched by any shim.
3. Project with `engines.pnpm` set -> pnpm's own engine check behaves as with stock node.
4. `npm i -g <pkg>` -> binary lands in the active version's prefix and runs.
5. `npm run` lifecycle script spawning `node`/`npm`/`npx` -> all resolve to the
   project's Node version (consistency without interception).
6. `npx` with/without cache, offline.
7. Directory walk: nested project (`monorepo/packages/app` with its own `.nvmrc`)
   inside a repo with another version at root - nearest file wins.
8. No selection file anywhere -> default version, zero latency regression.
9. Shim invoked with absolute-path node scripts, `stdin` piping, signals (Ctrl+C
   must propagate - shim must forward, not swallow).
10. `rose pin` on a project with formatted/ordered `package.json` -> file re-identical
    except the pinned field; declining the prompt -> zero bytes changed.
11. Bun/Deno passthrough: `bun run`, `bunx <pkg>`, `deno run npm:<pkg>` - zero
    interference; a bun script spawning `node` gets the project's *node* version
    (runtime resolution is per-tool, not inherited).
12. Collision handling: planted fake `node.exe` earlier on PATH -> `rose setup`
    exits non-zero with `ROSE-E1002` and names the offending entry; `doctor`
    reports it; nothing is silently reordered or deleted.
13. Non-TTY safety: every interactive flow (pickers, pin consent, migration
    wizard) piped or run under CI -> plain-text behavior, no hang, `pin` without
    `--yes` exits with a clear error; terminal state (raw mode, alt screen) is
    restored even when the TUI panics mid-render.

---

## 10. Milestones

| Phase | Scope | Exit criteria |
|---|---|---|
| **M0 - store & CLI** | `install/list/list-remote/which/run/exec/uninstall`, distro **trait** + node backend (fetch + checksum + atomic unpack), config.toml, mirrors/proxy, error taxonomy (section 6.3) | Full nvm feature set for node via explicit versions; no shims yet; collision errors implemented |
| **M1 - the core feature** | Shims (`node/npm/npx`), resolver (section 5.2), `rose setup` + `nvm` alias, `use`/`default`, `current`, `doctor`, inline ratatui **version picker** + install progress | cd into a project -> right version runs, in every shell, on Win/Linux/macOS |
| **M2 - bun & deno** | bun/deno distro backends, `bun`/`bunx`/`deno` shims, `.bun-version`/`.deno-version`/`.tool-versions` parsing, runtime-qualified CLI (`bun@`, `deno@`) | Same auto-switch guarantees for all three runtimes; suite-runtimes green |
| **M3 - pin** | `rose pin/unpin` (section 6.1): destination detection, text-mode consent prompt + diff, format-preserving writes, `packageManager` support; ratatui consent screen later (section 6.4) | Pin/unpin flows tested incl. declined/CI paths |
| **M4 - Windows hardening** | section 7 checklist, `.cmd` stubs, in-use retry, installers | Zero admin steps; CI green on cmd/pwsh/git-bash |
| **M5 - DX & polish** | aliases, lts identifiers, `rose env` opt-in hooks, debug tracing, **`rose ui` dashboard, doctor TUI, migration wizard** (section 6.4), docs | nvm users can switch with a 1-page mapping doc; all TUI flows have textual equivalents |
| **M6 - interop** | `rose migrate-from nvm/volta/fnm` (imports existing version dirs), volta.node read-compat, package manager (brew/winget/scoop) | Drop-in migration without re-downloading |

---

## 11. Open decisions (flag now, decide in M0)

- **Auto-install default:** fail-closed (recommended) vs auto-fetch. Recommend
  fail-closed + `auto_install = true` opt-in, because silent network fetches on a
  shell `node -v` is the kind of hidden behavior that erodes trust.
- **Default pin destination** (decided): with no existing selection file, use
  `package.json -> engines.node` when `package.json` exists, else create `.nvmrc`.
  `--to` always wins.
- **Shim-set growth policy:** the fixed set is `node/npm/npx/bun/bunx/deno`.
  Adding any new shim name requires a runtime-level justification (a new *runtime*,
  never a package manager or global package) - this rule is what keeps us out of
  Volta's runner business.
- **`nvm` alias:** on by default (user expectation: both names belong to us), but
  `setup` first detects a foreign `nvm`/`nvm-windows` and hard-fails with
  remediation rather than shadowing it (section 6.3).
- **Bun/deno pin destination** (decided): create `.bun-version`/`.deno-version`
  when no file exists; `--to .tool-versions` writes there instead.
- **TUI scope in v1:** inline widgets only - picker, pin consent, install
  progress, doctor summary (recommended; these are decisions the user is already
  making at the prompt) - with the `rose ui` alt-screen dashboard landing in M5.
  A "lazygit for runtimes" flagship dashboard is a post-v1 idea, not a dependency
  of the core feature.
- **Interactivity trigger:** auto-detect TTY (recommended, matches `gh`/`cargo`)
  vs explicit `--interactive` opt-in. Either way `--no-interaction`/`ROSE_NONINTERACTIVE=1`
  forces plain text.
- **Multiple defaults per shell profile:** none in v1 (`rose env` hooks cover it).
- **Bun/Deno companion tools:** `bunx` ships with bun and dispatches on `argv[0]`
  (section 5.1); if a future bun release changes that mechanism, the shim must be updated
  before the release lands in the distro index (pinned shim-compat check in CI).
