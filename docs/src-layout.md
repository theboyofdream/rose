# Source layout

rose is a single C++17 executable with no external package manager dependencies.
Dependencies point downward: `commands` -> `runtimes` -> `common`.

```
src/
|- main.cpp                 # CLI entry point, flag parsing, shim auto-switching
|- constants.hpp            # compile-time constants
|- commands/                # user-facing command implementations
|  |- commands.hpp / .cpp   # list, current, which, install, use, run, exec, alias, cache, setup, doctor
|  |- pin.hpp / .cpp        # pin + unpin (project configuration writes, consent-gated)
|  `- ui.hpp / .cpp         # FTXUI full-screen interactive dashboard
|- common/                  # reusable, command-agnostic libraries
|  |- checksum.hpp / .cpp   # Windows BCrypt SHA-256 + distro checksum formats
|  |- config.hpp / .cpp     # <ROSE_HOME>/config.json
|  |- context.hpp / .cpp    # CliContext, --json envelope, NDJSON events, consent prompt
|  |- errors.hpp / .cpp     # ROSE-Exxxx error taxonomy + rustc-style rendering
|  |- fs.hpp / .cpp         # miniz-powered zip/tar.gz archive extraction
|  |- net.hpp / .cpp        # libcurl HTTP agent, redirects, streaming download
|  |- paths.hpp / .cpp      # <ROSE_HOME> layout and directory helpers
|  `- process.hpp / .cpp    # Win32 CreateProcessW execution, PATH prepending, exit code forwarding
|- intl/                    # localization catalog
|  |- intl.hpp              # Key enum, Lang enum, t() and tf() helpers
|  `- intl.cpp              # English (India) catalog
`- runtimes/                # runtime definitions, spec parsing, installation
   |- index_cache.hpp / .cpp# 24h index cache, offline fallback, GitHub release mapping
   |- install.hpp / .cpp    # download, checksum verify, and atomic version placement
   |- model.hpp / .cpp      # Runtime enum (Node, Bun, Deno), tools, layouts
   |- selection.hpp / .cpp  # installed-preferred version resolution
   `- spec.hpp / .cpp       # target/version parsing (<rt>@<spec>, major, minor, patch, LTS)
```

## Rules

- `commands/`: user-facing behavior only.
- `runtimes/`: runtime definitions, models, index caching, and installer pipelines.
- `common/`: reusable helpers with no CLI dispatch knowledge.
- `intl/`: every user-facing string routes through `intl::t()` or `intl::tf()`.
- Files are ASCII. Docs are ASCII.

## Language

The language is a saved setting in `config.json`:

```sh
rose lang           # print active interface language
rose lang en        # validate + save `en`
```

## Build

Build and test commands live in [DEVELOPMENT.md](DEVELOPMENT.md).
Emits deliverables to `dist/` (`dist/rose.exe` and runtime DLLs) and intermediate objects to `build/`.
