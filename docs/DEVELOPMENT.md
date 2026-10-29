# Development

Contributor notes for rose. User-facing usage is in [USAGE.md](USAGE.md); the
pitch and quick start are in [README.md](../README.md); the design is in
[ARCHITECTURE.md](ARCHITECTURE.md).

## Status

Modern C++17 single-binary implementation with FTXUI terminal dashboard,
libcurl networking, miniz decompression, BCrypt SHA-256 verification, and
nlohmann::json configuration.

All CLI commands (install, use, run, exec, list, list-remote, current, which,
uninstall, alias, unalias, cache, setup, doctor, pin, unpin, version, lang,
and bare TUI dashboard) are implemented.

## Build

Rose uses a Makefile with Clang targeting Windows (`--target=x86_64-w64-windows-gnu`):

```sh
# Build dist/rose.exe with all bundled runtime dependencies
make

# Run the 11 unit test suites
make test

# Build headless binary without FTXUI terminal dashboard
make NO_TUI=1

# Clean build and dist directories
make clean
```

All build deliverables are emitted to `dist/` (`dist/rose.exe` and runtime DLLs),
while intermediate build objects and test runners are contained in `build/`.

## Data layout

All state lives under `ROSE_HOME` (default `~/.rose`): `versions/`, `cache/`,
`tmp/`, and `config.json`. No install scripts, no runtime dependencies.

## Language

The interface language is a saved setting in `<ROSE_HOME>/config.json`; there
are no language environment variables. Set it once and every later run uses
it:

```sh
rose lang           # print active interface language
rose lang en        # activate and save `en`
```

Any use of `rose lang <LOCALE>` is saved (canonical tag: `en`).
Startup reads the saved `language` from `config.json` and falls back to `en`. An unknown tag
fails with `ROSE-E1004` and leaves the saved value untouched.

Only `en` ships today; [src-layout.md](src-layout.md#language) explains how
to add a locale.
