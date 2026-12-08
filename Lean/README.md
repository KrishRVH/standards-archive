# Lean Standards

[Lean](https://lean-lang.org/) is a functional programming language and an
interactive theorem prover in one: programs, their specifications, and the
proofs that connect them are ordinary Lean terms, and a small kernel checks
every proof. The best starting points are the official
[language reference](https://lean-lang.org/doc/reference/latest/) and
[Functional Programming in Lean](https://lean-lang.org/functional_programming_in_lean/).

This is the catalog's strictest profile. It goes further than the SPARK
profile on every axis the toolchain allows: SPARK proves the absence of
run-time errors and declared contracts with automatic provers; this profile
requires every public definition to meet a contract that fixes its behavior
completely, proved in the kernel, rechecked by three independent kernels, and
confined to a constructive axiom base. Where a guard is impossible,
[Not Included](#not-included) says why and shows the evidence.

## Why Lean Is Here

- Specifications are theorems. A contract such as `AdvanceAllSpec`, which says
  `advanceAll limit count steps = min limit (count + steps.sum)`, is proved by
  the kernel, not sampled by a test, and a second theorem proves that only one
  function can meet it. Tests then check the compiled code, which the kernel
  never sees.
- The trusted base is small and replaceable. The kernel's output is a
  declaration list other checkers can replay. `leanchecker-paranoid` replays it
  in the reference kernel built with a hardened allocator,
  [nanoda](https://github.com/ammkrn/nanoda_lib) in an independent Rust kernel,
  [lean4lean](https://github.com/digama0/lean4lean) in a kernel written, and
  partly verified, in Lean itself, and con-leche in a checker with a proof that
  no environment it accepts holds a proof of `False`.
- Escape hatches are visible to a program. `sorry`, `native_decide`, axioms,
  `partial`, `unsafe`, `implemented_by`, and `@[extern]` all leave marks in the
  compiled environment, so a metaprogram can reject them mechanically instead
  of trusting a reviewer to spot them.

## Baseline

Copy every file in this folder into a Lean project, and copy
`Mise/conf.d/20-lean.toml` into `.config/mise/conf.d/`. Replace `ProjectName`
and `project_name` in file names, module names, `lakefile.toml`,
`scripts/check.sh`, the mise tasks, and the audit policy
(`ProjectNameAudit/Policy.lean` and the roots in `ProjectNameAudit.lean`). The
shared `.gitignore` covers `.lake/`, where Lake writes dependencies and build
output.

The layout follows Lake's conventions:

- `ProjectName.lean` and `ProjectName/`: the library. Every module uses the
  module system, and the root imports them all. The audit fails on any owned
  module that the audited roots do not import.
- `ProjectName/Spec/`: the specifications. Each library definition meets a
  contract stated here, and a specification module may not import the library,
  so no contract can restate the implementation. These modules are the
  project's requirements: the audit proves the library meets them, and that
  each one fixes its function's behavior, but only review shows they say the
  right thing.
- `ProjectNameMain.lean`: the executable. Its root is not named `Main`:
  lean4lean ships a `Main` module, and a dependency module of the same name
  would shadow it. The audit rejects any owned module that resolves outside the
  project's build output.
- `ProjectNameTests.lean`: kernel `decide` examples, plus a runtime test
  executable with seeded Plausible properties. `lake test` runs it.
- `ProjectNameAudit.lean` and `ProjectNameAudit/`: the audit, a Lean program
  that is Lake's lint driver. `ProjectNameAudit/Policy.lean` holds every
  project-specific input: every exception, each with its reason, and the syntax
  reviewed against the binder rule.
- `scripts/check.sh`: the steps that orchestrate external programs: the source
  audit before the build, the import check, the independent kernels, and the
  reproducibility check.
- `lean-toolchain`, `lake-manifest.json`: the exact compiler and every
  dependency commit. Both are committed and audited.

The standards workflow is:

```sh
mise run lean:standards
mise run lean:fmt:check
mise run lean:lint
mise run lean:test
mise run lean:kernel
mise run lean:reproduce
mise run lean:standards:check
```

`mise install` builds nanoda from its pinned commit, and the first build
clones the pinned Lake dependencies. After that the gate needs no network;
`lean:reproduce` proves it for the build. The gate runs on Linux: the offline
rebuild uses `unshare` for a network-less user namespace, and `lake check`
needs [bubblewrap](https://github.com/containers/bubblewrap) installed.

## Guards

Every guard below runs in `lean:standards:check`, and every finding says how
to fix it. The audit's `self-test` check, which `lean:lint` runs first, proves
that the rules fire, in 159 cases. Each case is a specification module and a
library module, and a test or executable module where it needs one, that break
one text, source, or environment rule, in one or more of its forms. The check
builds them in a temporary project, in a separate process, and runs the
`format`, `source`, and environment checks on that project with the case's own
policy exceptions; two controls limit the environment rules to the library
modules or to the test modules, as the checks that cover only those modules do.
Cases import Batteries' tactic modules, Std.Do, and Std.WP where their rules
match that syntax, and the audit imports the modules that define it, so the
compiler checks every syntax kind the binder rule names or `reviewedSyntax`
lists. A case fails unless every rule that should report a break does, and one
fails if a banned binder form, `sorry`, or `axiom` is also reported as
unreviewed syntax; a control fails if any rule fires on compliant code. Each
case also requires the walk of its compiled code, given fuel for one step, to
run out of fuel wherever the code reaches a compiler-generated function, and one
control requires its code to reach one. Probes run `source` and `manifest` on
temporary projects that break the configuration, ownership, and manifest rules,
one with `.lean` files in hidden directories, which `source` must audit or
report, and in `.lake` and `.git`, which it must skip, and run `source` on a
module whose `#eval` would end the process with a success code, which fails
unless the check reports the `#eval` instead of running it.

Toolchain and dependencies:

- Lean 4.36.0 is pinned by its GitHub release digest. The release bundles
  `leanexport` and the independent checkers that `lake check --paranoid` runs.
- `lean-toolchain` must name exactly the running compiler.
- Every Lake dependency must be on the audit allowlist, come from an https
  GitHub URL, and be pinned to a full commit hash in both `lakefile.toml` and
  `lake-manifest.json`. Each checkout must sit at that commit with no local
  changes.
- `lakefile.lean` is rejected, because a Lean configuration can run code, and
  so is a Batteries `scripts/nolints.json`, because it records linter
  exceptions.
- Lake's downloaded build caches and shared artifact cache are disabled, and
  nothing is written to the home directory.
- `LEAN_ABORT_ON_PANIC` makes every panic fatal. Without it, a Lean program
  that panics continues with a default value and can exit 0; the exporter
  does exactly that for a declaration it cannot find.

Compilation:

- `lake build --iofail` fails on any warning or information message. Owned
  modules turn on `warningAsError`, `linter.missingDocs`, and `linter.all`,
  which enables every core linter, and turn off `autoImplicit` and
  `relaxedAutoImplicit`.
- Library, executable, and test modules use the module system, and
  `lake shake` must find no unused or missing imports in them.

Source rules, from the audit's `source` check, which `lean:build` runs before
it compiles the library, executable, or tests. The check parses each file
without elaborating it, with the syntax of the file's dependency imports, so a
banned command, such as an `#eval` that ends the process with a success code,
cannot run before the rule that bans it, in the build or in the audit:

- Banned keywords: `sorry`, `admit`, `native_decide`, `decide +native`,
  `bv_decide`, and the other kernel bypasses; `set_option` and
  `unlock_limits` (options belong in `lakefile.toml`, so no proof can raise
  `maxHeartbeats` or set `debug.skipKernelTC`); `axiom`, `opaque`, `partial`,
  `unsafe` (outside the audit tool, which must call Lean's importer), and
  `noncomputable`; every `#` command; `run_cmd` and its relatives; every
  macro, syntax, notation, elaborator, simplification procedure, and
  initializer command, including every `builtin_` and `register_` command; and
  search tactics such as `exact?`.
- Banned attributes, named as Lean's elaborator names them:
  `implemented_by`, `extern`, `export`, `never_extract`, `csimp`, and `cpass`,
  which replace or expose compiled code; `init`, which would run inside the
  audit when it imports the module; every attribute that registers code for
  the elaborator, simplifier, parser, pretty printer, linters, or language
  server, including every `builtin_` and parser attribute; and Batteries'
  `nolint`, which records a linter exception.
- Every simplifier call names its lemmas with `only`, and `simp?` and its
  relatives are banned, so no proof depends on the simp set of the day.
- Every binder states its type. Declaration, `variable`, and `given` binders,
  structure fields, `fun`, `∀`, `∃`, `Σ`, and subtype binders,
  structure-instance field binders, `catch` handlers, `erased` bindings with
  `:=` or `←`, Std.Do `⇓` binders, Std.Do's `mhave` and `mreplace`, and `do`
  bindings with `←` carry one, and so do `let`, `have`, `where`, and `let rec`
  definitions and their binders. Every definition and `example` states its
  result type, which the syntax of a theorem or an instance requires. `intro`
  and `funext` name at least one variable, each with its type. `rintro`, `ext1`,
  Batteries' `by_contra`, and `obtain` without a value introduce variables from
  the goal, so each top-level pattern is written `(pattern : Type)`, or
  `rintro`, `obtain`, and `by_contra` give one type after the patterns.
  `(name :)` writes no type.
- No written type has a hole, such as `_`, `?_`, or `?x`, where a term goes,
  or `..`, which fills the remaining arguments of an application or fields of a
  structure instance with holes, since a hole leaves the type, or part of it, to
  be inferred: not as the whole type, in parentheses, under a type ascription,
  as in `(_ :)` or `(_ : Type)`, or inside a larger type, as in `List _`,
  `id _`, `Prod ..`, or `by exact _`. The rule reads the type after a colon in a
  binder, a signature, a `let`, `have`, `fun`, or `∀` type, a type ascription
  `(e : T)`, a structure instance `{ x := e : T }`, a pattern, `catch`,
  `suffices`, `mhave`, `mreplace`, or `grind`'s `have`, the goal `show` states,
  as a term or a tactic, the hypothesis of `if h : c`, in a term, a tactic, or a
  `do` block, and of `by_cases h : p`, both sides of `clear_value (h : a = b)`,
  the monad of a Std.WP triple's `(m := M)`, and the class of an instance
  binder. A `_` that names a binder or a `let`, as in `fun (_ : Nat) => ...`,
  `∀ _ : Nat, ...`, `∃ _ : Nat, ...`, `(_ : Nat) → ...`, `let _ : Nat := ...`,
  or `⇓ (_ : Nat) => ...`, or that matches anything in the pattern of a `match`
  alternative, a `let`, `if let`, or `do` binding, or a `for` loop, is not part
  of a type, and neither is a `..` in such a pattern. A universe `_`, as in
  `Type _`, is a universe level, not a term.
- Syntax that cannot state a binder's type is rejected, and each finding names
  the form to write instead: `intros`; `ext`, Batteries' `rcongr`, and
  `congr ... with`, in every form, since once their patterns run out they
  introduce the remaining variables without names or types, and how many remain
  depends on the extensionality lemmas, which syntax cannot show; `conv`'s
  `ext`; `ext1` without patterns; `by_contra` with neither a pattern nor a type;
  `fun`, `intro`, `catch`, and structure-instance fields written as match
  alternatives; binder predicates such as `∀ x ∈ s`; the `(· + 1)` function
  shorthand; `termination_by` binders; `generalize`; `extract_lets`; the
  elaborator's `let_mvar%`; Std.Do's `mspecialize_pure` and `mdup`; and
  `match_expr` and `let_expr` patterns that bind names. So is any other syntax
  whose names are `binderIdent`s and that the rule does not check, such as
  `conv`'s `intro` or Batteries' `∀ᵉ`. An identifier that binds a name parses
  like one that refers to a name, so syntax that binds plain identifiers has no
  such catch-all here; the rule checks each reviewed form, and the
  reviewed-syntax rule below rejects every other.
- A pattern destructures unless it is a single name, even one that names a
  constructor, or `_`, whether alone, in parentheses, as `name@_`, after
  `rcases`' `@`, or as `(name :)`. In a term pattern, a name of several
  components, such as `Option.none`, names a constructor, so it destructures.
  A pattern that destructures gives its names the types of the parts it
  matches. One that does not takes no type from anything, so wherever the rule
  checks patterns it must state its type: write `let name : Type := ...` for
  `let` and `have`, and for `let ... := ... | ...` and `if let`, whose
  alternative never runs; `let name : Type ← ...` for `let ... ←`;
  `for (name : Type) in ...`; `obtain name : Type := ...`; and
  `rcases value with name : Type`. With several targets, as in
  `obtain ⟨a, b⟩ := x, y` or `rcases x, y with ⟨a, b⟩`, the tactic gives each
  target but the last one component of a tuple pattern, the last target the
  remaining components, and a target left without a component `_`, so the
  rule judges each target's pattern on its own: every target gets a
  component, one that only names its target is written `(name : Type)`, and
  `obtain` with several values gives no type after its pattern, since that
  type covers only the first value. The `rcases` patterns `rfl` and `-` bind
  no name, and neither does reassigning a `let mut` variable, as
  `name := ...`, `name ← ...`, or `(a, b) := ...`. `match` alternatives and the
  patterns of `e matches p` are not checked, so a catch-all `| name => ...` is
  allowed, as are definitions by equations, whose signatures state the types,
  and Std.WP `frames` patterns, which match a program's arguments.
- Names that `cases`, `induction`, and `injection` give to the parts of a
  value, and names that `case`, `next`, and `rename_i`, and their `conv` and
  `grind` forms, give to hypotheses that already have types, need no type of
  their own, and neither do the hypotheses of `if h : c`, `match h : e`,
  `cases h : e`, `rcases h : e`, `by_cases h : p`, `for h : x in xs`,
  `let (eq := h)`, `suffices h : p`, and `clear_value`, and the hypothesis that
  `specialize h a` puts in place of `h`, whose type is that of `h a`.
- Every syntax node in every owned file, its header included and the audit's own
  files too, has a kind reviewed against the binder rule. Structural kinds pass:
  the `null` and `group` nodes that hold a node's parts, a `choice` between
  parses, every alternative of which the rules see, hygiene information, and
  literals. Every other kind must be on `reviewedSyntax` in
  `ProjectNameAudit/Policy.lean`, where each group's comment states what its
  review found. A kind is reviewed when every name it binds and every type it
  writes is checked by a binder rule, when it binds and writes none, or when a
  rule bans it. Syntax of any other kind is rejected, even where the rules above
  would accept it, as they would `Σ` binders and `let (eq := h)`, so the rules
  fail closed on syntax nobody has checked, such as `change T` or `‹T›`, whose
  types no rule reads. A node that another rule reports, or whose own keyword
  another rule reports, gets only that rule's finding; the nodes inside it are
  still checked. The list holds the kinds the template's files use, those the
  self-test's controls use or its cases exercise against a binder rule, and
  everyday forms such as `instance`, `variable`, attributes, `show`, and common
  tactics. To use syntax of another kind, read its parser definition in the
  toolchain or dependency source, and check that a rule checks every name it
  binds and every type it writes, extending the rules first where none does;
  then add the kind to the group that states that result. The remaining risk is
  a misclassified kind on the list: one that binds a name or writes a type that
  no rule checks.
- Every `.lean` file, in any directory but the project root's `.lake` and
  `.git`, hidden directories included, belongs to an owned module root and
  parses with only the syntax that Lean and the project's dependencies define.

Formatting, from the audit's `format` check: LF line endings, no tabs, no
trailing whitespace, at most 100 characters per line as in Mathlib, exactly one
final newline, and no invisible or bidirectional control characters, which can
make source read differently from what the compiler sees.

Environment rules, from the audit's `environment` and `test-environment`
checks on the compiled declarations:

- No owned declaration is an axiom, opaque, unsafe, noncomputable, external,
  or replaced by `implemented_by`. Well-founded recursion is allowed: the
  kernel checks its `termination_by` and `decreasing_by` proofs, while the
  workaround, a fuel argument, returns a default value when the fuel runs out.
  Such definitions are irreducible, so proofs about a definition `f` rewrite
  with its equation lemmas, as in `rw [f]`, instead of using `decide` or `rfl`.
- Every owned declaration depends only on `propext` and `Quot.sound`. The
  library is constructive: `Classical.choice` is allowed only by a
  per-declaration exception. The template has three, each with its reason:
  the executable's `main` parses with core `String` operations, which depend on
  `Classical.choice`, and the test runner uses Plausible, which does too.
- Every public library and executable definition, instances included, meets a
  contract. A contract is a `Prop`-valued definition in a specification module;
  its explicit arguments are the implementations it constrains, and its implicit
  and instance arguments are parameters. A library or executable theorem such as
  `theorem advance_spec : AdvanceSpec advance` shows a definition meets it, and
  counts only if the contract's every explicit argument is an owned definition
  applied to distinct variables, and the theorem has no hypotheses. A theorem in
  a test module meets no contract. Private definitions, and helpers nested under
  a definition's name as `where` and `let rec` declare them, need no contract:
  the contracts of the definitions that use them cover them. An `@[expose]` body
  cannot use a private definition, so exposed definitions put their helpers in
  `where`. Types a contract mentions live in specification modules. `main` is
  the only exemption.
- Every contract a definition meets has a uniqueness theorem in a
  specification module: any two implementations that meet it with the same
  parameters are equal, as in
  `∀ (f g : Nat → Nat → Nat → Nat), AdvanceSpec f → AdvanceSpec g → f = g`.
  The finding states the exact theorem to prove. A contract that deliberately
  admits several implementations, such as a sort that may order equal keys
  either way, needs an exemption instead.
- No specification module imports an owned module outside the specifications.
- Every written owned declaration, theorems included, has a docstring.
- Every Batteries environment linter runs, including those disabled by
  default, such as the ones for theorem docstrings and for explicit variables
  of an `Iff`.
- The compiled IR of every owned function, and of every specialization the
  compiler generated for it, contains no external declaration and calls no
  unsafe function outside a per-declaration exception. The template has one:
  the test runner's specialized array loop reads through `Array.ugetBorrowed`.
- An exception that names no declaration, that its declaration no longer
  needs, or that covers a declaration its rule never applies to, such as a
  contract exemption for a private definition or a theorem, or a uniqueness
  exemption for a declaration that is not a contract some definition meets,
  is itself a finding.
- Each check judges the contract and uniqueness rules, and their exemptions,
  only for the declarations of the modules it covers. `environment` covers the
  specification, library, and executable modules and imports them all, so it
  sees every theorem that can meet a contract or prove its uniqueness.
  `test-environment` covers the test modules, which need no contracts, and
  need not import every such theorem. No declaration's contract is judged by
  both checks, so they cannot disagree.

Tests:

- `decide` examples check concrete cases in the kernel at build time.
- `lake test` runs concrete cases and four Plausible properties, with a fixed
  seed and 1000 samples each, against the native binary: the kernel proves the
  definitions, and the tests check what the compiler made of them.

Independent kernels, from `lean:kernel`:

- `leanchecker-paranoid --fresh` replays every declaration the library,
  executable, test, and audit roots reach, from the prelude up, in the
  reference kernel built with a hardened allocator.
- lean4lean, built from its pinned commit, replays every owned module that has
  no submodules over its imports, and replays the executable and test roots
  fresh from the prelude.
- `lake check --paranoid` builds the default targets in a bubblewrap sandbox,
  exports them, and replays the export through every checker bundled with
  Lean: `leanchecker-paranoid`, lean4lean, nanoda, con-leche, and con-ron. It
  fails on any axiom outside `propext`, `Quot.sound`, and `Classical.choice`.
- `leanexport` writes the written library and executable declarations, with
  everything they depend on, and nanoda, built from its pinned commit, checks
  the export with its own kernel. The library export may use only `propext`
  and `Quot.sound`; the executable export also permits `Classical.choice`.
  The toolchain bundles an older nanoda, so the pinned tools come first on the
  path, and the step fails if `nanoda_bin` resolves to the bundled copy.

Reproducibility, from `lean:reproduce`: the project is copied to a fresh
directory with dependency sources but no build output, rebuilt with no network
and an empty home directory, and every owned `.olean`, `.ilean`, and generated
C file must match the original byte for byte. Lean does not document
reproducible output as a guarantee; this gate checks it.

## Exceptions

Exceptions live in `ProjectNameAudit/Policy.lean`, keyed by module and
declaration, each with a comment that says why. Add an axiom or unsafe-call
exception only when a dependency outside the project forces it, as core
`String` and Plausible do for the template. Contract exemptions cover
definitions with no pure statement to prove, such as `main`, and uniqueness
exemptions cover contracts that deliberately admit several implementations.
The audit rejects an exception once its declaration is gone or no longer needs
it, and rejects one its rule never applies to.

## Not Included

These guards are impossible with the pinned toolchain, or would weaken the
profile:

- A formatter: Lean has none. `lean --help` offers no formatting mode and
  `lake help` lists no formatting command. `lean:fmt` and `lean:fmt:check`
  therefore run the same text rules, and there is nothing to autofix.
- Sanitizers for the compiled code: the bundled clang ships only
  `libclang_rt.builtins.a`, `clang_rt.crtbegin.o`, and `clang_rt.crtend.o`, with
  no AddressSanitizer or UndefinedBehaviorSanitizer runtime to link. Using the
  system compiler instead would leave the C compiler unpinned.
- Coverage of compiled Lean code: no coverage tool exists for Lean's generated
  code. Contracts stand in for it: every public definition must meet one.
- Mutation testing: a uniqueness theorem proves that every change in a
  definition's behavior breaks its contract, which mutation testing can only
  sample, and mutants that keep the behavior would need exemptions.
- A per-run token that each audit check must print to count as passing: code
  running inside a check could read the token and print it. Instead, no owned
  code runs before the source rules pass, so an audit check's exit code is its
  own.
- A self-test case for the finding when the walk of compiled code runs out of
  fuel. The walk takes at most 100000 steps, one for each call between
  compiler-generated functions, and a limit that only the self-test passes would
  be a test-only parameter. The test runner's `main`, the largest walk in the
  template, takes 2420 steps. One declaration with 1024 array loops takes 2049
  steps, and one with 4096 fails with "maximum recursion depth reached in the
  code generator" under the default options the self-test elaborates with.
  Instead, each case requires the walk, given fuel for one step, to return
  `none` from every declaration whose code reaches a generated function.
- Banning calls into external code: every compiled program calls external
  runtime primitives. The IR of `ProjectName.advance` calls `Nat.add` and
  `Nat.decLe`, both `@[extern]`. The audit bans owned external declarations and
  unsafe callees instead.
- `lake shake` on the audit: under the module system, Batteries' linter API is
  `meta`, and calling it from a runtime program requires the whole tool to be
  `meta`. That build of the audit crashes with exit 139 on its first import, so
  the audit stays a classic, non-module program. Its source still passes every
  source and formatting rule, and its declarations are kernel-replayed.
- `#guard`: `lake shake` does not count the compile-time evaluation `#guard`
  needs, and reports its `meta import` as unused. The tests use `decide`
  examples, checked by the kernel, and the runtime test executable instead.
- lean4lean or `leanchecker` replay of a module with submodules over its
  imports: both treat a module argument as a prefix, and the pinned versions
  exit 139 when one process replays several modules. Each module without
  submodules is replayed alone, and `leanchecker-paranoid --fresh` replays
  every root, with all its submodules, from the prelude. So lean4lean does not
  replay the declarations of a root with submodules, such as the audit root;
  the reference kernel does.
- The toolchain's bundled lean4lean on compiled modules: it reads only exports,
  and rejects the toolchain's own `.olean` files with an incompatible header,
  so the olean replay uses lean4lean built from its pinned commit.
- Replaying the test and audit roots through `lake check --paranoid`: their
  exports hold most of Lean, and each takes the bundled checkers more than ten
  minutes. `leanchecker-paranoid --fresh` and lean4lean replay them instead.
- Mathlib: its style linters, including the one for non-terminal `simp`, live
  in Mathlib, which would add hundreds of modules to every build. The audit
  enforces a stricter rule directly: every simplifier call uses `only`.
- elan: it resolves `lean-toolchain` at run time and installs into the home
  directory. mise pins the compiler by digest instead, and the audit checks
  that `lean-toolchain` agrees.
- macOS and Windows: the tool pins cover them, but the gate is verified on
  Linux x64 only, and the reproducibility check needs Linux namespaces.
