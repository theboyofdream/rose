# Source Layout

Zig 0.17.0 source tree under `src/`:

```
build.zig                     # Zig build & test config (preferred optimize: .small)
src/
  main.zig                    # Entry point: argv[0] shim dispatch & CLI routing
  constants.zig               # App version, mirror/API URLs, TTLs
  common/
    paths.zig                 # Standard OS user directories & layout helpers
    errors.zig                # Error codes (ROSE-Exxxx), text & JSON output
    config.zig                # config.json load/save (defaults, aliases)
    http.zig                  # WinHTTP (Windows) & std.http.Client (POSIX)
    self_update.zig           # Self-update: semver, release fetch, verify, replace
    archive.zig               # SHA-256 verification & std.zip extraction
    process.zig               # PATH/env injection & .cmd/.bat forwarding
    user_path.zig             # Persist shim dirs on user PATH (registry/profiles)
  runtimes/
    model.zig                 # Runtime enum, tool paths, semver sort, global env
    spec.zig                  # TargetSpec parsing & index version matching
    index_cache.zig           # Remote index fetch & 24h JSON cache
    install.zig               # Install plan, download, verify, extract, rename
    selection.zig             # Project pin discovery & active version resolution
  commands/
    commands.zig              # All CLI subcommands
  tui/
    tui.zig                   # Dashboard hook for future TUI
scripts/
  build.zig                   # Build ReleaseSmall and verify <= 1 MB
  dev.zig                     # Run rose in an isolated temp data dir
  e2e.zig                     # Cross-platform E2E suite against built binary
```
