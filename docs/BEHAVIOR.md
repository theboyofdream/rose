# Behavior specification

What rose does, where things live, and what to expect when versions switch.
This describes the shipped behavior; the command reference is [USAGE.md](USAGE.md),
the design notes are [ARCHITECTURE.md](ARCHITECTURE.md).

## 1. Storage layout

Data root (`<root>`), resolved from standard OS locations -- no custom env vars:

- Windows: `%LOCALAPPDATA%\rose` (fallback `%USERPROFILE%\AppData\Local\rose`)
- POSIX: `$XDG_DATA_HOME/rose`, else `~/.local/share/rose`
- If none of those are set, rose fails with a structured error instead of
  silently using a working-directory-relative root.

```
<root>/
  bin/                    shims (see section 3)
  config.json             global defaults, aliases, language
  versions/<runtime>/<version>/   extracted runtime archives, one dir per version
  globals/
    node/                 npm global prefix (NPM_CONFIG_PREFIX)
    bin/                  pnpm home + shared global bin (PNPM_HOME)
    bun/                  BUN_INSTALL root (global bins in globals/bun/bin)
    deno/                 DENO_INSTALL_ROOT (global bins in globals/deno/bin)
  cache/
    index/<runtime>.json  remote release index cache (24h TTL)
    dist/<runtime>-v<version>-<archive>   downloaded archives (kept)
  tmp/<runtime>-v<version>/              install staging (transient)
```

Uninstalling a runtime version deletes only its `versions/` dir. Global
prefixes under `globals/` are never touched by version uninstalls.
`rose uninstall self` deletes the whole `<root>` (section 8).

Per-runtime version dir layout after extraction:

- Node/Windows: `node.exe`, `npm.cmd`, ... at the version dir root
- Node/POSIX: `bin/node`, `bin/npm`, ... under `bin/`
- Bun: `bun[.exe]` at the version dir root (`bunx` falls back to `bun`)
- Deno: `deno[.exe]` at the version dir root

## 2. Version resolution (which version runs)

For a shimmed tool, rose resolves the active version every invocation:

1. **Project pin** -- walk up from the current directory (max 64 levels); in
   each directory check, in order:
   - `.node-version`, then `.nvmrc` (node); `.bun-version` (bun);
     `.deno-version` (deno) -- file contents are a version spec such as
     `20`, `20.11.1`, `v22`, `lts`, `lts/iron` (UTF-8 BOM tolerated)
   - `package.json` (node only): `volta.node`, else the `engines.node`
     first version token as a major-version hint (`">=20.0.0 <23"` -> `20`)
2. **Global default** from `config.json`.
3. **Latest installed** version.

Specs are `latest`, `lts`, `lts/<codename>` (node only; resolved against the
fresh index cache's LTS metadata), major (`20`), minor (`20.11`), or exact
patch (`20.11.1`). A pin or default that matches nothing installed does not
error the shim -- resolution falls through to the next source. `rose current`
annotates that case as `(pin <file>: <spec> not installed)`.

## 3. Shims and PATH

Persisted on the user PATH: **exactly one entry**, `<root>/bin`. Nothing else
is persisted. New terminals pick it up; running shells do not change.

Three kinds of files live in `<root>/bin/`:

1. **Managed shims** -- copies of rose named `node`, `npm`, `npx`, `corepack`,
   `pnpm`, `yarn`, `bun`, `bunx`, `deno` (with `.exe` on Windows). Dispatch
   resolves the runtime from the name; `pnpm`/`yarn` fall back to
   `corepack <tool>` when no direct binary exists.
2. **The persistent `rose` copy** -- `setup` also installs rose itself into
   `bin/`, so deleting the downloaded/built executable afterwards still
   leaves a working `rose` via the PATH entry. Re-running setup from that
   copy is safe (self-copy is detected and skipped).
3. **Generic global-tool shims** -- for executables found in the global
   prefixes (`globals/node`, `globals/node/bin` on POSIX, `globals/bin`,
   `globals/bun/bin`, `globals/deno/bin`), setup creates a same-named copy
   in `bin/`. Dispatch forwards to the real global binary with the owning
   runtime's environment injected (node for npm/pnpm prefixes, bun for bun,
   deno for deno; plain environment if that runtime has nothing installed).

Lifecycle of generic shims:

- Created/refreshed every time shims are wired: `rose setup`, and after
  successful `rose install` / `rose use`.
- **After `npm i -g <pkg>` (or pnpm/bun/deno equivalents), the bare command
  name does not resolve until the next wiring event** -- run `rose setup`
  once after installing globals you want to call by name.
- Stale generic shims (global tool removed) are pruned at the next wiring
  event. Pruning only deletes files in `bin/` that are byte-identical to
  the running rose binary and are neither managed tools, `rose`, nor a
  currently discovered global tool. Foreign files in `bin/` are otherwise
  left alone -- but `bin/` is rose-managed; do not store your own files there.

Processes spawned *by* rose (shims, `run`, `exec`) always get the global bin
dirs on their injected PATH (section 5), so global tools resolve by name
inside rose-spawned processes even before a shim exists for them.

## 4. Installing runtimes

- Specs resolve against the remote index, cached in `cache/index/` for 24h.
  A future-dated cache file is treated as stale. Non-array or malformed
  index bodies are errors, never cached as "no versions". Index entries
  whose version strings are not plain versions are discarded, so a poisoned
  cache cannot steer installs outside `<root>`.
- Exact patch specs (`node@20.11.1`) bypass the index and download directly;
  if a fresh cached index exists and lacks the version, the plan fails
  instead. Major/minor/lts specs always resolve through the index.
- Downloads are SHA-256 verified (`SHASUMS256.txt` for Node/Bun;
  `.sha256sum` for Deno, both the Windows PowerShell format and the POSIX
  `<hash>  <file>` format) before extraction.
- Extraction is traversal-safe (zip via `std.zip`, tar.gz via a validated
  `std.tar` pass that rejects `../` names and symlinks), into
  `tmp/<runtime>-v<version>`, then renamed into `versions/`. If the archive
  has a single top-level directory (Node/Bun zips), that directory becomes
  the version dir. After the move, rose verifies the primary executable
  exists; otherwise the install fails and the half-installed dir is removed.
- "Already installed" means the primary executable is present in the version
  dir. An empty or partial directory is repaired by reinstalling.
- On the first successful install of a runtime, that version becomes the
  global default. Shims + PATH wiring run after successful installs.
- **No install scripts are ever executed** for runtime archives: there is no
  MSI, no registry writes, no admin, and nothing from the archive runs
  during installation. See section 7 for package scripts.
- `--dry-run` prints the plan (resolved version, URL, dest) and modifies
  nothing on disk -- including no index-cache writes (fetches happen without
  persisting).

## 5. Environment injection

Every child rose spawns (shim dispatch, `run`, `exec`) gets, on top of the
inherited environment (user values for these keys are overridden):

| Variable | Value |
|---|---|
| `PATH` (prepended, in order) | runtime bin dir, `globals/bin`, `globals/bun/bin`, npm global bin dir, `globals/deno/bin`, then the existing PATH |
| `NPM_CONFIG_PREFIX` | `<root>/globals/node` |
| `PNPM_HOME` | `<root>/globals/bin` |
| `BUN_INSTALL` | `<root>/globals/bun` |
| `DENO_INSTALL_ROOT` | `<root>/globals/deno` |

The npm global bin dir is `<root>/globals/node` on Windows and
`<root>/globals/node/bin` on POSIX; the deno dir is
`<root>/globals/deno/bin`. These are injected per invocation -- they are
never written to the persisted user PATH.

## 6. Global packages and version switching

There is exactly **one shared global prefix per package manager**, across all
runtime versions: `globals/node` (npm), `globals/bin` (pnpm home; pnpm's own
store dir is managed by pnpm, not rose), `globals/bun` (bun),
`globals/deno` (deno). Installing a global under one version and running it
under another therefore reuses the same files. What happens next depends on
the package:

- **Pure-JS tools and N-API native addons: work unchanged.** This is the
  common case. Verified end-to-end: a package installed globally under
  Node 20 kept running after switching to Node 22 via project pin.
- **Native addons compiled against a specific Node ABI** (direct V8-API
  addons without N-API/prebuilds for your version): **break with
  `ERR_DLOPEN_FAILED`** ("compiled against a different Node.js version using
  NODE_MODULE_VERSION X, this version of Node.js requires Y"). This is a
  Node ABI property, not a rose bug -- the same failure occurs with nvm-style
  per-version prefixes if the module is carried over. Fix: reinstall the
  global package while the target version is active
  (`npm i -g -f <pkg>`, or the pnpm/bun equivalent), which rebuilds/rebuilds
  the native part for that ABI. Frequent major-version hopping with native
  globals means reinstalling those globals per major.
- **Packages whose install scripts generate version-locked artifacts**
  (hardcoded interpreter paths, version-stamped files): may fail similarly;
  reinstalling under the active version is the fix.
- **`engines`-strict packages:** npm warns by default (`EBADENGINE`) and only
  hard-fails with `engine-strict=true` in npm config -- rose does not change
  npm's policy.
- **pnpm/bun/deno globals:** pnpm home and bun install root are
  version-independent layouts, so their globals carry across *Node* switches
  as well; switching *pnpm/bun/deno themselves* can occasionally require a
  reinstall when their global layout changes between releases. Deno caches
  dependencies in its own shared cache and may re-download on version change;
  that is recovery, not failure.
- Uninstalling the Node version a global was installed under does not delete
  the global (prefixes are separate from `versions/`). Pure-JS globals keep
  working under remaining versions; ABI-bound ones stay broken until
  reinstalled under a surviving version.

Trade-off, stated plainly: the shared-prefix model makes globals survive
switches for the overwhelming majority of packages, at the cost of native
ABI-bound globals needing a reinstall per Node major. Per-version prefixes
(the nvm/nvm-windows model) avoid the ABI problem by losing the globals on
every switch instead.

## 7. Package lifecycle scripts

rose runs no lifecycle scripts itself, for runtimes or packages.

- Runtime installation executes nothing from the archive (section 4).
- `preinstall`/`install`/`postinstall`/`prepare` scripts of packages you
  install with npm/pnpm/bun/yarn are executed **by that package manager**,
  under the version rose resolved for it, with rose's injected environment
  (section 5) -- so a script calling `node` gets the pinned/default version.
  rose does not run, block, inspect, or sandbox them; each manager's own
  policies still apply (e.g. pnpm's build-script approval).
- Trust consequence: `npm i -g <pkg>` executes that package's scripts with
  your user privileges. This is inherent to the package managers, unchanged
  by routing through rose.
- `rose run`/`rose exec` only spawn the requested binary; they do not run
  `package.json` scripts (that remains `npm run`/`pnpm run`/etc. via shims).
- Windows `.cmd`/`.bat` targets are spawned through `cmd.exe`. Arguments
  containing `"` or newlines, or `%VAR%`-style patterns, are rejected with
  `ROSE-E2002` because cmd.exe re-parses its command line (quote-breakout
  injection); use an `.exe`-based invocation for such arguments.

## 8. PATH persistence and cleanup

- `rose setup` (and successful `install`/`use` wiring) ensures `<root>/bin`
  is the persisted user PATH entry: registry `HKCU\Environment\Path` on
  Windows; a marker-guarded `export PATH="<root>/bin:$PATH"` line in
  `~/.profile`, plus `~/.zshrc` when that file already exists, on POSIX.
  (macOS zsh: if you have no `.zshrc`, also add `<root>/bin` to `~/.zprofile`
  or create an empty `.zshrc` and re-run setup.)
- Any leftover persisted `globals/bin` entry from older rose versions is
  removed during wiring. `rose doctor` reports a leftover as
  `[WARN] Leftover PATH entry (globals/bin)` (JSON: `leftover_globals_on_path`)
  instead of demanding it.
- `ROSE_SKIP_PATH_SETUP` (any non-empty value except `0`/`false`) disables
  all persisted-PATH writes and removals; shims are still created. Tests/CI
  set this so the host PATH is never modified.
- `rose uninstall self` deletes `<root>`, then scrubs the persisted PATH
  entries (`<root>/bin` and any leftover `globals/bin`). Manual deletion of
  `<root>` without `uninstall self` leaves the PATH entry behind; remove it
  by hand or with `rose setup` from another copy.

## 9. Configuration

`config.json` holds `defaults` (per-runtime global default version),
`aliases` (name -> target spec), and optional `language`.

- Aliases may chain (alias -> alias -> target); resolution is bounded and
  cycle-safe. Aliases are resolved by `install`, `use`, `run`, `exec`, and
  `uninstall`. Alias targets are validated when defined.
- A missing `config.json` means empty defaults/aliases. A **corrupt** one is
  a loud error (`ROSE-E4003`) for every command that loads it -- it is never
  silently treated as empty, and mutating commands refuse to overwrite it.
  `rose doctor` is the exception: it reports `[WARN] Config: corrupt ...`
  and otherwise completes. A UTF-8 BOM is tolerated.
- `uninstall` of the version recorded as a runtime's default clears that
  default from `config.json`.

## 10. Errors, exit codes, JSON

- Errors print as `error[ROSE-E####]: <title>` with optional detail/help, to
  stderr. With `--json` they print one JSON object to stdout:
  `{"success":false,"error":{"code":"...","message":"...","detail":"...","help":"..."}}`.
- Unexpected internal failures (I/O errors, spawn failures, corrupt config,
  missing home directory) are mapped to the same structured shape by a
  top-level handler -- raw stack traces are not shown.
- Exit code is `1` on any failure (multi-target commands that partially
  succeed still exit `1` after processing all targets), `0` on success.
  Exit codes of spawned tools (shims, `run`, `exec`) are forwarded verbatim;
  death by signal becomes `1`.
- Successful `--json` output is one object per command (multi-target
  `install`/`uninstall`: one object per target, NDJSON). All interpolated
  strings are JSON-escaped.
- Global flags (`--json`, `-y/--yes`, `-n/--dry-run`) are recognized before
  or after the command; `-v/-h` only before it. `--` stops option parsing.
  Unexpected extra positional arguments are rejected (`ROSE-E2001`) rather
  than ignored.
- Common codes: `ROSE-E2001` invalid spec/args, `ROSE-E2002` unsupported
  flag/command/tool or unsafe batch argument, `ROSE-E2003` version not
  found upstream or in cache, `ROSE-E3001` index unavailable, `ROSE-E3002`
  checksum mismatch, `ROSE-E3003` download failed, `ROSE-E4001` not
  installed, `ROSE-E4003` store/config errors.

## 11. Known limitations

- Globals installed with `-g` need a `rose setup` (or any `install`/`use`)
  refresh before their bare names resolve in a terminal (section 3).
- Native ABI-bound globals break across Node majors until reinstalled
  (section 6).
- Concurrent installs of the same version share a staging directory name
  and can interfere; install different versions concurrently instead.
- POSIX paths are verified on Linux; macOS builds share the POSIX code but
  are not exercised on macOS hardware in CI. (Unsigned binaries may be
  stopped by Gatekeeper quarantine on macOS -- clear with
  `xattr -d com.apple.quarantine <rose>` if needed.)
- `rose doctor` exit code is always `0`; WARN lines are advisory.
