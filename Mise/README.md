# mise Standards

Copy `config.toml` to `.config/mise/config.toml`, `tasks/hygiene` to
`.config/mise/tasks/hygiene`, and the selected `conf.d/*.toml` files to
`.config/mise/conf.d/`.

The copyable configuration requires mise `2026.11.16` or newer, the release
that the catalog's CI and Dagger module run; the fixtures' revision 5 lockfiles
need at least 2026.11.15. The setting is a minimum, not an executable pin. A
language fragment that needs a later release sets its own `min_version`.

Use `mise run` for project workflows so a developer can build, format, or test
without knowing the underlying toolchain. Dagger is optional; when a project
keeps `conf.d/10-dagger.toml`, the isolated check task pins and invokes it.

Run host utilities such as `git`, `rg`, and `tokei` directly. Native commands
remain available for focused diagnosis. Use `mise exec -- <command>` when a
specific invocation needs the project's pinned tool or environment and no
suitable task exists. Final verification uses the project's mise gates.

`mise run` supplies its own tool environment. Interactive activation and shims
are optional choices for automatic tool selection. Prompt, history,
navigation, and completion tools follow host conventions and run independently
of mise.

The command surface starts strict. Keep the language tasks that fit the project
and relax or remove checks that do not match its risk, lifecycle, or team
tolerance.

Recommended project entrypoints:

```sh
mise install
mise run fmt
mise run fmt:check
mise run lint
mise run test
mise run standards
mise run standards:check
mise run hygiene
mise run secrets
mise run sbom
mise run dagger:standards:check
```

Use mise's own commands, such as `mise install`, `mise tasks`, `mise doctor`,
and `mise lock`, directly; the template does not wrap them in tasks.

`hygiene` checks the tree as it would be committed: tracked and new, non-ignored
files, including sparse and symlinked entries by name. It prints a line
inventory by category with the largest source files, so growth shows in every
run. It fails on:

- history directories such as `briefs/`, `reports/`, or `research/` at the top
  level or under `docs/`;
- leftover file names such as `main.rs.orig`, and versioned ones such as
  `parser_v2.rs`;
- handoff notes such as `HANDOFF.md`, and dated names at the top level or
  directly under `docs/`;
- literal `mise run` invocations of tasks that do not exist, including
  `//project:task` references in a monorepo.

Outside a git work tree, such as the Dagger check's copied source, it reports
that it skipped. Paths in its constants are relative to the directory it runs
in. `ALLOWED_PATHS` names externally owned trees that every rule skips.
`CONTRACT_PATHS` names paths whose version or date names follow an external
contract, such as migrations, a versioned API, or published posts; leftover and
handoff rules still apply there.

The task does not parse source code. Add language-aware rules, such as
versioned identifiers or scripts that no task runs, at the end of its checks,
using a parser or linter where practical.

The task pins its own Python through a `# MISE tools=` header, so run
`mise lock` after copying it. Keep the file executable; mise does not list a
file task without the executable bit.

`standards` applies available safe autofixes and runs each detected language's
local workflow. Some ecosystems expose validation only because they have no
safe formatter. `standards:check` runs the CI-grade aggregate task, the
project's shared `.gitleaks.toml` secret scan, and `hygiene`. `sbom` writes a
fresh CycloneDX JSON SBOM under `sbom/` for release and audit workflows;
`SYFT_SOURCE_NAME` and `SYFT_SOURCE_VERSION` control its source metadata. If
the project includes `10-dagger.toml` and the Dagger module,
`dagger:standards:check` runs `standards:check` in a digest-pinned Debian
build environment; the [Dagger guide](../Dagger/README.md) describes its pins
and source filtering.

Commit the lockfile generated for the chosen config layout. With this template's
`.config/mise/config.toml` layout, mise writes `.config/mise/mise.lock`. Use
`mise.local.toml` for machine-local overrides.

For CI, prefer an invocation-scoped strict check such as `MISE_LOCKED=1 mise
run standards:check` instead of project-wide `locked = true`, which can also
constrain tools from a developer's global mise configuration.

Language task files are additive. Keep only the `conf.d/20-*.toml` files that
match the project languages. The aggregate `fmt`, `fmt:check`, `lint`, `test`,
`standards`, and `standards:check` tasks dispatch to each language whose
project files are detected:

- Bend: `PROOF.bend`.
- C: `CMakeLists.txt` plus a `.c` file at most four levels deep.
- C++: `CMakeLists.txt` plus a C++ source, header, or module file at most four
  levels deep.
- Elixir: `mix.exs`.
- Fortran: `fpm.toml`.
- GDScript: `project.godot` plus a `.gd` file under `src/` or `tests/`.
- Haskell: `cabal.project`, or a `.cabal` file at most two levels deep.
- JavaScript: `package.json` plus `jsconfig.json`.
- Julia: `Project.toml` plus a `.jl` file directly in `src/`.
- Lean: `lean-toolchain` plus `lakefile.toml`.
- Lua: `stylua.toml` or `.luarc.json`.
- Mojo: a Mojo source file under `src/` or `tests/`.
- MoonBit: `moon.mod`.
- Odin: an `.odin` file under `src/` or `tests/`.
- PHP: `composer.json`.
- Roc: `main.roc`.
- Silk: `silk.toml`.
- SPARK/Ada: `alire.toml` plus an `.ads`, `.adb`, or `.gpr` file at most four
  levels deep.
- TLA+: `audit/Policy.java` plus a `.tla` file directly in `src/`.
- Vx: a `.vx` file under `src/` or `tests/`.
- Zero: `zero.toml`.
- Zig: `build.zig`.

Each language fragment expresses static workflow composition with native mise
dependencies and structured task references. Shared install, restore,
manifest, component, and lock prerequisites therefore execute once per
top-level language graph. Read-only independent checks may run concurrently;
formatters and tools that share mutable build state remain sequenced.

Because language fragments are optional, the generic aggregate dispatcher
discovers them at runtime. It runs detected language graphs one at a time,
preventing mixed-language projects from racing over shared package files or
build state. Its one nested `mise run` selects a task whose name is known only
after marker detection. Projects with a fixed stack should replace the
generic aggregate tasks with explicit native dependencies. The dispatcher is a
POSIX shell template verified on Linux; Windows consumers need explicit task
relationships or a reviewed `run_windows` implementation.

The JavaScript task file is Bun-only. If a project uses pnpm, Yarn, or npm,
replace it with a project-specific task file. The workflow uses Oxfmt for
formatting, Oxlint for linting, Knip for the declared dependency boundary, and
`tsc` only for strict `checkJs` analysis.

The Odin task file uses the OLS `odinfmt` nightly for project-scoped developer
formatting and the version-matched compiler as the style, vet, and test
authority. A fail-closed adapter avoids the formatter's unsafe in-place write
path; the non-mutating `fmt:check` remains compiler-owned because `odinfmt` has
no check mode. Its explicit update task relocks and force-reinstalls the mutable
nightly so warm and cold machines converge. The required tests retain native
parallelism and a fresh reported seed while enabling bad-memory failure
tracking, debug AddressSanitizer, and a separate optimized lane. The fixture is
verified on Linux x64 with pinned Clang. Official builds on macOS require the
Xcode command-line tools, and Windows requires MSVC and the Windows SDK; this
repository does not verify those hosts or FreeBSD. The formatter adapter
requires a POSIX shell.

The Roc task file pins an exact compiler release from `roc-lang/roc` through
the GitHub backend, naming each platform's compiler asset, and the mise lock
records its GitHub release digest. Native `roc fmt`, warning-failing
`roc check`, and top-level `expect` tests form the generic gate. The fixture is
verified on Linux x64; the declared tool also maps the official Linux ARM64,
macOS x64/Apple Silicon, and Windows x64 assets. Project-scoped format
discovery requires a POSIX shell.

The Bend task file pins an exact release by GitHub digest for Linux and
macOS. Bend has no formatter, so `fmt` and `fmt:check` run the compiler check;
`bend:lint` checks the package and `bend:test` checks every law through
`PROOF.bend`, with `BEND_NO_TELEMETRY` set.

The Julia task file pins an exact official release by SHA-256 and keeps a
project-local depot in `.julia/`, so packages and precompile caches never touch
`~/.julia`. One workspace `Manifest.toml` pins the package, its tests, and its
tools; `julia:install` fails on a stale manifest, Runic owns formatting, and
`julia:lint` runs Aqua and JET apart from `Pkg.test`.

The Lean task file holds the catalog's strictest bar. It pins Lean 4.36.0 by
release digest, plus rust and nanoda; Lake dependencies (Batteries, Plausible,
and lean4lean) are pinned to commits and Lake's caches are disabled.
`lean:build` parses every owned file against the source rules, such as escape
hatches and untyped binders, before compiling it; `lean:lint` runs a Lean audit
that fails closed on non-constructive axioms, definitions without a contract,
and missing docs; `lean:kernel` re-checks every declaration in leanchecker,
lean4lean, and nanoda; and `lean:reproduce` rebuilds offline and requires
byte-identical outputs. The gate takes about 9 minutes warm, the first build
clones the pinned Lake dependencies, and the reproducibility step requires
Linux.

The Mojo task file pins the official `mojo` PyPI wheel through mise's `pypi`
backend, which locks the compiler, formatter, and debugger wheel graph by
digest. `mojo format` is checked through a staged copy, `mojo:lint`
precompiles each `src` package with `--Werror`, and `mojo:test` runs each
`tests/test_*.mojo` suite with `--Werror`, with `MODULAR_TELEMETRY_ENABLED=0`.
The toolchain is about 680 MB; the fixture is verified on Linux x64 only.

The MoonBit task file pins MoonBit's versioned toolchain archive by its
published digest and the matching core library by a recorded digest, then
bundles core for `wasm-gc` inside the pinned install. `moon fmt --check`,
`moon check --deny-warn`, and `moon test --deny-warn` form the gate, with a
staged `moon info` check that keeps committed `.mbti` interfaces current. The
fixture is verified on Linux x64.

The Silk task file pins an exact Silk development release through mise's
GitHub backend and conda-forge Clang 23. `silk format --check` covers source
and `silk.toml`. `silk:lint` fails on any compiler warning, on a documentation
link that resolves to nothing, and on a source module that no root reaches,
since Silk never checks such a module. `silk:test` runs every test without
reusing earlier results, then builds and runs the documentation examples and
fails on their warnings. The fixture is verified on Linux x64 only.

The TLA+ task file shares the Lean bar. It pins tla2tools, Apalache, cvc5,
google-java-format, Error Prone, and NullAway by digest, and records the
reviewed build of TLAPS's rolling 1.6.0-pre release, which
`tla:tlaps:update` refreshes. A Java audit reads every module through SANY
and every configuration through TLC's parser, then enforces the module,
configuration, and policy rules; `tla:test` runs TLC on every model with
exact state counts and coverage; `tla:prove` has Z3 and cvc5 each prove every
proof obligation; `tla:symbolic` checks inductive invariants with Apalache
under both solvers; and `tla:reproduce` reruns the gate offline. The gate
requires Linux.

The Vx task file pins the compiler release, whose Linux build carries LLVM 22,
plus conda-forge libffi and a z3 release. Native `vx-format` is checked through a staged
copy, `vxc` type, placement, and contract checks fail on warnings via its
diagnostics JSON, and `tests/*_test.vx` programs run through the JIT. The
toolchain is about 1 GB installed; the fixture is verified on Linux x64 only.

The Zero task file pins an exact zerolang release through mise's GitHub
backend. `zero:lint` and `zero:test` compile the committed `zero.graph` with
`ZERO_STALE=fail`, and `zero:fmt:check` requires the `.0` text to be formatted
and to agree with the graph.

The Lua task file pins Lua 5.4, runs StyLua, installs pinned Luacheck/Busted
rocks into `.lua_modules` with the `luarocks` that ships with the pinned Lua,
and runs both Luacheck and LuaLS diagnostics.

The GDScript task file pins Godot 4.7 and a portable, hashed GDToolkit
environment. It formats and lints owned scripts, then uses headless Godot
import, per-script checks, and resource loading as the language-semantic gate
before running the project test entrypoint.
