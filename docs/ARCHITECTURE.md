# Architecture

`rose` is a single native binary (< 1 MB) built with Zig 0.17.0.

## 1. Shim Dispatch & Resolution

```
argv[0] != "rose"
  |
  v
runtimeForTool(argv[0]) --> node | bun | deno
  |
  v
resolveActiveInstalled(cwd, rt):
  1. Walk up cwd for .node-version / .nvmrc / .bun-version / .deno-version / package.json
  2. config.json global default
  3. Highest installed semver
  |
  v
buildRuntimeEnv():
  Prepend <version_dir>, <globals/bin>, <globals/bun/bin> to PATH
  Set NPM_CONFIG_PREFIX, PNPM_HOME, BUN_INSTALL, DENO_INSTALL_ROOT
  |
  v
spawnAndForward():
  On Windows, wrap .cmd/.bat targets (npm, npx, corepack, pnpm, yarn) in `cmd.exe /c`
  Fallback: if pnpm/yarn is missing, invoke `corepack <tool>`
```

`setup` (and successful `install`/`use`) create the shims and persist only
`<data_dir>/bin` on the user PATH so shims resolve by bare name in new
terminals (`globals/bin` is injected per-invocation by the shims; setup
removes any persisted leftover entry): Windows user `Path` registry value
(`HKCU\Environment`, `WM_SETTINGCHANGE` broadcast), POSIX shell profiles
(marker-guarded `export` line). `ROSE_SKIP_PATH_SETUP=1` opts out.

## 2. Networking & Verification

- **Windows:** Uses `winhttp.dll` (native Schannel TLS, Windows root cert store,
  automatic proxy) to keep the binary under 1 MB with zero extra DLLs.
- **POSIX:** Uses `std.http.Client`.
- **Checksums:** Verifies downloads via SHA-256 (`SHASUMS256.txt` for Node/Bun,
  `.sha256sum` for Deno -- both the Windows PowerShell `Hash : ...` format and
  the POSIX `<hash>  <file>` format) before extracting (`std.zip`, or
  `std.tar` over flate/gzip for POSIX `.tar.gz` assets, with entry names
  validated against path traversal before extraction).
- **Self-update:** `rose update self` uses the same HTTP layer to fetch GitHub
  release metadata, downloads `rose-<os>-<arch>[.exe]`, and verifies it
  against the release's `SHASUMS256.txt` before replacing the running binary
  (`ROSE_UPDATE_API` overrides the release-metadata URL).

## 3. Data Layout

Standard user-level OS paths (no `ROSE_HOME` env var needed):
- Windows: `%LOCALAPPDATA%\rose\`
- POSIX: `$XDG_DATA_HOME/rose/` or `~/.local/share/rose/`

```
<data_dir>/
  bin/          # shim executables (copies of rose)
  globals/      # persistent global package prefixes (node, bun, deno, bin/)
  versions/     # extracted runtimes (<runtime>/<version>/)
  cache/index/  # cached remote release indexes (24h TTL)
  cache/dist/   # downloaded archive cache
  tmp/          # staging directory for atomic extraction
  config.json   # global defaults and aliases
```

## 4. Error Codes

- `ROSE-E1001` path collision
- `ROSE-E1002` foreign version manager
- `ROSE-E1004` invalid locale
- `ROSE-E2001` invalid target spec
- `ROSE-E2002` unsupported command or flag
- `ROSE-E2003` version not found
- `ROSE-E3001` remote index unavailable
- `ROSE-E3002` checksum mismatch
- `ROSE-E3003` download failed
- `ROSE-E3004` network error
- `ROSE-E4001` version or tool not installed
- `ROSE-E4002` store busy
- `ROSE-E4003` store I/O error
