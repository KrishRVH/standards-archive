import ProjectNameAudit.Environment
import ProjectNameAudit.Source

/-!
# Audit self-test

Proves that audit rules fire. Each case is a small project: a specification
module and a library module that imports it, which together break one rule. The
case runs the format, source, and environment checks on that project, with its
own policy exceptions, and must report a finding containing each expected text.
Control cases must produce no finding at all, so the rules also prove they do
not fire on compliant code. Each case runs in its own process, since every
import of a module in one process keeps another copy of it in memory, and in a
temporary project directory that holds its build output, so the self-test needs
none of the project's. Every case also checks that the walk of its compiled
code runs out of fuel when given too little, and one control requires that its
code reaches compiler-generated functions, so that check is exercised.

Probes run one check, in a child process, on a temporary project that breaks
its rules, and require findings containing each expected text. One runs
`source` on a module whose `#eval` would end the process with a success code,
which passes only if the check never runs it.
-/

namespace ProjectNameAudit

open Lean System

/-- A pair of sources that must produce findings containing each text in `expected`, or no
finding when `expected` is empty. -/
structure SelfTestCase where
  /-- What the case breaks. -/
  name : String
  /-- The complete source of the specification module, `ProjectName.Spec.SelfTest`. -/
  spec : String
  /-- The complete source of the library module, `ProjectName.SelfTest`. -/
  source : String
  /-- Texts the findings must each contain; empty for a control. -/
  expected : List String
  /-- The policy exceptions the environment rules apply. -/
  exceptions : Exceptions := {}
  /-- Where the modules compile to, relative to the case's project directory. -/
  buildDir : String := ".lake/build/lib/lean"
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
      ["let or have without a type"]⟩,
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
    ⟨"unparseable command", withDecl (lines
        ["double the count"]), ["does not parse"]⟩,
    ⟨"missing import", "import SelfTestMissing\n" ++ cleanSource, ["imports fail to load"]⟩,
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

/-- A two-argument definition, for theorems that meet a contract for a constant only at some of
its arguments. -/
def subtraction : String :=
  lines
    ["/-- Subtracts. -/",
     "def sub (count : Nat) (other : Nat) : Nat :=",
     "  count - other",
     ""]

/-- Cases that need their own specification module or build directory. -/
def specCases : List SelfTestCase :=
  [{ name := "hypothesis in a contract theorem", spec := tripleSpec,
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
      expected := [], reachesGenerated := true }]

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
  for message in elaborated.messages.toList do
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
  for decl in owned do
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
    allowInitializers
    findings := findings ++ (← environmentAudit testCase.exceptions #[`ProjectName.SelfTest]
      (← modulesFor [.spec, .library, .executable]))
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
contain each text in `expected`. -/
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
    { name := "unparseable manifest", check := "manifest",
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
  for args in commands do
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
    for repository in probe.repositories do
      commitEmpty (directory / repository)
    let output : IO.Process.Output ← IO.Process.output
      { cmd := (← IO.appPath).toString, args := #[probe.check], cwd := some directory,
        env := isolatedGit }
    let location : String := s!"self-test probe {probe.name}"
    if output.exitCode != 1 then
      pure #[⟨location, s!"`{probe.check}` exited with {output.exitCode} instead of reporting " ++
        s!"findings: {output.stderr.trimAscii}"⟩]
    else
      pure (expectationFailures location probe.expected output.stderr)
  finally
    IO.FS.removeDirAll directory

/-- Runs every probe, then every case in a child process of this executable, and reports each
one whose findings do not match its expectation. -/
def selfTest : IO (Array Finding) := do
  let mut failures : Array Finding := #[]
  for probe in probes do
    failures := failures ++ (← probeFailures probe)
  for (testCase, index) in selfTestCases.zipIdx do
    let output : IO.Process.Output ← IO.Process.output
      { cmd := (← IO.appPath).toString, args := #["self-test-case", toString index] }
    let location : String := s!"self-test {testCase.name}"
    if output.exitCode != 0 then
      failures := failures.push
        ⟨location, s!"case exited with {output.exitCode}: {output.stderr.trimAscii}"⟩
    else
      failures := failures ++ expectationFailures location testCase.expected output.stdout
  pure failures

end ProjectNameAudit
