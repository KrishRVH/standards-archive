# TLA+ Standards

[TLA+](https://lamport.azurewebsites.net/tla/tla.html) is a language for
specifying systems as state machines: a specification names the states a
system can be in and the steps it can take, and its properties are formulas
about every behavior those steps allow. Three independent tools check them:
TLC enumerates every reachable state of a finite model, the TLA+ Proof System
(TLAPS) proves theorems for every value of the constants, and Apalache checks
models symbolically with SMT solvers. The best starting points are Leslie
Lamport's page above, the [TLA+ tools](https://github.com/tlaplus/tlaplus),
[TLAPS](https://github.com/tlaplus/tlapm), and
[Apalache](https://github.com/apalache-mc/apalache).

This profile holds TLA+ designs to the bar of the Lean profile, the catalog's
strictest: every claim is checked by more than one tool with a different trust
base, every check is shown able to fail, and every exception is written down
with its reason. An invariant or property counts only when TLAPS proves it for
every value of the constants that satisfies the assumptions, TLC checks it in
every reachable state of a passing model, and a mutant model, which changes the
design but not the claim, shows that TLC finds it violated. For every passing
model's constants, Apalache proves that the inductive invariant of the module
the model checks is inductive and implies every invariant the model checks.
Where a guard is impossible, the last section says why and shows the evidence.

## Why TLA+ Is Here

- Designs fail where tests do not reach. Concurrent and distributed designs
  break in interleavings that a test suite rarely schedules; TLC visits every
  one of them in a finite model.
- The tools share no trust base. TLC enumerates states in Java, TLAPS has Z3
  and cvc5 each prove every proof obligation, with LS4 for temporal steps, and
  Apalache encodes the model for Z3 and cvc5. A bug in one tool would have to be
  repeated in the others to let a wrong claim through.
- Refinement is checkable. A system module states `Refinement ==
  Contract!Spec` over an instance of its specification; TLC checks it in every
  model and TLAPS proves it, so the design provably does only what its contract
  allows.

## Baseline

Copy every file in this folder into a project, and copy
`Mise/conf.d/20-tla.toml` into `.config/mise/conf.d/`. Rename the `Counter`
modules and configurations, and update `audit/Policy.java` to match. The
shared `.gitignore` covers the audit's `build/` and the directories TLC,
TLAPS, and Apalache write by default.

The layout:

- `src/`: the hand-written modules. A specification module, such as
  `CounterSpec`, is a contract and loads only other specifications. A system
  module, such as `Counter`, is the design: it refines a specification and
  states its invariants and properties. A proof module, such as
  `CounterProofs`, proves them with TLAPS.
- `tests/`: the model modules and TLC configurations. A model module, such as
  `MCCounter`, extends one specification or system and defines only what
  configurations use: witnesses, which TLC must find false somewhere, and
  mutants, which break the design.
- `audit/`: the audit, a Java program that reads every module through SANY,
  the TLA+ front end that TLC uses, and every configuration through TLC's own
  parser. `audit/Policy.java` holds every project-specific input: module
  roles, the passing models with the exact state count and depth TLC must
  find, the violation models, the inductive invariant of each module a passing
  model checks, the library allowlists, and the exceptions.
- `scripts/check.sh`: the steps that orchestrate external programs: the audit
  build, the formatters, TLAPS, and the reproducibility check.

The standards workflow is:

```sh
mise run tla:standards
mise run tla:fmt:check
mise run tla:lint
mise run tla:test
mise run tla:prove
mise run tla:symbolic
mise run tla:reproduce
mise run tla:standards:check
```

After `mise install`, the gate needs no network, and `tla:reproduce` proves it.
The gate runs on Linux: TLAPS is pinned for Linux, and the offline rerun uses
`unshare` for a network-less user namespace.

## Guards

Every guard below runs in `tla:standards:check`, and every finding says how to
fix it. The audit's `self-test` check, which `tla:lint` runs first, builds a
compliant project with a specification, a system, proofs, a model module, and
five configurations, then breaks each rule in its own copy and fails unless
the rule reports it. It checks the compliant project before and after the
cases, because SANY keeps global state between parses, and fails if any rule
fires on it. It also feeds synthetic TLC and Apalache output to the checks
that read it, including runs that pass for the wrong reason, and checks the
table of which module roles may load which.

Toolchain:

- tla2tools 1.8.0, which holds SANY, TLC, the formatter, and the standard
  modules; Apalache 0.63.0; cvc5 1.4.2; and google-java-format 2.0.0 are pinned
  by their GitHub release digests. Temurin 25 runs every Java tool.
- TLAPS publishes only a rolling 1.6.0-pre build, which it replaces in place.
  The lock records the build the project last reviewed, so every install gets
  the same bytes; `tla:tlaps:update` moves to the current build, and the lock
  diff shows the change.
- Error Prone 2.53.0, its annotations, and the dataflow libraries of Error
  Prone and NullAway are pinned by the SHA-256 files Maven Central publishes
  beside them. NullAway 0.14.4 and JSpecify 1.0.1 have no published SHA-256, so
  the fragment pins their digests; check a changed digest against Central's
  SHA-1 and MD5 files before you commit it.
- Every TLC and Apalache run gets a fresh home and temporary directory, and
  TLC a fresh metadata directory, so no earlier run or user setting changes a
  result.

Formatting, from `tla:fmt:check`:

- The tla2tools formatter must leave every specification, system, and model
  module unchanged, and google-java-format the audit. `tla:fmt` applies both.
- The audit's `format` check covers `src`, `tests`, and `audit`: ASCII only,
  LF line endings, no tabs, no trailing whitespace, no control characters, and
  exactly one final newline. Lines in modules and configurations fit in 80
  columns, the formatter's width; Java lines fit in 100, google-java-format's.
- The formatter indents the name of a commented `VARIABLE` by two spaces
  under its comments, and repeats that output on every run, so the profile
  keeps it. Each `CONSTANT` and `VARIABLE` keyword declares one name: the
  formatter rewrites comments between names in a list.

Module rules, from the audit's `source` check:

- SANY parses every module with semantic analysis, level checking, and its
  linter, using the search path of the tool that reads the module, and every
  SANY message, warnings included, is a finding.
- SANY looks in the working directory before the search path, so the audit
  checks that it loaded every owned module from that module's file, and every
  library module from outside the project and the working directory, which
  leaves the TLA+ tools and the TLAPS library.
- Every `.tla` and `.cfg` file is listed in the policy with its role and sits
  in its role's directory. No module may take the name of a library module, and
  every library module a project loads must be on an allowlist.
- Specifications load only specifications. Systems load no proofs or models.
  Proofs load no models, models load no proofs, and only proofs may load
  TLAPS's library.
- Constants and variables live in specification and system modules. Each has a
  doc comment and an Apalache `@type` annotation, and no constant is an
  operator. Every definition has a doc comment, and every definition outside
  the proofs has a `@type` annotation, so Apalache type-checks the whole
  design.
- Outside the proofs, definitions, assumptions, and instance substitutions use
  no `CHOOSE`, unbounded quantifier, temporal quantifier, or recursive
  function, and no module uses
  `RECURSIVE`. TLC can check `CHOOSE` only for the value it happens to pick,
  so a model could pass for a reason the specification does not give; an
  exception needs a reason in the policy. TLC and Apalache cannot enumerate an
  unbounded quantifier or check a temporal one, and nothing checks that
  recursion ends.
- No PlusCal, whose translation would put generated code in a hand-written
  module, and no TLAPS backend pragma syntax.
- Assumptions are named, documented `ASSUME`s in specification and system
  modules, where TLC checks them against every model's constants. `AXIOM` is
  banned.
- Theorems are named, documented, and live in proof modules. Every step has a
  proof: no claim lacks one, and none is `OMITTED`. Proofs may cite only the
  TLAPS pragmas on the audit's allowlist, which leaves out Zenon and Isabelle,
  so that Z3 and cvc5 each prove every step that does not cite `PTL`. A cited
  library theorem needs a `_proofs` companion module, which `tla:prove`
  proves again, and so does every library theorem a companion cites.
- Every specification and system defines `Init`, `Next`, `vars`, and `Spec`.
  `vars` is a tuple of every variable, `Init` is a state predicate, `Next` is
  an action written as a disjunction of named actions, and `Spec` is
  `Init /\ [][Next]_vars` conjoined only with weak or strong fairness of
  `Next` or of a step `Next` takes: `WF_vars(A)` for a disjunct `A`, or
  `\A x \in S : WF_vars(A(x))` for a disjunct `\E x \in S : A(x)`, where `S`
  is a constant or a definition of constant level. Conjunctions, such
  quantifiers, and definitions without arguments may group these conditions.
  Every fair action is then a step of `Next`, so the specification is machine
  closed: fairness can neither restrict safety nor make a liveness property
  hold vacuously.
- Every system defines `Refinement == Contract!Spec` over an instance of a
  specification module, and every model module extends exactly one
  specification or system.
- Configurations use only `CONSTANT`, `SPECIFICATION Spec`, `INVARIANT`, and
  `PROPERTY`, so every model checks the whole state space of the real
  specification: no `INIT`, `NEXT`, state or action constraints, symmetry,
  views, aliases, or postconditions, and deadlock checking stays on.

Contracts between modules, models, theorems, and the policy, from the same
check:

- Every system has a passing model, and every specification is refined by a
  system. Each passing model overrides nothing and checks the inductive
  invariant of the module it extends, and each passing model of a system checks
  `PROPERTY Refinement`.
- Every invariant or property a passing model checks has a theorem, `Spec =>
  []I` or `Spec => P`, about the module's own `Spec`, and every such theorem
  is checked by a passing model, so a wrong statement shows as a counterexample
  before anyone proves it. A theorem about an instance does not count: its
  substitutions can fix the constants or replace the variables.
- Every checked invariant and property has a mutant: a violation model that
  replaces one system definition, which `Spec` uses and the checked formula
  does not, with one its model module defines, such as `Apply <- ApplyTwice`,
  and that TLC must find violating exactly that check. A mutant changes the
  design and never the claim, so a formula that holds in every behavior, such
  as a refinement whose mapping substitutes constants for the variables, cannot
  have one.
  A witness, such as `NeverSaturated`, is a model-module invariant TLC must
  find false, which shows the model reaches the states that matter.
- Unused definitions, constants, and instances are findings, and so is any
  policy entry that names nothing or that nothing needs.

Models, from `tla:test`:

- TLC checks every passing model breadth first with one worker, under two
  fingerprint polynomials. Each run must complete with no error or warning,
  an empty queue, and exactly the distinct-state count and depth the policy
  records: `MCCounter` finds 18 states to depth 8, and `MCCounterZero`, the
  model with a limit of zero, finds 3 to depth 2. A changed count is a finding
  until someone reviews why the state space changed.
- TLC must report coverage of actions and of expressions, and the coverage,
  summed over the passing models, must show every action taken in some
  reachable state and every expression evaluated. An action need not reach a
  new state: which action TLC credits with a new state depends on the order it
  tries them, and the last step of a terminating specification, which deadlock
  checking requires, leaves the state unchanged.
- Each violation model must report exactly one violation of the expected kind,
  with TLC's exit code for it, and nothing else.

Proofs, from `tla:prove`:

- `tlapm --strict --cleanfp` proves every proof module twice from an empty
  cache: with Z3 alone, through TLAPS's own parser, and with cvc5 alone,
  through SANY. Steps that cite `PTL` go to LS4 in both runs. Each run must
  print that it proved every obligation, since tlapm exits 0 even when a
  backend fails on one.
- The library theorems a proof cites are proved again from their `_proofs`
  companions, with TLAPS's default backends, and Isabelle checks every proof
  Zenon finds. A proof Isabelle rejects fails the run, though tlapm records it
  as a success.

Symbolic checks, from `tla:symbolic`, with both Z3 and cvc5:

- Apalache type-checks every specification, system, and model module.
- Apalache checks each passing model's configuration to TLC's depth.
- For each passing model's constants, Apalache proves that the inductive
  invariant of the module the model checks holds in every initial state, is
  preserved by every step from any state that satisfies it, and implies every
  invariant the model checks.
  Apalache takes `INIT` and `NEXT` from a configuration file over its
  command-line options, so the audit writes a configuration for each check,
  and requires Apalache's logs to name the predicates and the solver it used.

The audit's own build, from `tla:build`:

- `javac --release 25` with every lint but `path` and every doclint check, as
  errors.
- Error Prone with every check, including those disabled by default and its
  suggestions, as errors, and NullAway with full JSpecify semantics over the
  null-marked audit package, including `Optional.get()` on a possibly empty
  `Optional`. Every reassigned local is marked `@Var`, and records copy the
  collections they hold, except the two that accumulate coverage and findings.

Reproducibility, from `tla:reproduce`: the tracked and unignored files are
copied to a fresh directory, and the whole gate runs there with no network and
an empty home directory. The run must leave the home directory and the sources
untouched, and compile audit classes identical, byte for byte, to the
original build.

## Exceptions

Exceptions live in `audit/Policy.java`, each with a comment that says why.
`CHOOSE_EXCEPTIONS` names definitions that may use `CHOOSE`; the template has
none. The library allowlists name every standard and TLAPS library module the
project loads. The audit rejects an entry once nothing needs it.

Error Prone 2.53.0 crashes in its `UnnecessarilyFullyQualified` check when a
top-level type in the single-segment `audit` package has a name on Error
Prone's list of bad nested-class names, such as `Key`, `Type`, or `Builder`,
and the type is inferred. Give audit types other names.

## Not Included

These guards are impossible with the pinned toolchain, or would weaken the
profile:

- Formatting proof modules: the formatter joins each step's `BY` onto the
  step's line and puts a space before every comma, and on `CounterProofs` it
  writes a 112-character line, which the 80-column rule rejects.
  Proof modules pass every other text rule.
- Random simulation: every model is checked exhaustively, which covers every
  behavior simulation could sample.
- Zenon and Isabelle as a third proof of every step: on `CounterProofs`,
  Zenon alone fails 3 of the 46 obligations and Isabelle's `auto` fails 2, all
  of which Z3 and cvc5 each prove.
- A second backend for temporal steps: TLAPS ships one decision procedure for
  propositional temporal logic, LS4, beside `ptl_to_trp`, its translator.
  Temporal proofs still pass through both TLAPS runs, and TLC checks every
  temporal property.
- javac's `path` lint: the `tla2tools.jar` manifest names CommunityModules
  jars the release does not ship, so the lint would fail every build.
- Error Prone's `Java8ApiChecker`, which checks compatibility with Java 8
  while the audit targets 25, and `ImmutableMemberCollection`, which asks for
  Guava's collection types. The audit has no Guava; its records copy their
  collections instead.
- macOS and Windows: TLAPS is pinned for Linux only, and the reproducibility
  check needs Linux namespaces.
