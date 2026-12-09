# Scripts

Cross-platform Zig scripts (no PowerShell/Bash dependency):

- `zig run scripts/build.zig` - build `ReleaseSmall` binary and verify `<= 1 MB`
- `zig run scripts/e2e.zig`   - build and run E2E tests in an isolated temp dir
- `zig run scripts/dev.zig -- <args>` - run `rose <args>` in an isolated temp dir
- `zig run scripts/log_session.zig -- "<title>" "<body...>"` - append UTC ISO 8601 entry to `docs/sessions.log`
