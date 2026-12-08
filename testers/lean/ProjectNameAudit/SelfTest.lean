import ProjectNameAudit.Environment
import ProjectNameAudit.Source

/-!
# Audit self-test

Proves that audit rules fire. Each case is a small project: a specification
module and a library module that imports it, which together break one rule, in one
or more of its forms. The case runs the format, source, and environment checks on
that project, with its own policy exceptions, and must report a finding containing
each expected text, and none containing a text it rules out.
Control cases must produce no finding at all, so the rules also prove they do
not fire on compliant code. Each case runs in its own process, since every
import of a module in one process keeps another copy of it in memory, and in a
temporary project directory that holds its build output, so the self-test needs
none of the project's. Every case also checks that the walk of its compiled
code runs out of fuel when given too little, and one control requires that its
code reaches compiler-generated functions, so that check is exercised.

Probes run one check, in a child process, on a temporary project that breaks
its rules, and require findings containing each expected text, and none
containing a text they rule out. One runs
`source` on a module whose `#eval` would end the process with a success code,
which passes only if the check never runs it.
-/

namespace ProjectNameAudit

open Lean System

/-- A pair of sources that must produce findings containing each text in `expected`, or no
finding when `expected` is empty, and no finding containing a text in `absent`. -/
structure SelfTestCase where
  /-- What the case breaks. -/
  name : String
  /-- The complete source of the specification module, `ProjectName.Spec.SelfTest`. -/
  spec : String
  /-- The complete source of the library module, `ProjectName.SelfTest`. -/
  source : String
  /-- Texts the findings must each contain; empty for a control. -/
  expected : List String
  /-- Texts no finding may contain: findings a rule must not report alongside another's. -/
  absent : List String := []
  /-- The policy exceptions the environment rules apply. -/
  exceptions : Exceptions := {}
  /-- Where the modules compile to, relative to the case's project directory. -/
  buildDir : String := ".lake/build/lib/lean"
  /-- The roles of the owned modules the environment rules cover, by default those the
  `environment` check covers. -/
  roles : List Role := [.spec, .library, .executable]
  /-- Further owned modules, each its name and complete source, compiled in order after the
  library module. The last one, if any, is the root the environment rules import in place of the
  library module, so it imports the others. -/
  modules : List (Name × String) := []
  /-- Whether some declaration's compiled code must reach a compiler-generated function. A control
  that sets it fails unless it exercises the walk of generated code. -/
  reachesGenerated : Bool := false

/-- Joins source lines, each ending in a newline. -/
def lines (parts : List String) : String :=
  String.join (parts.map (fun (part : String) => part ++ "\n"))

/-- A compliant contract that has no uniqueness theorem. -/
def contractSpec : String :=
  lines
    ["/-! Clean specification. -/",
     "",
     "namespace SelfTest",
     "",
     "/-- `double` adds a count to itself. -/",
     "def DoubleSpec (double : Nat → Nat) : Prop :=",
     "  ∀ (count : Nat), double count = count + count",
     "",
     "end SelfTest"]

/-- A compliant definition that meets its contract through a `where` helper, which needs no
contract of its own, reused by cases that break one thing. -/
def cleanSource : String :=
  lines
    ["import ProjectName.Spec.SelfTest",
     "",
     "/-! Clean. -/",
     "",
     "namespace SelfTest",
     "",
     "/-- Doubles. -/",
     "def double (count : Nat) : Nat :=",
     "  sum count count",
     "where",
     "  /-- Adds two counts. -/",
     "  sum (count : Nat) (other : Nat) : Nat :=",
     "    count + other",
     "",
     "/-- `double` meets its contract. -/",
     "theorem double_spec : DoubleSpec double := by",
     "  intro (count : Nat)",
     "  rfl",
     "",
     "end SelfTest"]

/-- Inserts a declaration into a clean source, before its namespace closes. -/
def withDecl (decl : String) (source : String := cleanSource) : String :=
  source.replace "end SelfTest\n" (decl ++ "\nend SelfTest\n")

/-- A compliant contract with its uniqueness theorem, reused by cases that break the library. -/
def cleanSpec : String :=
  withDecl (lines
    ["/-- At most one function meets `DoubleSpec`. -/",
     "theorem DoubleSpec.unique (first : Nat → Nat) (second : Nat → Nat)",
     "    (hFirst : DoubleSpec first) (hSecond : DoubleSpec second) : first = second := by",
     "  funext (count : Nat)",
     "  exact (hFirst count).trans (hSecond count).symm"]) contractSpec

/-- A private definition whose compiled code calls the unsafe `Array.ugetBorrowed`, from the
array loop the compiler specializes for it. -/
def arrayTotal : String :=
  lines
    ["/-- Adds every value. -/",
     "private def total (values : Array Nat) : Nat :=",
     "  values.foldl (fun (sum : Nat) (value : Nat) => sum + value) 0"]

/-- Cases that break only the library module, as name, source, and expected texts. -/
def libraryCases : List (String × String × List String) :=
  [⟨"clean control", cleanSource, []⟩,
    ⟨"sorry", withDecl (lines
        ["/-- Unproved. -/",
         "theorem unproved : double 1 = 2 := by",
         "  sorry"]),
      ["banned keyword `sorry`", "depends on axioms [sorryAx]"]⟩,
    ⟨"axiom", withDecl (lines
        ["/-- Assumed. -/",
         "axiom assumed : double 1 = 3"]), ["declares an axiom", "banned keyword `axiom`"]⟩,
    ⟨"native_decide", withDecl (lines
        ["/-- Native. -/",
         "theorem native : double 1 = 2 := by",
         "  native_decide"]),
      ["depends on axioms [SelfTest.native._native.native_decide.ax",
        "banned keyword `native_decide`"]⟩,
    ⟨"decide +native", withDecl (lines
        ["/-- Native. -/",
         "theorem native : double 1 = 2 := by",
         "  decide +native"]),
      ["native evaluation bypasses the kernel",
        "depends on axioms [SelfTest.native._native.decide.ax"]⟩,
    ⟨"decide (native := true)", withDecl (lines
        ["/-- Native. -/",
         "theorem native : double 1 = 2 := by",
         "  decide (native := true)"]),
      ["native evaluation bypasses the kernel",
        "depends on axioms [SelfTest.native._native.decide.ax"]⟩,
    ⟨"Classical.choice", withDecl (lines
        ["/-- Classical. -/",
         "theorem classical (count : Nat) :",
         "    double count = 0 ∨ ¬double count = 0 :=",
         "  Classical.em (double count = 0)"]),
      ["depends on axioms [Classical.choice"]⟩,
    ⟨"partial", withDecl (lines
        ["/-- Loops. -/",
         "partial def spin (count : Nat) : Nat :=",
         "  spin count"]),
      ["declares an opaque constant", "banned keyword `partial`"]⟩,
    ⟨"unsafe", withDecl (lines
        ["/-- Unsafe. -/",
         "unsafe def raw (count : Nat) : Nat :=",
         "  count"]),
      ["is unsafe", "banned keyword `unsafe`"]⟩,
    ⟨"noncomputable", withDecl (lines
        ["/-- Chosen. -/",
         "noncomputable def chosen (count : Nat) : Nat :=",
         "  Classical.choose ⟨count, rfl⟩"]),
      ["is noncomputable", "banned keyword `noncomputable`"]⟩,
    ⟨"implemented_by", withDecl (lines
        ["/-- Replaced. -/",
         "@[implemented_by double]",
         "def slow (count : Nat) : Nat :=",
         "  2 * count"]),
      ["has its code replaced", "banned attribute `implemented_by`"]⟩,
    ⟨"extern", withDecl (lines
        ["/-- External. -/",
         "@[extern \"c_double\"]",
         "def external (count : Nat) : Nat :=",
         "  count"]),
      ["has an external implementation", "compiles to external `SelfTest.external`",
        "banned keyword `extern`", "banned attribute `extern`"]⟩,
    ⟨"unsafe call in compiled code", withDecl arrayTotal,
      ["compiled code calls unsafe `Array.ugetBorrowed`"]⟩,
    ⟨"missing contract", withDecl (lines
        ["/-- Triples. -/",
         "def triple (count : Nat) : Nat :=",
         "  count * 3",
         "",
         "/-- A statement that mentions `triple` but says nothing about it. -/",
         "theorem triple_self : triple 1 = triple 1 := by",
         "  rfl"]),
      ["SelfTest.triple: meets no contract"]⟩,
    ⟨"module not imported", lines
        ["/-! Imports no specification. -/",
         "",
         "namespace SelfTest",
         "",
         "/-- A fact. -/",
         "theorem two : 1 + 1 = 2 := by",
         "  decide",
         "",
         "end SelfTest"],
      ["ProjectName.Spec.SelfTest: owned module is not imported by the audited roots"]⟩,
    ⟨"missing theorem docstring", withDecl (lines
        ["theorem double_zero : double 0 = 0 := by",
         "  rfl"]),
      ["has no docstring", "docBlameThm: theorem missing documentation string"]⟩,
    ⟨"Batteries linter", withDecl (lines
        ["/-- Returns its first count. -/",
         "private def first (count : Nat) (other : Nat) : Nat :=",
         "  count"]),
      ["unusedArguments: 1 unused argument"]⟩,
    ⟨"simp without only", withDecl (lines
        ["/-- A fact. -/",
         "theorem double_zero : double 0 = 0 := by",
         "  simp [double]"]),
      ["simplifier call without `only`"]⟩,
    ⟨"simp?", withDecl (lines
        ["/-- A fact. -/",
         "theorem double_zero : double 0 = 0 := by",
         "  simp? [double]"]),
      ["banned keyword `simp?`"]⟩,
    ⟨"untyped binder", withDecl (lines
        ["/-- A fact. -/",
         "theorem double_comm (count) : double count = count + count := by",
         "  rfl"]),
      ["declaration binder without a type"]⟩,
    ⟨"untyped definition binder", withDecl (lines
        ["/-- Quadruples. -/",
         "def quadruple (count) : Nat :=",
         "  double (double count)"]),
      ["declaration binder without a type"]⟩,
    ⟨"untyped fun", withDecl (lines
        ["/-- A fact. -/",
         "theorem double_fun : (fun count => double count) 1 = 2 := by",
         "  rfl"]),
      ["fun binder without a type"]⟩,
    ⟨"untyped let", withDecl (lines
        ["/-- Quadruples. -/",
         "def quadruple (count : Nat) : Nat :=",
         "  let twice := double count",
         "  double twice"]),
      ["let, have, where, or let rec definition without a type"]⟩,
    ⟨"untyped intro", withDecl (lines
        ["/-- A fact. -/",
         "theorem double_all : ∀ (count : Nat), double count = count + count := by",
         "  intro count",
         "  rfl"]),
      ["intro without a type"]⟩,
    ⟨"untyped ∀", withDecl (lines
        ["/-- A fact. -/",
         "theorem double_all : ∀ (count), double count = count + count := by",
         "  intro (count : Nat)",
         "  rfl"]),
      [": binder without a type; write `(name : Type)`", "∀ binder without a type"]⟩,
    ⟨"untyped implicit binder", withDecl (lines
        ["/-- A fact. -/",
         "theorem double_all : ∀ {count}, double count = count + count := by",
         "  intro (count : Nat)",
         "  rfl"]),
      [": binder without a type; write `(name : Type)`"]⟩,
    ⟨"untyped strict implicit binder", withDecl (lines
        ["/-- A fact. -/",
         "theorem double_all : ∀ ⦃count⦄, double count = count + count := by",
         "  intro (count : Nat)",
         "  rfl"]),
      [": binder without a type; write `(name : Type)`"]⟩,
    ⟨"untyped ∃", withDecl (lines
        ["/-- A fact. -/",
         "theorem double_hits : ∃ count, double count = 2 :=",
         "  ⟨1, rfl⟩"]),
      ["∃ binder without a type"]⟩,
    ⟨"untyped do binding", withDecl (lines
        ["/-- Reads a count. -/",
         "def readCount : IO Nat := do",
         "  let count ← pure 2",
         "  pure count"]),
      ["do binding without a type"]⟩,
    ⟨"missing result type", withDecl (lines
        ["/-- Quadruples. -/",
         "def quadruple (count : Nat) :=",
         "  double (double count)"]),
      ["definition without a result type"]⟩,
    ⟨"missing abbrev result type", withDecl (lines
        ["/-- Quadruples. -/",
         "abbrev quadruple (count : Nat) :=",
         "  double (double count)"]),
      ["definition without a result type"]⟩,
    ⟨"untyped binders in definitions", withDecl (lines
        ["/-- Quadruples, under a contract clause that binds an untyped name. -/",
         "def quadruple (count : Nat) : Nat",
         "  given bound",
         "  := double (double count)",
         "",
         "example := double 2",
         "",
         "/-- A pair with an untyped field. -/",
         "structure Pair where",
         "  first := 0",
         "",
         "example : { count // count > 0 } := ⟨1, by decide⟩",
         "",
         "/-- Adds a count to its triple, through untyped helpers. -/",
         "def quadrupleAgain (count : Nat) : Nat :=",
         "  triple count + go count 0",
         "where",
         "  /-- Triples. -/",
         "  triple value : Nat := value * 3",
         "  /-- Adds a count to a total. -/",
         "  go",
         "    | 0, total => total",
         "    | steps + 1, total => go steps (total + 1)",
         "",
         "example : Inhabited (Nat → Nat) where",
         "  default value := value"]),
      ["declaration binder without a type", "definition without a result type",
        "structure field without a type", "subtype binder without a type",
        "let, have, where, or let rec binder without a type",
        "let, have, where, or let rec definition without a type",
        "structure instance field binder without a type"]⟩,
    ⟨"untyped parenthesized structure field", withDecl (lines
        ["/-- A pair with an untyped field. -/",
         "structure Pair where",
         "  (first := 0)"]),
      ["structure field without a type"]⟩,
    ⟨"untyped do and ⇓ binders", withDecl (lines
        ["example : IO Unit := do",
         "  try",
         "    pure ()",
         "  catch error =>",
         "    throw error",
         "  erased count := 1",
         "  pure ()",
         "",
         "open Std.Do in",
         "example : PostCond Nat .pure := ⇓ count => ⌜count = 1⌝"])
        ("import Std.Do\n" ++ cleanSource),
      ["catch without a type", "erased binding without a type", "⇓ binder without a type"]⟩,
    ⟨"untyped ⇓? binder", withDecl (lines
        ["open Std.Do in",
         "example : PostCond Nat .pure := ⇓? count => ⌜count = 1⌝"])
        ("import Std.Do\n" ++ cleanSource),
      ["⇓ binder without a type"]⟩,
    ⟨"untyped tactic binders", withDecl (lines
        ["example : ∀ (count : Nat), True := by",
         "  intro",
         "  trivial",
         "",
         "example : (fun (count : Nat) => count) = id := by",
         "  funext count",
         "  rfl",
         "",
         "example : ∀ (count : Nat), True := by",
         "  rintro count",
         "  trivial",
         "",
         "example : (fun (count : Nat) => count) = id := by",
         "  ext",
         "  rfl",
         "",
         "example : (fun (count : Nat) => count) = id := by",
         "  ext1",
         "  rfl",
         "",
         "example : (fun (count : Nat) => count + 0) = id := by",
         "  conv =>",
         "    lhs",
         "    ext count",
         "",
         "example : (fun (count : Nat) => count + 0) = id := by",
         "  conv =>",
         "    lhs",
         "    intro count"]),
      ["intro without a type", "funext without a type", "pattern introduced without a type",
        "ext introduces the variables its patterns leave out without types",
        "ext1 without patterns introduces variables without types",
        "conv's ext introduces variables without types",
        "name bound by syntax that the binder rule does not accept"]⟩,
    ⟨"funext without a variable", withDecl (lines
        ["example : (fun (count : Nat) => count) = id := by",
         "  funext",
         "  rfl"]),
      ["funext without a type"]⟩,
    ⟨"obtain without a value", withDecl (lines
        ["example (h : ∃ (count : Nat), count = 1) : True := by",
         "  obtain ⟨count, hCount⟩",
         "  trivial"]),
      ["pattern introduced without a type"]⟩,
    ⟨"binder forms that cannot state a type", withDecl (lines
        ["example : Nat → Nat := fun",
         "  | 0 => 1",
         "  | count + 1 => count",
         "",
         "example : ∀ (count : Nat), count = count := by",
         "  intro",
         "  | count => rfl",
         "",
         "example : IO Unit := do",
         "  try",
         "    pure ()",
         "  catch",
         "    | error => throw error",
         "",
         "example : Inhabited (Nat → Nat) where",
         "  default",
         "    | 0 => 1",
         "    | count + 1 => count",
         "",
         "example : ∀ (count : Nat), count = count := by",
         "  intros count",
         "  rfl",
         "",
         "example : ∀ count ∈ [1, 2], count > 0 := by",
         "  decide",
         "",
         "example : (· + 1) 1 = 2 := by",
         "  rfl",
         "",
         "/-- Counts down. -/",
         "def countdown : Nat → Nat",
         "  | 0 => 0",
         "  | count + 1 => countdown count",
         "termination_by count => count",
         "",
         "example (count : Nat) : count = count := by",
         "  generalize h : count = other",
         "  rfl",
         "",
         "example : True := by",
         "  extract_lets value",
         "  trivial"]),
      ["fun with match alternatives", "intro with match alternatives",
        "catch with match alternatives", "structure instance field with match alternatives",
        "intros cannot state types", "binder predicate cannot state",
        "`·` stands for an argument without a type", "termination_by binders cannot state types",
        "generalize cannot state", "extract_lets cannot state"]⟩,
    ⟨"∃ binder predicate", withDecl (lines
        ["example : ∃ count > 0, count = 1 :=",
         "  ⟨1, by decide, rfl⟩"]),
      ["binder predicate cannot state"]⟩,
    ⟨"conv extract_lets", withDecl (lines
        ["example : True := by",
         "  conv =>",
         "    extract_lets value"]),
      ["extract_lets cannot state"]⟩,
    ⟨"patterns that destructure nothing", withDecl (lines
        ["example : Nat :=",
         "  let (count) := 1",
         "  count",
         "",
         "example : IO Unit := do",
         "  let (count) ← pure 1",
         "  let other := count | pure ()",
         "  if let third := other then pure () else pure ()",
         "  for fourth in [third] do",
         "    pure ()",
         "",
         "example : True := by",
         "  obtain h := trivial",
         "  exact h",
         "",
         "example : True := by",
         "  rcases trivial with h",
         "  exact h"]),
      ["let or have pattern that destructures nothing", "do pattern that destructures nothing",
        "`|` alternative never runs", "`else` branch never runs",
        "for loop variable without a type", "obtain pattern that destructures nothing",
        "rcases pattern that destructures nothing"]⟩,
    ⟨"term if let pattern that destructures nothing", withDecl (lines
        ["example : Nat := if let count := 1 then count else 0"]),
      ["`else` branch never runs"]⟩,
    ⟨"named pattern that destructures nothing", withDecl (lines
        ["example : Nat :=",
         "  let count@_ := 1",
         "  count"]),
      ["let or have pattern that destructures nothing"]⟩,
    ⟨"pattern with an empty type ascription", withDecl (lines
        ["example : Nat :=",
         "  let (count :) := 1",
         "  count"]),
      ["let or have pattern that destructures nothing"]⟩,
    ⟨"hole pattern", withDecl (lines
        ["example : Nat :=",
         "  let (_) := 1",
         "  0"]),
      ["let or have pattern that destructures nothing"]⟩,
    ⟨"obtain pattern in parentheses", withDecl (lines
        ["example : True := by",
         "  obtain (h) := trivial",
         "  exact h"]),
      ["obtain pattern that destructures nothing"]⟩,
    ⟨"explicit obtain pattern", withDecl (lines
        ["example : True := by",
         "  obtain @h := trivial",
         "  exact h"]),
      ["obtain pattern that destructures nothing"]⟩,
    ⟨"obtain hole pattern", withDecl (lines
        ["example : True := by",
         "  obtain _ := trivial",
         "  trivial"]),
      ["obtain pattern that destructures nothing"]⟩,
    ⟨"obtain without a pattern", withDecl (lines
        ["example : True := by",
         "  obtain := trivial",
         "  trivial"]),
      ["obtain pattern that destructures nothing"]⟩,
    ⟨"binder with an empty type ascription", withDecl (lines
        ["example : Nat → Nat := fun (count :) => count"]),
      ["fun binder without a type"]⟩,
    ⟨"identifier binders without types", withDecl (lines
        ["example : True := by",
         "  mhave h := trivial",
         "  mreplace h := trivial",
         "  mspecialize_pure h => g",
         "  mdup h => g",
         "  trivial",
         "",
         "example : Nat := let_mvar% ?count := 1; 2",
         "",
         "example (e : Nat) : Bool :=",
         "  match_expr e with",
         "  | whole@Nat.succ _ => true",
         "  | _ => false"])
        ("import Std.Tactic.Do\n" ++ cleanSource),
      ["mhave without a type", "mreplace without a type", "mspecialize_pure cannot state",
        "mdup cannot state", "let_mvar% binds a metavariable", "match_expr and let_expr patterns"]⟩,
    ⟨"match_expr pattern argument", withDecl (lines
        ["example (e : Nat) : Bool :=",
         "  match_expr e with",
         "  | Nat.succ previous => true",
         "  | _ => false"]),
      ["match_expr and let_expr patterns"]⟩,
    ⟨"Batteries tactics without patterns or types", withDecl (lines
        ["example (p : Prop) (h : ¬¬p) : p := by",
         "  by_contra",
         "  exact h ‹_›",
         "",
         "example (f : Nat → Nat) (g : Nat → Nat) (h : ∀ (x : Nat), f x = g x) : f = g := by",
         "  rcongr",
         "  exact h _"])
        ("import Batteries.Tactic.Congr\nimport Batteries.Tactic.Init\n" ++ cleanSource),
      ["by_contra without a type", "rcongr introduces the variables its patterns leave out"]⟩,
    ⟨"congr with without patterns", withDecl (lines
        ["example (f : Nat → Nat) (g : Nat → Nat) (h : ∀ (x : Nat), f x = g x) : f = g := by",
         "  congr with",
         "  exact h _"])
        ("import Batteries.Tactic.Congr\nimport Batteries.Tactic.Init\n" ++ cleanSource),
      ["congr ... with introduces the variables its patterns leave out"]⟩,
    ⟨"untyped by_contra pattern", withDecl (lines
        ["example (p : Prop) (h : ¬¬p) : p := by",
         "  by_contra hn",
         "  exact h hn"])
        ("import Batteries.Tactic.Congr\nimport Batteries.Tactic.Init\n" ++ cleanSource),
      ["pattern introduced without a type"]⟩,
    ⟨"extensionality tactics with typed patterns", withDecl (lines
        ["example : (fun (first : Nat) (second : Nat) => first + second) =",
         "    (fun (first : Nat) (second : Nat) => second + first) := by",
         "  ext (first : Nat)",
         "  exact Nat.add_comm _ _",
         "",
         "example (f : Nat → Nat → Nat) (g : Nat → Nat → Nat)",
         "    (h : ∀ (x : Nat) (y : Nat), f x y = g x y) : f = g := by",
         "  rcongr (x : Nat)",
         "  exact h _ _",
         "",
         "example (f : Nat → Nat → Nat) (g : Nat → Nat → Nat)",
         "    (h : ∀ (x : Nat) (y : Nat), f x y = g x y) : f = g := by",
         "  congr 1 with (x : Nat)",
         "  exact h _ _",
         "",
         "example : (fun (count : Nat) => count + 0) = id := by",
         "  conv =>",
         "    lhs",
         "    ext",
         "    rw [Nat.add_zero]",
         "  rfl"])
        ("import Batteries.Tactic.Congr\nimport Batteries.Tactic.Init\n" ++ cleanSource),
      ["ext introduces the variables its patterns leave out without types",
        "rcongr introduces the variables its patterns leave out without types",
        "congr ... with introduces the variables its patterns leave out without types",
        "conv's ext introduces variables without types"]⟩,
    ⟨"hole result type", withDecl (lines
        ["example : _ := (1 : Nat)"]),
      ["a hole is not a type"]⟩,
    ⟨"hole result type in parentheses", withDecl (lines
        ["example : (_) := (1 : Nat)"]),
      ["a hole is not a type"]⟩,
    ⟨"synthetic hole type", withDecl (lines
        ["example : Nat :=",
         "  let count : ?_ := 1",
         "  count"]),
      ["a hole is not a type"]⟩,
    ⟨"named synthetic hole type", withDecl (lines
        ["example : Nat :=",
         "  let count : ?width := 1",
         "  count"]),
      ["a hole is not a type"]⟩,
    ⟨"hole suffices type", withDecl (lines
        ["example : True := by",
         "  suffices h : _ by trivial",
         "  trivial"]),
      ["a hole is not a type"]⟩,
    ⟨"hole fun binder type", withDecl (lines
        ["example : Nat → Nat := fun (count : _) => count"]),
      ["a hole is not a type"]⟩,
    ⟨"hole explicit binder type", withDecl (lines
        ["example (count : _) : Nat := 0"]),
      ["a hole is not a type"]⟩,
    ⟨"hole implicit binder type", withDecl (lines
        ["example {count : _} : Nat := 0"]),
      ["a hole is not a type"]⟩,
    ⟨"hole strict implicit binder type", withDecl (lines
        ["example ⦃count : _⦄ : Nat := 0"]),
      ["a hole is not a type"]⟩,
    ⟨"hole instance binder type", withDecl (lines
        ["example [_] : Nat := 0"]),
      ["a hole is not a type"]⟩,
    ⟨"hole ∃ binder type", withDecl (lines
        ["example : Prop := ∃ count : _, count = 1"]),
      ["a hole is not a type"]⟩,
    ⟨"hole bracketed ∃ binder type", withDecl (lines
        ["example : Prop := ∃ (count : _), count = 1"]),
      ["a hole is not a type"]⟩,
    ⟨"hole subtype binder type", withDecl (lines
        ["example : Type := { count : _ // count = 1 }"]),
      ["a hole is not a type"]⟩,
    ⟨"hole catch type", withDecl (lines
        ["example : IO Unit := do",
         "  try",
         "    pure ()",
         "  catch error : _ =>",
         "    throw error"]),
      ["a hole is not a type"]⟩,
    ⟨"hole rintro pattern type", withDecl (lines
        ["example : ∀ (count : Nat), True := by",
         "  rintro (count : _)",
         "  trivial"]),
      ["a hole is not a type"]⟩,
    ⟨"hole rintro type", withDecl (lines
        ["example : ∀ (count : Nat), True := by",
         "  rintro count : _",
         "  trivial"]),
      ["a hole is not a type"]⟩,
    ⟨"hole obtain type", withDecl (lines
        ["example : True := by",
         "  obtain h : _ := trivial",
         "  trivial"]),
      ["a hole is not a type"]⟩,
    ⟨"hole rcases pattern type", withDecl (lines
        ["example : True := by",
         "  rcases trivial with h : _",
         "  trivial"]),
      ["a hole is not a type"]⟩,
    ⟨"hole by_contra type", withDecl (lines
        ["example (p : Prop) (h : ¬¬p) : p := by",
         "  by_contra hn : _",
         "  exact h hn"])
        ("import Batteries.Tactic.Congr\nimport Batteries.Tactic.Init\n" ++ cleanSource),
      ["a hole is not a type"]⟩,
    ⟨"hole mhave type", withDecl (lines
        ["example : True := by",
         "  mhave h : _ := trivial",
         "  trivial"])
        ("import Std.Tactic.Do\n" ++ cleanSource),
      ["a hole is not a type"]⟩,
    ⟨"hole mreplace type", withDecl (lines
        ["example : True := by",
         "  mreplace h : _ := trivial",
         "  trivial"])
        ("import Std.Tactic.Do\n" ++ cleanSource),
      ["a hole is not a type"]⟩,
    ⟨"hole grind have type", withDecl (lines
        ["example : True := by",
         "  grind =>",
         "    have h : _",
         "    finish"]),
      ["a hole is not a type"]⟩,
    ⟨"several targets bound without destructuring", withDecl (lines
        ["example : True := by",
         "  obtain ⟨h, g⟩ := trivial, trivial",
         "  exact h",
         "",
         "example : Nat := by",
         "  obtain ⟨first, second⟩ := (1 : Nat), (2 : Nat)",
         "  exact first + second",
         "",
         "example : True := by",
         "  obtain ⟨⟨h⟩, g⟩ := trivial, trivial",
         "  exact g",
         "",
         "example : True := by",
         "  obtain ⟨first, second, third⟩ := trivial, trivial, trivial",
         "  exact first"]),
      ["obtain with several targets binds one without destructuring it"]⟩,
    ⟨"first of several targets bound without destructuring", withDecl (lines
        ["example : True := by",
         "  obtain ⟨h, (g : True)⟩ := trivial, trivial",
         "  exact h"]),
      ["obtain with several targets binds one without destructuring it"]⟩,
    ⟨"alternatives over several targets", withDecl (lines
        ["example : True := by",
         "  obtain ⟨(h : True), (g : True)⟩ | ⟨(h : True), (g : True)⟩ := trivial, trivial",
         "  trivial"]),
      ["obtain with several targets binds one without destructuring it"]⟩,
    ⟨"rcases with several targets and one type", withDecl (lines
        ["example : True := by",
         "  rcases ⟨trivial, trivial⟩, trivial with ⟨(h : True), (g : True)⟩ : True ∧ True",
         "  exact h"]),
      ["rcases with several targets binds one without destructuring it"]⟩,
    ⟨"last of several targets bound without destructuring", withDecl (lines
        ["example : True := by",
         "  obtain ⟨(h : True), g⟩ := trivial, trivial",
         "  exact g"]),
      ["obtain with several targets binds one without destructuring it"]⟩,
    ⟨"target without a component", withDecl (lines
        ["example : True := by",
         "  obtain ⟨(h : True)⟩ := trivial, trivial",
         "  exact h"]),
      ["obtain with several targets binds one without destructuring it"]⟩,
    ⟨"several targets with one type", withDecl (lines
        ["example : True := by",
         "  obtain ⟨(h : True), (g : True)⟩ : True ∧ True := ⟨trivial, trivial⟩, trivial",
         "  exact h"]),
      ["obtain with several targets binds one without destructuring it"]⟩,
    ⟨"rcases with several targets", withDecl (lines
        ["example : True := by",
         "  rcases trivial, trivial with ⟨h, g⟩",
         "  exact h",
         "",
         "example : True := by",
         "  rcases trivial, trivial",
         "  trivial"]),
      ["rcases with several targets binds one without destructuring it"]⟩,
    ⟨"untyped erased binding with ←", withDecl (lines
        ["example : IO Unit := do",
         "  erased count ← pure 1",
         "  erased mut other ← pure 2",
         "  pure ()"]),
      ["erased binding without a type; write `erased name : Type ←"]⟩,
    ⟨"holes under type ascriptions", withDecl (lines
        ["example : Nat :=",
         "  let count : (_ :) := 1",
         "  count",
         "",
         "example : Nat → Nat := fun (count : (_ :)) => count",
         "",
         "example : Nat → Nat := by",
         "  intro (count : (_ :))",
         "  exact count",
         "",
         "example : True :=",
         "  have h : (_ :) := trivial",
         "  h",
         "",
         "example : ∀ count : (_ :), count = count := fun (count : Nat) => rfl",
         "",
         "example : Nat :=",
         "  let count : (_ : Type) := 1",
         "  count",
         "",
         "example : Nat :=",
         "  let count : (?_ : Type) := 1",
         "  count"]),
      ["a hole is not a type"]⟩,
    ⟨"holes inside larger types", withDecl (lines
        ["example : List Nat :=",
         "  let items : List _ := [1]",
         "  items",
         "",
         "example : Nat :=",
         "  let count : id _ := (1 : Nat)",
         "  count"]),
      ["a hole is not a type"]⟩,
    ⟨"hole structure instance type", withDecl (lines
        ["example : Nat × Nat :=",
         "  { fst := 1, snd := 2 : _ }"]),
      ["a hole is not a type"]⟩,
    ⟨"hole if hypothesis type", withDecl (lines
        ["example (count : Nat) : Nat :=",
         "  if h : count = _ then 0 else count"]),
      ["a hole is not a type"]⟩,
    ⟨"hole tactic if hypothesis type", withDecl (lines
        ["example (count : Nat) : count = count := by",
         "  if h : count = _ then rfl else rfl"]),
      ["a hole is not a type"]⟩,
    ⟨"hole do if hypothesis type", withDecl (lines
        ["example (count : Nat) : IO Nat := do",
         "  if h : count = _ then",
         "    return 0",
         "  return count"]),
      ["a hole is not a type"]⟩,
    ⟨"hole by_cases hypothesis type", withDecl (lines
        ["example (count : Nat) : count = count := by",
         "  by_cases h : count = _",
         "  all_goals rfl"]),
      ["a hole is not a type"]⟩,
    ⟨"hole clear_value value", withDecl (lines
        ["example : True := by",
         "  let count : Nat := 1",
         "  clear_value (h : count = _)",
         "  trivial"]),
      ["a hole is not a type"]⟩,
    ⟨"hole clear_value variable", withDecl (lines
        ["example : True := by",
         "  let count : Nat := 1",
         "  clear_value (h : _ = 1)",
         "  trivial"]),
      ["a hole is not a type"]⟩,
    ⟨"hole triple monad", withDecl (lines
        ["open Std.WP in",
         "example : Prop := ⦃True⦄ (m := _) (pure 1 : Id Nat) ⦃fun (r : Nat) => r = 1⦄"])
        ("import Std.WP\n" ++ cleanSource),
      ["a hole is not a type"]⟩,
    ⟨"hole show type", withDecl (lines
        ["example : double 1 = 2 :=",
         "  show double 1 = _ from rfl"]),
      ["a hole is not a type"]⟩,
    ⟨"hole show tactic type", withDecl (lines
        ["example : double 1 = 2 := by",
         "  show double 1 = _",
         "  rfl"]),
      ["a hole is not a type"]⟩,
    ⟨"hole instance type", withDecl (lines
        ["/-- Zero is the default. -/",
         "instance : Inhabited _ := ⟨(0 : Nat)⟩"]),
      ["a hole is not a type"]⟩,
    ⟨"hole variable type", withDecl (lines
        ["variable (count : _)"]),
      ["a hole is not a type"]⟩,
    ⟨"ellipsis in a type", withDecl (lines
        ["example : Nat :=",
         "  let pair : Prod .. := ((1 : Nat), (2 : Nat))",
         "  pair.1",
         "",
         "example : Nat :=",
         "  (((1 : Nat), (2 : Nat)) : Prod ..).1"]),
      ["a hole is not a type"]⟩,
    ⟨"structure instance ellipsis in a type", withDecl (lines
        ["example : ({ fst := Nat, .. } : Type × Type) = (Nat, Nat) := rfl"]),
      ["a hole is not a type"]⟩,
    ⟨"typed binder forms control", withDecl (lines
        ["example : Nat :=",
         "  let twice (count : Nat) : Nat := count + count",
         "  twice 1",
         "",
         "example : Nat :=",
         "  go [1, 2]",
         "where",
         "  /-- Adds the counts. -/",
         "  go : List Nat → Nat",
         "    | [] => 0",
         "    | head :: tail => head + go tail",
         "",
         "example : { count : Nat // count > 0 } := ⟨1, by decide⟩",
         "",
         "example : Inhabited (Nat → Nat) where",
         "  default (count : Nat) := count",
         "",
         "example : IO Unit := do",
         "  try",
         "    pure ()",
         "  catch error : IO.Error =>",
         "    throw error",
         "  let (first, second) : Nat × Nat ← pure (1, 2)",
         "  for (count : Nat) in [first, second] do",
         "    if let some _ := some count then",
         "      pure ()",
         "  let some _ := some first | pure ()",
         "  pure ()",
         "",
         "example (pair : Nat × Nat) : Nat :=",
         "  let (first, second) := pair",
         "  first + second",
         "",
         "example : (fun (count : Nat) => count) = id := by",
         "  ext1 (count : Nat)",
         "  rfl",
         "",
         "example : (fun (first : Nat) (second : Nat) => first + second) =",
         "    (fun (first : Nat) (second : Nat) => second + first) := by",
         "  ext1 (first : Nat)",
         "  funext (second : Nat)",
         "  exact Nat.add_comm first second",
         "example : ∀ (count : Nat) (other : Nat), count + other = other + count := by",
         "  rintro (count : Nat) (other : Nat)",
         "  omega",
         "",
         "example : ∀ (count : Nat) (other : Nat), count + other = other + count := by",
         "  rintro count other : Nat",
         "  omega",
         "",
         "example : 1 = 1 ∨ 2 = 2 → True := by",
         "  rintro (first | second : 1 = 1 ∨ 2 = 2) <;> trivial",
         "",
         "example (h : ∃ (count : Nat), count = 1) : True := by",
         "  obtain ⟨count, hCount⟩ := h",
         "  trivial",
         "",
         "example (h : 1 = 1 ∨ 2 = 2) : True := by",
         "  rcases h with first | second <;> trivial",
         "",
         "example (count : Nat) : True := by",
         "  rcases h : count with _ | previous <;> trivial",
         "",
         "example (count : Nat) : count + 0 = count := by",
         "  cases count with",
         "  | zero => rfl",
         "  | succ previous => rfl",
         "",
         "example (count : Nat) : count + 0 = count := by",
         "  induction count",
         "  case zero => rfl",
         "  case succ previous ih => rfl",
         "",
         "example (count : Nat) : count + 0 = count := by",
         "  cases count",
         "  next => rfl",
         "  next previous => rfl",
         "",
         "example (count : Nat) : count + 0 = count := by",
         "  cases count",
         "  · rfl",
         "  · rename_i previous",
         "    rfl",
         "",
         "example (count : Nat) : count + 0 = count := by",
         "  cases count",
         "  · rfl",
         "  · conv =>",
         "      next previous => rw [Nat.add_zero]",
         "",
         "example (f : Nat → Nat) (h : ∀ (value : Nat), f value = 0) (count : Nat) :",
         "    f count = 0 := by",
         "  cases count",
         "  · exact h 0",
         "  · grind =>",
         "      rename_i previous",
         "      finish",
         "",
         "example (f : Nat → Nat) (h : ∀ (value : Nat), f value = 0) (count : Nat) :",
         "    f count = 0 := by",
         "  cases count",
         "  · exact h 0",
         "  · grind =>",
         "      next previous => finish",
         "",
         "example : True := by",
         "  obtain ⟨count, hCount⟩ : ∃ (count : Nat), count = 1",
         "  · exact ⟨1, rfl⟩",
         "  · trivial",
         "",
         "example (h : ∃ (count : Nat), count = 1) : True := by",
         "  have ⟨count, hCount⟩ := h",
         "  trivial",
         "",
         "example (count : Nat) (other : Nat) (h : count + 1 = other + 1) : count = other := by",
         "  injection h with hEq",
         "",
         "example (count : Nat) : count = count := by",
         "  if h : count = 0 then rfl else rfl",
         "",
         "example (count : Nat) : Nat :=",
         "  if h : count = 0 then 0 else count",
         "",
         "example : True := by",
         "  let count : Nat := 1",
         "  clear_value (h : count = 1)",
         "  trivial",
         "",
         "example : True := by",
         "  by_cases h : 1 = 1 <;> trivial",
         "",
         "example (count : Nat) : count = count := by",
         "  match h : count with",
         "  | 0 => rfl",
         "  | previous + 1 => rfl",
         "",
         "example : ∃ (count : Nat) (other : Nat), count = other := ⟨1, 1, rfl⟩",
         "",
         "example : ∃ count other : Nat, count = other := ⟨1, 1, rfl⟩",
         "",
         "",
         "example : IO Unit := do",
         "  let mut count : Nat := 0",
         "  count := 1",
         "  count ← pure 2",
         "  (count) := 3",
         "  (count) ← pure 4",
         "  let mut (first, second) : Nat × Nat := (1, 2)",
         "  (first, second) := (count, count)",
         "  let (third : Nat) ← pure 3",
         "  let (fourth) : Nat ← pure 4",
         "  for (left, right) in [(first, second)] do",
         "    count := count + left + right + third + fourth",
         "  for h : (value : Nat) in [count] do",
         "    count := count + value",
         "  let Nat.zero := count | pure ()",
         "  let whole@(some part) := some count | pure ()",
         "  if let some value := some whole then",
         "    pure ()",
         "  pure ()",
         "",
         "example (count : Nat) : Nat := if let some value := some count then value else 0",
         "",
         "example (count : Nat) (h : count = 1) : count + 0 = 1 := by",
         "  obtain rfl := h",
         "  rfl",
         "",
         "example (h : True) : True := by",
         "  obtain - := h",
         "  trivial",
         "",
         "example (h : 1 = 1 ∨ 2 = 2) : True := by",
         "  obtain first | second := h <;> trivial",
         "",
         "example (h : 1 = 1) : True := by",
         "  obtain hOne : 1 = 1 := h",
         "  trivial",
         "",
         "example (h : 1 = 1) : True := by",
         "  obtain (hOne : 1 = 1) := h",
         "  trivial",
         "",
         "example (h : 1 = 1) : True := by",
         "  rcases h with hOne : 1 = 1",
         "  trivial",
         "",
         "example (h : ∃ (count : Nat), count = 1) : True := by",
         "  rcases h with ⟨count, hCount⟩",
         "  trivial",
         "",
         "example : Nat := (1 :)",
         "",
         "example : Nat :=",
         "  let (count) : Nat := 1",
         "  count",
         "",
         "open Lean in",
         "example (e : Expr) : Bool :=",
         "  match_expr e with",
         "  | Nat.succ _ => true",
         "  | _ => false",
         "",
         "example : True := by",
         "  suffices h : 1 = 1 by trivial",
         "  rfl",
         "",
         "example (p : Prop) (h : ¬¬p) : p := by",
         "  by_contra hn : ¬p",
         "  exact h hn",
         "",
         "example (p : Prop) (h : ¬¬p) : p := by",
         "  by_contra (hn : ¬p)",
         "  exact h hn",
         "",
         "example : True := by",
         "  obtain ⟨⟨hA, hB⟩, (hC : True)⟩ := (⟨trivial, trivial⟩ : True ∧ True), trivial",
         "  trivial",
         "",
         "example : True := by",
         "  obtain (⟨⟨hA, hB⟩, (hC : True)⟩) := (⟨trivial, trivial⟩ : True ∧ True), trivial",
         "  trivial",
         "",
         "example : True := by",
         "  obtain @⟨⟨hA, hB⟩, (hC : True)⟩ := (⟨trivial, trivial⟩ : True ∧ True), trivial",
         "  trivial",
         "",
         "example : True := by",
         "  obtain ⟨(hC : True), hA, hB⟩ := trivial, (⟨trivial, trivial⟩ : True ∧ True)",
         "  trivial",
         "",
         "example : True := by",
         "  rcases (⟨trivial, trivial⟩ : True ∧ True), trivial with ⟨⟨hA, hB⟩, (hC : True)⟩",
         "  trivial",
         "",
         "example : IO Unit := do",
         "  erased count : Nat ← pure 1",
         "  pure ()",
         "",
         "open Std.WP in",
         "example : ⦃True⦄ (pure 1 : Id Nat) ⦃fun (r : Nat) => r = 1⦄ := by",
         "  vcgen frames",
         "    | pure value => True",
         "  all_goals trivial",
         "",
         "open Std.Do in",
         "example : PostCond Nat .pure := ⇓ (count : Nat) => ⌜count = 1⌝"])
        ("import Batteries.Tactic.Congr\nimport Batteries.Tactic.Init\nimport Std.Do\n" ++
          "import Std.WP\n" ++ cleanSource),
      []⟩,
    ⟨"holes that bind or match nothing in types control", withDecl (lines
        ["example : (fun (_ : Nat) => True) 0 := trivial",
         "",
         "example : ∀ _ : Nat, True := fun (_ : Nat) => trivial",
         "",
         "example : ∃ _ : Nat, True := ⟨0, trivial⟩",
         "",
         "example : (_ : Nat) → True := fun (_ : Nat) => trivial",
         "",
         "example : {_ : Nat} → True := trivial",
         "",
         "example : ⦃_ : Nat⦄ → True := fun ⦃_ : Nat⦄ => trivial",
         "",
         "example (count : Nat) : (match count with | 0 => True | _ => True) := by",
         "  cases count <;> trivial",
         "",
         "example : (let _ : Nat := 1; True) := trivial",
         "",
         "example : (let (_, _) : Nat × Nat := (1, 2); True) := trivial",
         "",
         "example (count : Nat) : (if let some _ := some count then True else False) := trivial",
         "",
         "example : (Id.run do",
         "    let mut total : Nat := 0",
         "    for (_ : Nat) in [1, 2] do",
         "      total := total + 1",
         "    let (_, _) : Nat × Nat ← pure (1, 2)",
         "    let some _ := some total | pure 0",
         "    if let some _ := some total then",
         "      total := total + 1",
         "    return total) = 3 := rfl",
         "",
         "open Std.Do in",
         "example : (⇓ (_ : Nat) => ⌜True⌝ : PostCond Nat .pure) =",
         "    (⇓ (_ : Nat) => ⌜True⌝) := rfl",
         "",
         "open Std.Do in",
         "example : (⇓? (_ : Nat) => ⌜True⌝ : PostCond Nat .pure) =",
         "    (⇓? (_ : Nat) => ⌜True⌝) := rfl",
         "",
         "example : Type _ := Nat",
         "",
         "example : Nat := Id.run do",
         "  if List.length (α := _) [1] = 1 then",
         "    return 1",
         "  return 0",
         "",
         "example : ({ fst := Nat, snd := Nat } : Type × Type).1 := (1 : Nat)",
         "",
         "example (pair : Nat × Nat) : (match pair with | Prod.mk .. => True) := by",
         "  cases pair",
         "  trivial",
         "",
         "example : (let (Prod.mk ..) : Nat × Nat := (1, 2); True) := trivial"])
        ("import Std.Do\n" ++ cleanSource),
      []⟩,
    ⟨"set_option", withDecl (lines
        ["set_option maxHeartbeats 400000 in",
         "/-- A fact. -/",
         "theorem double_zero : double 0 = 0 := by",
         "  rfl"]),
      ["banned keyword `set_option`"]⟩,
    ⟨"#eval", withDecl (lines
        ["#eval double 2"]), ["banned keyword `#eval`"]⟩,
    ⟨"# command", withDecl (lines
        ["#version"]), ["banned keyword `#version`"]⟩,
    ⟨"unparsable command", withDecl (lines
        ["double the count"]), ["does not parse"]⟩,
    ⟨"missing import", "import SelfTestMissing\n" ++ cleanSource, ["imports fail to load"]⟩,
    ⟨"unreviewed command", withDecl (lines
        ["attribute [local simp] double"]),
      ["syntax `Lean.Parser.Command.attribute` has not been reviewed for the binder rule"]⟩,
    ⟨"unreviewed term", withDecl (lines
        ["/-- Assumed. -/",
         "def assumed (count : Nat) : Nat :=",
         "  ‹Nat›"]),
      ["syntax `«term‹_›»` has not been reviewed for the binder rule"]⟩,
    ⟨"unreviewed tactic", withDecl (lines
        ["/-- Changed. -/",
         "theorem changed : double 1 = 2 := by",
         "  change double 1 = 2",
         "  rfl"]),
      ["syntax `Lean.Parser.Tactic.change` has not been reviewed for the binder rule"]⟩,
    ⟨"unreviewed header", "prelude\n" ++ cleanSource,
      ["syntax `Lean.Parser.Module.prelude` has not been reviewed for the binder rule"]⟩,
    ⟨"structural and literal syntax control", withDecl (lines
        ["example : Nat × String × Char × Float × Lean.Name × Array Nat :=",
         "  (1, \"one\", '1', 1.5, `one, {})",
         "",
         "example : True := by",
         "  suffices h : 1 = 1 by trivial",
         "  rfl"]), []⟩,
    ⟨"private definition control", withDecl (lines
        ["/-- Triples, for use inside this module only. -/",
         "private def triple (count : Nat) : Nat :=",
         "  count * 3"]), []⟩,
    ⟨"scoped syntax control", withDecl (lines
        ["open BitVec",
         "",
         "example : (1#'(by decide) : BitVec 1).toNat = 1 := by",
         "  decide"]), []⟩,
    ⟨"array literal control", withDecl (lines
        ["example : (#[1, 2] : Array Nat).size = 2 := by",
         "  decide",
         "",
         "example : (#v[1, 2] : Vector Nat 2).toArray.size = 2 := by",
         "  decide"]), []⟩,
    ⟨"run_tac", withDecl (lines
        ["/-- A fact. -/",
         "theorem double_zero : double 0 = 0 := by",
         "  run_tac pure ()",
         "  rfl"]),
      ["banned keyword `run_tac`"]⟩,
    ⟨"builtin_ command", withDecl (lines
        ["builtin_initialize started : Nat ← pure 0"]),
      ["banned keyword `builtin_initialize`"]⟩,
    ⟨"register_ command", withDecl (lines
        ["register_try?_tactic rfl"]),
      ["banned keyword `register_try?_tactic`"]⟩,
    ⟨"bv_decide", withDecl (lines
        ["/-- A fact. -/",
         "theorem bits : (1 : BitVec 2) + 1 = 2 := by",
         "  bv_decide"]),
      ["banned keyword `bv_decide`"]⟩,
    ⟨"exact?", withDecl (lines
        ["/-- A fact. -/",
         "theorem double_zero : double 0 = 0 := by",
         "  exact?"]),
      ["banned keyword `exact?`"]⟩,
    ⟨"macro", withDecl (lines
        ["/-- Shorthand. -/",
         "macro \"twice\" : term => `(2)"]),
      ["banned keyword `macro`"]⟩,
    ⟨"export", withDecl (lines
        ["/-- Exported. -/",
         "@[export project_double]",
         "def exported (count : Nat) : Nat :=",
         "  count"]),
      ["banned attribute `export`"]⟩,
    ⟨"init", withDecl (lines
        ["/-- Startup. -/",
         "def startup : IO Unit :=",
         "  pure ()",
         "",
         "/-- Initialized. -/",
         "@[init startup]",
         "def initialized : Nat :=",
         "  0"]),
      ["banned attribute `init`"]⟩,
    ⟨"builtin_ attribute", withDecl (lines
        ["/-- Startup. -/",
         "def startup : IO Unit :=",
         "  pure ()",
         "",
         "/-- Initialized. -/",
         "@[builtin_init startup]",
         "def initialized : Nat :=",
         "  0"]),
      ["banned attribute `builtin_init`"]⟩,
    ⟨"elaborator attribute", withDecl (lines
        ["/-- Elaborates. -/",
         "@[command_elab Lean.Parser.Command.check]",
         "def elaborate (count : Nat) : Nat :=",
         "  count"]),
      ["banned attribute `command_elab`"]⟩,
    ⟨"parser attribute", withDecl (lines
        ["/-- Parses. -/",
         "@[term_parser]",
         "def parse (count : Nat) : Nat :=",
         "  count"]),
      ["banned attribute `term_parser`"]⟩,
    ⟨"nolint", withDecl (lines
        ["/-- Exempted. -/",
         "@[nolint docBlame]",
         "def exempted (count : Nat) : Nat :=",
         "  count"]),
      ["banned attribute `nolint`"]⟩,
    ⟨"linter attribute", withDecl (lines
        ["/-- Lints. -/",
         "@[env_linter]",
         "def lint (count : Nat) : Nat :=",
         "  count"]),
      ["banned attribute `env_linter`"]⟩,
    ⟨"language server attribute", withDecl (lines
        ["/-- Acts. -/",
         "@[code_action_provider]",
         "def act (count : Nat) : Nat :=",
         "  count"]),
      ["banned attribute `code_action_provider`"]⟩,
    ⟨"trailing whitespace", cleanSource.replace "namespace SelfTest\n" "namespace SelfTest \n",
      ["trailing whitespace"]⟩,
    ⟨"tab", cleanSource.replace "  count + other\n" "\tcount + other\n", ["tab character"]⟩,
    ⟨"carriage return", cleanSource.replace "namespace SelfTest\n" "namespace SelfTest\r\n",
      ["carriage return"]⟩,
    ⟨"bidirectional control", cleanSource.replace "/-- Doubles. -/"
      ("/-- Doubles." ++ (Char.ofNat 0x202E).toString ++ " -/"),
      ["invisible or bidirectional control character"]⟩,
    ⟨"long line", cleanSource.replace "/-- Doubles. -/"
      ("/-- " ++ "".pushn 'x' 100 ++ " -/"), ["line longer than"]⟩,
    ⟨"extra final newline", cleanSource ++ "\n", ["file must end with exactly one newline"]⟩,
    ⟨"missing final newline", cleanSource.replace "end SelfTest\n" "end SelfTest",
      ["file must end with exactly one newline"]⟩]

/-- A contract and uniqueness theorem for `triple`, inserted into the clean specification. -/
def tripleSpec : String :=
  withDecl (lines
    ["/-- `triple` adds a count to itself twice. -/",
     "def TripleSpec (triple : Nat → Nat) : Prop :=",
     "  ∀ (count : Nat), triple count = count + count + count",
     "",
     "/-- At most one function meets `TripleSpec`. -/",
     "theorem TripleSpec.unique (first : Nat → Nat) (second : Nat → Nat)",
     "    (hFirst : TripleSpec first) (hSecond : TripleSpec second) : first = second := by",
     "  funext (count : Nat)",
     "  exact (hFirst count).trans (hSecond count).symm"]) cleanSpec

/-- A contract for a constant and its uniqueness theorem, inserted into the clean specification. -/
def zeroSpec : String :=
  withDecl (lines
    ["/-- `zero` is zero. -/",
     "def ZeroSpec (zero : Nat) : Prop :=",
     "  zero = 0",
     "",
     "/-- At most one constant meets `ZeroSpec`. -/",
     "theorem ZeroSpec.unique (first : Nat) (second : Nat) (hFirst : ZeroSpec first)",
     "    (hSecond : ZeroSpec second) : first = second :=",
     "  hFirst.trans hSecond.symm"]) cleanSpec

/-- A contract that no theorem binds, inserted into the clean specification. -/
def unusedSpec : String :=
  withDecl (lines
    ["/-- `identity` returns its count. -/",
     "def UnusedSpec (identity : Nat → Nat) : Prop :=",
     "  ∀ (count : Nat), identity count = count"]) cleanSpec

/-- A two-argument definition, for theorems that meet a contract for a constant only at some of
its arguments. -/
def subtraction : String :=
  lines
    ["/-- Subtracts. -/",
     "def sub (count : Nat) (other : Nat) : Nat :=",
     "  count - other",
     ""]

/-- Cases that need their own specification module or build directory, or texts no finding may
contain. -/
def specCases : List SelfTestCase :=
  [{ name := "contract theorem in a test module", spec := tripleSpec,
      source := withDecl (lines
        ["/-- Triples. -/",
         "def triple (count : Nat) : Nat :=",
         "  count + count + count"]),
      modules := [(`ProjectNameTests.SelfTest, lines
        ["import ProjectName.SelfTest",
         "",
         "/-! Tests. -/",
         "",
         "namespace SelfTest",
         "",
         "/-- `triple` meets its contract, in a module whose theorems meet no contract. -/",
         "theorem triple_spec : TripleSpec triple := by",
         "  intro (count : Nat)",
         "  rfl",
         "",
         "end SelfTest"])],
      expected := ["SelfTest.triple: meets no contract"] },
    { name := "contract theorem in an executable module control", spec := tripleSpec,
      source := cleanSource,
      modules := [(`ProjectNameMain.SelfTest, lines
        ["import ProjectName.SelfTest",
         "",
         "/-! Executable. -/",
         "",
         "namespace SelfTest",
         "",
         "/-- Triples. -/",
         "def triple (count : Nat) : Nat :=",
         "  count + count + count",
         "",
         "/-- `triple` meets its contract. -/",
         "theorem triple_spec : TripleSpec triple := by",
         "  intro (count : Nat)",
         "  rfl",
         "",
         "end SelfTest"])],
      expected := [] },
    { name := "contract theorem in an executable module, test environment control",
      spec := tripleSpec, roles := [.tests],
      source := withDecl (lines
        ["/-- Triples. -/",
         "def triple (count : Nat) : Nat :=",
         "  count + count + count"]),
      modules :=
        [(`ProjectNameMain.SelfTest, lines
          ["import ProjectName.SelfTest",
           "",
           "/-! Executable. -/",
           "",
           "namespace SelfTest",
           "",
           "/-- `triple` meets its contract. -/",
           "theorem triple_spec : TripleSpec triple := by",
           "  intro (count : Nat)",
           "  rfl",
           "",
           "end SelfTest"]),
          (`ProjectNameTests.SelfTest, lines
          ["import ProjectName.SelfTest",
           "",
           "/-! Tests, which import the library but not the executable. -/"])],
      expected := [] },
    { name := "hypothesis in a contract theorem", spec := tripleSpec,
      source := withDecl (lines
        ["/-- Triples. -/",
         "def triple (count : Nat) : Nat :=",
         "  count * 3",
         "",
         "/-- Meets the contract only under an impossible hypothesis. -/",
         "theorem triple_spec (impossible : False) : TripleSpec triple :=",
         "  impossible.elim"]),
      expected := ["SelfTest.triple: meets no contract"] },
    { name := "contract theorem at a constant argument", spec := zeroSpec,
      source := withDecl (subtraction ++ lines
        ["/-- Meets the contract only at zero. -/",
         "theorem sub_spec : ZeroSpec (sub 0 0) :=",
         "  rfl"]),
      expected := ["SelfTest.sub: meets no contract"] },
    { name := "contract theorem at a repeated variable", spec := zeroSpec,
      source := withDecl (subtraction ++ lines
        ["/-- Meets the contract only where both arguments agree. -/",
         "theorem sub_spec (count : Nat) : ZeroSpec (sub count count) :=",
         "  Nat.sub_self count"]),
      expected := ["SelfTest.sub: meets no contract"] },
    { name := "contract outside a specification module", spec := cleanSpec,
      source := withDecl (lines
        ["/-- Triples. -/",
         "def triple (count : Nat) : Nat :=",
         "  count * 3",
         "",
         "/-- A contract the library states for itself. -/",
         "def TripleSpec (triple : Nat → Nat) : Prop :=",
         "  triple 0 = 0",
         "",
         "/-- `triple` meets its own contract. -/",
         "theorem triple_spec : TripleSpec triple := by",
         "  rfl"]),
      expected := ["SelfTest.triple: meets no contract"] },
    { name := "weak uniqueness theorem",
      spec := cleanSpec.replace "    (hFirst : DoubleSpec first)"
        "    (same : first 0 = second 0)\n    (hFirst : DoubleSpec first)",
      source := cleanSource,
      expected := ["SelfTest.DoubleSpec: contract has no uniqueness theorem"] },
    { name := "specification imports the implementation",
      spec := "import ProjectNameAudit.Finding\n\n" ++ cleanSpec, source := cleanSource,
      expected := ["imports ProjectNameAudit.Finding"] },
    { name := "module resolved from a dependency", spec := cleanSpec, source := cleanSource,
      expected := ["outside this project"],
      buildDir := ".lake/packages/shadow/.lake/build/lib/lean" },
    { name := "module built beside the build directory", spec := cleanSpec, source := cleanSource,
      expected := ["outside this project"], buildDir := ".lake/build/lib/lean2" },
    { name := "well-founded recursion control",
      spec := withDecl (lines
        ["/-- `countdown` always reaches zero. -/",
         "def CountdownSpec (countdown : Nat → Nat) : Prop :=",
         "  ∀ (count : Nat), countdown count = 0",
         "",
         "/-- At most one function meets `CountdownSpec`. -/",
         "theorem CountdownSpec.unique (first : Nat → Nat) (second : Nat → Nat)",
         "    (hFirst : CountdownSpec first) (hSecond : CountdownSpec second) :",
         "    first = second := by",
         "  funext (count : Nat)",
         "  exact (hFirst count).trans (hSecond count).symm"]) cleanSpec,
      source := withDecl (lines
        ["/-- Counts down to zero. -/",
         "def countdown (count : Nat) : Nat :=",
         "  if count = 0 then 0 else countdown (count - 1)",
         "termination_by count",
         "decreasing_by omega",
         "",
         "/-- `countdown` meets its contract. -/",
         "theorem countdown_spec : CountdownSpec countdown := by",
         "  intro (count : Nat)",
         "  induction count with",
         "  | zero =>",
         "    rw [countdown]",
         "    rfl",
         "  | succ previous ih =>",
         "    rw [countdown]",
         "    simp only [Nat.add_one_ne_zero, if_false, Nat.add_sub_cancel]",
         "    exact ih"]),
      expected := [] },
    { name := "banned syntax without an unreviewed finding", spec := cleanSpec,
      source := withDecl (lines
        ["/-- Introduced. -/",
         "theorem introduced : ∀ (count : Nat), count = count := by",
         "  intros",
         "  rfl",
         "",
         "/-- Unproved. -/",
         "theorem unproved : double 1 = 2 := by",
         "  sorry",
         "",
         "/-- Assumed. -/",
         "axiom assumed : double 1 = 3"]),
      expected := ["intros cannot state types", "banned keyword `sorry`", "banned keyword `axiom`"],
      absent := ["`Lean.Parser.Tactic.intros` has not been reviewed",
        "`Lean.Parser.Tactic.tacticSorry` has not been reviewed",
        "`Lean.Parser.Command.axiom` has not been reviewed"] },
    { name := "everyday syntax control",
      spec := withDecl (lines
         ["/-- `start` gives zero as the default count. -/",
          "def StartSpec (start : Inhabited Nat) : Prop :=",
          "  start.default = 0",
          "",
          "/-- At most one instance meets `StartSpec`. -/",
          "theorem StartSpec.unique (first : Inhabited Nat) (second : Inhabited Nat)",
          "    (hFirst : StartSpec first) (hSecond : StartSpec second) : first = second := by",
          "  cases first with",
          "  | mk firstValue =>",
          "    cases second with",
          "    | mk secondValue =>",
          "      exact congrArg Inhabited.mk (Eq.trans hFirst (Eq.symm hSecond))"]) cleanSpec,
      source := withDecl (lines
         ["universe level",
          "",
          "/-- Zero is the default count. -/",
          "instance instStart : Inhabited Nat := ⟨0⟩",
          "",
          "/-- `instStart` meets its contract. -/",
          "theorem instStart_spec : StartSpec instStart := rfl",
          "",
          "/-- One is a default count, at a lower priority than `instStart`. -/",
          "private instance (priority := 100) : Inhabited Nat := ⟨1⟩",
          "",
          "/-- Two is a default count, in this namespace only. -/",
          "private scoped instance : Inhabited Nat := ⟨2⟩",
          "",
          "/-- Three is a default count, in this file only. -/",
          "private local instance : Inhabited Nat := ⟨3⟩",
          "",
          "section",
          "",
          "variable (count : Nat) {kind : Type level} ⦃other : Nat⦄ [start : Inhabited kind]",
          "",
          "/-- Doubling a count adds it to itself. -/",
          "theorem double_eq_add : double count = count + count := rfl",
          "",
          "/-- The default of a type is the one its instance gives. -/",
          "theorem default_first : ((default : kind), start.default).1 = start.default := rfl",
          "",
          "end",
          "",
          "/-- Zero doubles to zero. -/",
          "@[simp] protected theorem double_zero : double 0 = 0 := rfl",
          "",
          "/-- One doubles to two, a simplification lemma in this file only. -/",
          "@[local simp] theorem double_one : double 1 = 2 := rfl",
          "",
          "/-- Triples a count, unfolded wherever it is used. -/",
          "@[reducible, inline] private def tripled (count : Nat) : Nat :=",
          "  count + count + count",
          "",
          "example : double 1 = 2 := show double 1 = 2 from rfl",
          "",
          "example : double 1 = 2 := show double 1 = 2 by rfl",
          "",
          "example : 3 ≠ 4 ∧ 4 ≥ 3 ∧ 7 % 2 = 1 ∧ 2 ^ 3 = 8 ∧ (1 = 1 ↔ True) := by",
          "  decide",
          "",
          "example : (double ∘ double) 1 = 4 ∧ (1 |> double) = (double <| 1) := by",
          "  decide",
          "",
          "example : (double <$> some 1) = some 2 ∧",
          "    (some 1 >>= fun (count : Nat) => some (double count)) = some 2 :=",
          "  ⟨rfl, rfl⟩",
          "",
          "example : double 1 = 2 := by",
          "  show double 1 = 2",
          "  rfl",
          "",
          "example (count : Nat) (h : count = 1) (h2 : double count = 2) :",
          "    double 1 = 2 ∧ True := by",
          "  constructor",
          "  · rw [h] at h2",
          "    exact h2",
          "  · trivial",
          "",
          "example (count : Nat) (h : count = 1) (h2 : double count = 2) : double count = 2 := by",
          "  rw [h] at h2 ⊢",
          "  exact h2",
          "",
          "example (count : Nat) (h : count + 0 = 1) : count + 0 = 1 := by",
          "  simp only [Nat.add_zero] at *",
          "  exact h",
          "",
          "example (count : Nat) (h : count = 1) : double count = double 1 := by",
          "  simp_all only []",
          "",
          "example (count : Nat) (h : count = 1) : double count = 2 := by",
          "  subst h",
          "  rfl",
          "",
          "example (hypothesis : double 1 = 2) : double 1 = 2 := by",
          "  assumption",
          "",
          "example (hypothesis : False) : double 1 = 3 := by",
          "  exfalso",
          "  contradiction",
          "",
          "example : double 1 = 2 ∨ double 1 = 3 := by",
          "  left",
          "  rfl",
          "",
          "example : double 1 = 3 ∨ double 1 = 2 := by",
          "  right",
          "  unfold double",
          "  rfl",
          "",
          "example : ∃ (count : Nat), double count = 2 := by",
          "  exists 1",
          "",
          "example (h : ∀ (count : Nat), double count = count + count) : double 1 = 2 := by",
          "  specialize h 1",
          "  exact h",
          "",
          "example : double 1 = 2 := by",
          "  apply Eq.refl",
          "",
          "example : double 1 = 2 ∧ True := by",
          "  refine ⟨?_, trivial⟩",
          "  try rfl",
          "",
          "example : double 1 = 2 := by",
          "  first",
          "  | rfl",
          "  | decide"]),
      expected := [] }]

/-- Cases audited with their own policy exceptions. -/
def exceptionCases : List SelfTestCase :=
  [{ name := "exceptions no longer needed", spec := cleanSpec, source := cleanSource,
      exceptions :=
        { axioms := [((`ProjectName.SelfTest, `SelfTest.double), [`Classical.choice])],
          unsafeCalls := [((`ProjectName.SelfTest, `SelfTest.double), [`Array.ugetBorrowed])],
          contracts := [(`ProjectName.SelfTest, `SelfTest.double)],
          uniqueness := [(`ProjectName.Spec.SelfTest, `SelfTest.DoubleSpec)] },
      expected :=
        ["axiom exception [Classical.choice] is no longer needed",
          "unsafe-call exception [Array.ugetBorrowed] is no longer needed",
          "contract exemption is no longer needed", "uniqueness exemption is no longer needed"] },
    { name := "exceptions that name no declaration", spec := cleanSpec, source := cleanSource,
      exceptions :=
        { axioms := [((`ProjectName.SelfTest, `SelfTest.removedProof), [`Classical.choice])],
          unsafeCalls := [((`ProjectName.SelfTest, `SelfTest.removedLoop), [`Array.ugetBorrowed])],
          contracts :=
            [(`ProjectName.SelfTest, `SelfTest.removedEntry),
              (`ProjectName.Spec.SelfTest, `SelfTest.double)],
          uniqueness := [(`ProjectName.Spec.SelfTest, `SelfTest.RemovedSpec)] },
      expected :=
        ["ProjectName.SelfTest:SelfTest.removedProof: exception names no declaration",
          "ProjectName.SelfTest:SelfTest.removedLoop: exception names no declaration",
          "ProjectName.SelfTest:SelfTest.removedEntry: exception names no declaration",
          "ProjectName.Spec.SelfTest:SelfTest.double: exception names no declaration",
          "ProjectName.Spec.SelfTest:SelfTest.RemovedSpec: exception names no declaration"] },
    { name := "exceptions control", spec := contractSpec,
      source := withDecl (lines
        ["/-- Classical. -/",
         "theorem classical (count : Nat) :",
         "    double count = 0 ∨ ¬double count = 0 :=",
         "  Classical.em (double count = 0)",
         "",
         "/-- Triples, with no contract. -/",
         "def triple (count : Nat) : Nat :=",
         "  count * 3",
         ""] ++ arrayTotal),
      exceptions :=
        { axioms := [((`ProjectName.SelfTest, `SelfTest.classical), [`Classical.choice])],
          unsafeCalls := [((`ProjectName.SelfTest, `SelfTest.total), [`Array.ugetBorrowed])],
          contracts := [(`ProjectName.SelfTest, `SelfTest.triple)],
          uniqueness := [(`ProjectName.Spec.SelfTest, `SelfTest.DoubleSpec)] },
      expected := [], reachesGenerated := true },
    { name := "exemptions for declarations their rules never apply to", spec := unusedSpec,
      source := withDecl (lines
        ["/-- Triples, for use inside this module only. -/",
         "private def triple (count : Nat) : Nat :=",
         "  count * 3"]),
      exceptions :=
        { contracts :=
            [(`ProjectName.SelfTest, `SelfTest.double_spec),
              (`ProjectName.SelfTest, `SelfTest.double.sum),
              (`ProjectName.SelfTest, `SelfTest.triple),
              (`ProjectName.Spec.SelfTest, `SelfTest.DoubleSpec)],
          uniqueness :=
            [(`ProjectName.Spec.SelfTest, `SelfTest.UnusedSpec),
              (`ProjectName.SelfTest, `SelfTest.double)] },
      expected :=
        ["ProjectName.SelfTest:SelfTest.double_spec: contract exemption covers a declaration",
          "ProjectName.SelfTest:SelfTest.double.sum: contract exemption covers a declaration",
          "ProjectName.SelfTest:SelfTest.triple: contract exemption covers a declaration",
          "ProjectName.Spec.SelfTest:SelfTest.DoubleSpec: contract exemption covers a declaration",
          "ProjectName.Spec.SelfTest:SelfTest.UnusedSpec: uniqueness exemption covers no contract",
          "ProjectName.SelfTest:SelfTest.double: uniqueness exemption covers no contract"] },
    { name := "uniqueness exemption outside the covered modules control", spec := unusedSpec,
      source := cleanSource,
      exceptions := { uniqueness := [(`ProjectName.Spec.SelfTest, `SelfTest.UnusedSpec)] },
      roles := [.library], expected := [] }]

/-- Every self-test case. -/
def selfTestCases : List SelfTestCase :=
  libraryCases.map (fun (entry : String × String × List String) =>
    { name := entry.1, spec := cleanSpec, source := entry.2.1, expected := entry.2.2 }) ++
    specCases ++ exceptionCases

/-- The result of elaborating one file: its messages and the environment it produced. -/
structure Elaborated where
  /-- Every message elaboration logged. -/
  messages : MessageLog
  /-- The environment after the last command. -/
  env : Environment

/-- Elaborates one file as module `module`. `allowInitializers` must re-enable initializer
execution: each import consumes it. -/
def elaborateFile (allowInitializers : BaseIO Unit) (path : FilePath) (text : String)
    (module : Name) : IO Elaborated := do
  allowInitializers
  let inputCtx : Parser.InputContext := Parser.mkInputContext text path.toString
  let (header, parserState, messages) ← Parser.parseHeader inputCtx
  let (env, messages) ←
    Elab.processHeader header {} messages inputCtx (trustLevel := 1024) (mainModule := module)
  let state : Elab.Frontend.State ←
    Elab.IO.processCommands inputCtx parserState (Elab.Command.mkState env messages {})
  pure (Elaborated.mk state.commandState.messages state.commandState.env)

/-- Findings for the errors elaboration logged, so a control that fails to elaborate fails. -/
def elaborationFindings (path : FilePath) (elaborated : Elaborated) : IO (Array Finding) := do
  let mut findings : Array Finding := #[]
  for (message : Message) in elaborated.messages.toList do
    if message.severity == .error then
      findings := findings.push
        ⟨s!"{path}:{message.pos.line}", s!"does not elaborate: {← message.data.toString}"⟩
  pure findings

/-- Findings for the walk of compiled code. From each declaration whose compiled code reaches a
compiler-generated function, the walk given fuel for one step must return `none`, which
`irFindings` reports as a walk that ran out of fuel. When `required`, some declaration's code must
reach a generated function, so the walk is exercised. -/
def walkFindings (required : Bool) (env : Environment) (owned : Array OwnedDecl) :
    Array Finding := Id.run do
  let mut findings : Array Finding := #[]
  let mut exercised : Bool := false
  for (decl : OwnedDecl) in owned do
    if (generatedClosure env [decl.name] {} 100000).any
        (fun (reached : NameSet) => reached.toArray.size > 1) then
      exercised := true
      if (generatedClosure env [decl.name] {} 1).isSome then
        findings := findings.push ⟨decl.label, "the walk of the compiled code finished with " ++
          "fuel for one step, but the code reaches more than one function"⟩
  if required && !exercised then
    findings := findings.push ⟨"self-test", "no declaration's compiled code reaches a " ++
      "compiler-generated function, so the case does not exercise the walk"⟩
  pure findings

/-- Every finding the audit reports for one case: the format, source, and environment checks on
a project in a temporary directory that holds both modules and their build output, and the
fuel check for the walk of the library module's compiled code. -/
def caseFindings (allowInitializers : BaseIO Unit) (testCase : SelfTestCase) :
    IO (Array Finding) := do
  let original : FilePath ← IO.currentDir
  let directory : FilePath ← IO.FS.createTempDir
  try
    IO.Process.setCurrentDir directory
    let specPath : FilePath := directory / "ProjectName" / "Spec" / "SelfTest.lean"
    let path : FilePath := directory / "ProjectName" / "SelfTest.lean"
    IO.FS.createDirAll (directory / "ProjectName" / "Spec")
    IO.FS.writeFile specPath testCase.spec
    IO.FS.writeFile path testCase.source
    for ((module, source) : Name × String) in testCase.modules do
      let modulePath : FilePath := modToFilePath directory module "lean"
      IO.FS.createDirAll (modulePath.parent.getD directory)
      IO.FS.writeFile modulePath source
    let mut findings : Array Finding := (← formatAudit) ++ (← sourceAudit allowInitializers)
    let build : FilePath := (← IO.currentDir) / testCase.buildDir
    IO.FS.createDirAll (build / "ProjectName" / "Spec")
    searchPathRef.modify (fun (paths : System.SearchPath) => build :: paths)
    let spec : Elaborated ←
      elaborateFile allowInitializers specPath testCase.spec `ProjectName.Spec.SelfTest
    findings := findings ++ (← elaborationFindings specPath spec)
    writeModule spec.env (build / "ProjectName" / "Spec" / "SelfTest.olean")
    let library : Elaborated ←
      elaborateFile allowInitializers path testCase.source `ProjectName.SelfTest
    findings := findings ++ (← elaborationFindings path library)
    writeModule library.env (build / "ProjectName" / "SelfTest.olean")
    let mut root : Name := `ProjectName.SelfTest
    for ((module, source) : Name × String) in testCase.modules do
      let modulePath : FilePath := modToFilePath directory module "lean"
      let elaborated : Elaborated ← elaborateFile allowInitializers modulePath source module
      findings := findings ++ (← elaborationFindings modulePath elaborated)
      let olean : FilePath := modToFilePath build module "olean"
      IO.FS.createDirAll (olean.parent.getD build)
      writeModule elaborated.env olean
      root := module
    allowInitializers
    findings := findings ++ (← environmentAudit testCase.exceptions #[root]
      (← modulesFor testCase.roles))
    pure (findings ++
      walkFindings testCase.reachesGenerated library.env (ownedDecls library.env))
  finally
    IO.Process.setCurrentDir original
    IO.FS.removeDirAll directory

/-- Runs the case at `index` and prints every finding it produces. -/
def selfTestCase (allowInitializers : BaseIO Unit) (index : Nat) : IO UInt32 := do
  match selfTestCases[index]? with
  | some testCase =>
    (← caseFindings allowInitializers testCase).forM (fun (finding : Finding) =>
      IO.println finding.render)
    pure 0
  | none =>
    IO.eprintln s!"no self-test case {index}"
    pure 2

/-- A check run in a child process on a temporary project, which must exit with findings that
contain each text in `expected`, and none that contains a text in `absent`. -/
structure Probe where
  /-- What the project breaks. -/
  name : String
  /-- The audit check to run. -/
  check : String
  /-- The project's files, each a path relative to the project and its content. -/
  files : List (String × String)
  /-- Directories, relative to the project, made git repositories with one empty commit after
  the files are written, so files already in them stay uncommitted. -/
  repositories : List String := []
  /-- Texts the findings must each contain. -/
  expected : List String
  /-- Texts no finding may contain. -/
  absent : List String := []

/-- A full commit hash that no checkout is at. -/
def unknownCommit : String :=
  "".pushn '0' 40

/-- One package entry of a Lake manifest, from GitHub and pinned to `unknownCommit` unless the
arguments say otherwise. -/
def manifestEntry (name : String) (type : String := "git")
    (url : String := s!"https://github.com/example/{name}") (rev : String := unknownCommit)
    (inputRev : String := rev) : Json :=
  Json.mkObj [("name", Json.str name), ("type", Json.str type), ("url", Json.str url),
    ("rev", Json.str rev), ("inputRev", Json.str inputRev)]

/-- A project whose toolchain file names another compiler, that records linter exceptions, and
whose manifest lists packages that no allowlist names, each of which breaks one more manifest
rule. The probe that uses it makes the checkouts of `moved` and `edited`. -/
def brokenManifestFiles : List (String × String) :=
  [("lean-toolchain", "leanprover/lean4:v0.0.0\n"),
    ("scripts/nolints.json", "[]\n"),
    (".lake/packages/edited/change.txt", "a local change\n"),
    ("lake-manifest.json", (Json.mkObj [("packages", Json.arr
      #[manifestEntry "unlisted", manifestEntry "local" (type := "path"),
        manifestEntry "insecure" (url := "http://github.com/example/insecure"),
        manifestEntry "branch" (rev := "main"), manifestEntry "unpinned" (inputRev := "main"),
        manifestEntry "moved", manifestEntry "edited"])]).pretty)]

/-- Every probe. -/
def probes : List Probe :=
  [{ name := "#eval that ends the process", check := "source",
      files := [("ProjectName/Probe.lean", "#eval (IO.Process.exit 0 : IO Unit)\n")],
      expected := ["banned keyword `#eval`"] },
    { name := "Lean configuration and unowned file", check := "source",
      files := [("lakefile.lean", "import Lake\n"), ("Stray.lean", "/-! Stray. -/\n")],
      expected := ["lakefile.lean: use lakefile.toml",
        "Stray.lean: not part of an owned module root"] },
    { name := "hidden directories", check := "source",
      files :=
        [("ProjectName/.Hidden/Value.lean", "/-! Hidden. -/\n\ndef hiddenValue := (5 : Nat)\n"),
          (".hidden/Stray.lean", "/-! Stray. -/\n"), (".lake/Skipped.lean", "/-! Skipped. -/\n"),
          (".git/Skipped.lean", "/-! Skipped. -/\n")],
      expected := ["ProjectName/.Hidden/Value.lean:3: definition without a result type",
        ".hidden/Stray.lean: not part of an owned module root"],
      absent := [".lake/Skipped.lean", ".git/Skipped.lean"] },
    { name := "manifest rules", check := "manifest", files := brokenManifestFiles,
      repositories := [".lake/packages/moved", ".lake/packages/edited"],
      expected :=
        ["lean-toolchain: must be exactly",
          "scripts/nolints.json: linter exceptions are not allowed",
          "lake-manifest.json: allowed package batteries is unused",
          "lake-manifest.json:unlisted: package is not in the audit allowlist",
          "lake-manifest.json:local: package is not a git dependency",
          "lake-manifest.json:insecure: package URL is not an https GitHub URL",
          "lake-manifest.json:branch: package rev is not a full commit hash",
          "lake-manifest.json:unpinned: lakefile rev is not the pinned commit",
          "lake-manifest.json:moved: checkout is at ",
          "lake-manifest.json:unlisted: checkout is missing",
          "lake-manifest.json:edited: checkout has local changes"] },
    { name := "unparsable manifest", check := "manifest",
      files := [("lean-toolchain", "leanprover/lean4:v0.0.0\n"), ("lake-manifest.json", "{\n")],
      expected := ["lake-manifest.json: does not parse"] }]

/-- Environment changes that keep git in a probe to the probe's own directories: none of the
user's or the system's git configuration, and none of the variables, such as those a git hook
sets, that point git at another repository or at a template with hooks. -/
def isolatedGit : Array (String × Option String) :=
  #[("GIT_CONFIG_GLOBAL", some "/dev/null"), ("GIT_CONFIG_NOSYSTEM", some "1")] ++
    (["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY",
      "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_COMMON_DIR", "GIT_NAMESPACE", "GIT_TEMPLATE_DIR",
      "GIT_CONFIG_COUNT", "GIT_CONFIG_PARAMETERS"].map
      (fun (name : String) => (name, none))).toArray

/-- Makes a directory a git repository with one empty commit, from no template and with
`isolatedGit`. Files already in the directory stay uncommitted. -/
def commitEmpty (directory : FilePath) : IO Unit := do
  let commands : List (Array String) :=
    [#["init", "--quiet", "--template=", directory.toString],
      #["-C", directory.toString, "-c", "user.name=self-test", "-c", "user.email=self-test@invalid",
        "commit", "--quiet", "--allow-empty", "--message", "self-test"]]
  for (args : Array String) in commands do
    let output : IO.Process.Output ← IO.Process.output { cmd := "git", args, env := isolatedGit }
    if output.exitCode != 0 then
      throw (IO.userError s!"git {args} failed: {output.stderr.trimAscii}")

/-- Failures for one case or probe: each expected text its findings lack, or, when it expects
nothing, each finding it reported. -/
def expectationFailures (location : String) (expected : List String) (found : String) :
    Array Finding :=
  if expected.isEmpty then
    ((found.splitOn "\n").filter (fun (line : String) => !line.isEmpty)).toArray.map
      (fun (line : String) => ⟨location, s!"control case reported {line}"⟩)
  else
    (expected.filter (fun (text : String) => (found.splitOn text).length == 1)).toArray.map
      (fun (text : String) => ⟨location, s!"expected a finding with `{text}`"⟩)

/-- Failures for texts no finding of a case may contain, one for each text a finding contains. -/
def absenceFailures (location : String) (absent : List String) (found : String) : Array Finding :=
  (absent.filter (fun (text : String) => (found.splitOn text).length > 1)).toArray.map
    (fun (text : String) => ⟨location, s!"expected no finding with `{text}`"⟩)

/-- Runs one probe's check in a child process, with `isolatedGit`, in a temporary directory that
holds its project. The check must exit with findings, so a check that ran a module before
checking it, and exited early, fails. -/
def probeFailures (probe : Probe) : IO (Array Finding) := do
  let directory : FilePath ← IO.FS.createTempDir
  try
    for (name, content) in probe.files do
      let path : FilePath := directory / name
      IO.FS.createDirAll (path.parent.getD directory)
      IO.FS.writeFile path content
    for (repository : String) in probe.repositories do
      commitEmpty (directory / repository)
    let output : IO.Process.Output ← IO.Process.output
      { cmd := (← IO.appPath).toString, args := #[probe.check], cwd := some directory,
        env := isolatedGit }
    let location : String := s!"self-test probe {probe.name}"
    if output.exitCode != 1 then
      pure #[⟨location, s!"`{probe.check}` exited with {output.exitCode} instead of reporting " ++
        s!"findings: {output.stderr.trimAscii}"⟩]
    else
      pure (expectationFailures location probe.expected output.stderr ++
        absenceFailures location probe.absent output.stderr)
  finally
    IO.FS.removeDirAll directory

/-- Runs every probe, then every case in a child process of this executable, and reports each
one whose findings do not match its expectation. -/
def selfTest : IO (Array Finding) := do
  let mut failures : Array Finding := #[]
  for (probe : Probe) in probes do
    failures := failures ++ (← probeFailures probe)
  for (testCase, index) in selfTestCases.zipIdx do
    let output : IO.Process.Output ← IO.Process.output
      { cmd := (← IO.appPath).toString, args := #["self-test-case", toString index] }
    let location : String := s!"self-test {testCase.name}"
    if output.exitCode != 0 then
      failures := failures.push
        ⟨location, s!"case exited with {output.exitCode}: {output.stderr.trimAscii}"⟩
    else
      failures := failures ++ expectationFailures location testCase.expected output.stdout ++
        absenceFailures location testCase.absent output.stdout
  pure failures

end ProjectNameAudit
