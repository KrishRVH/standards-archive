import Batteries.Tactic.Congr
import Batteries.Tactic.Init
import Lean
import Plausible.Testable
import Std.Tactic.Do.Syntax

/-!
# Audit policy

The project-specific inputs to the audit and the types that hold them: the roles
of owned modules, the axioms, exceptions, and packages the audit allows, and the
syntax reviewed against the binder rule, which a project extends when it uses
new syntax. Everything else in `ProjectNameAudit` is generic. Each exception
names one declaration and says why it exists, and each group of reviewed syntax
says what its review found. The imports make every reviewed kind that a
declaration defines a name the compiler checks.
-/

namespace ProjectNameAudit

open Lean

/-- The role a module plays, which selects the checks it must pass. -/
inductive Role where
  /-- Specifications: contracts, the vocabulary they use, and their uniqueness theorems. They
  import no implementation, so no contract can restate one. -/
  | spec
  /-- Shipped library code: every check applies, and every definition meets a contract. -/
  | library
  /-- The executable entry point: every check applies; `main` is exempt from contracts. -/
  | executable
  /-- Test harness code: no contracts, otherwise the library rules. -/
  | tests
  /-- This audit tool: source and formatting rules only. -/
  | audit
  deriving BEq, Repr

/-- Module roots the project owns, with their role. A module belongs to the first root that
is a prefix of its name. -/
def ownedRoots : List (Name × Role) :=
  [(`ProjectName.Spec, .spec), (`ProjectName, .library), (`ProjectNameMain, .executable),
    (`ProjectNameTests, .tests), (`ProjectNameAudit, .audit)]

/-- The role of an owned module, or `none` for a module the project does not own. -/
def roleOf (module : Name) : Option Role :=
  (ownedRoots.find? (fun (entry : Name × Role) => entry.1.isPrefixOf module)).map
    (fun (entry : Name × Role) => entry.2)

/-- Axioms any owned declaration may depend on. `Classical.choice` is excluded, so the
library stays constructive. -/
def allowedAxioms : List Name := [`propext, `Quot.sound]

/-- Per-declaration exceptions to the environment rules, each keyed by module and declaration. -/
structure Exceptions where
  /-- Extra axioms one declaration may depend on. -/
  axioms : List ((Name × Name) × List Name) := []
  /-- Unsafe functions one declaration's compiled code may call. The compiler reaches these
  through core library code it specializes into the caller. -/
  unsafeCalls : List ((Name × Name) × List Name) := []
  /-- Definitions exempt from meeting a contract. -/
  contracts : List (Name × Name) := []
  /-- Contracts that deliberately admit more than one implementation, so they have no uniqueness
  theorem, keyed by the contract. -/
  uniqueness : List (Name × Name) := []

/-- This project's exceptions. Each entry needs a comment that says why. -/
def exceptions : Exceptions where
  axioms :=
    [ -- Core `String` operations, including `String.toNat?`, depend on `Classical.choice`.
      -- Parsing therefore stays in the executable, outside the constructive library.
      ((`ProjectNameMain, `main), [`Classical.choice]),
      -- Plausible's generators and its test runner depend on `Classical.choice`.
      ((`ProjectNameTests, `checkProperty), [`Classical.choice]),
      ((`ProjectNameTests, `main), [`Classical.choice])]
  unsafeCalls :=
    [ -- Plausible's runner is specialized with core `Array` iteration, which reads elements
      -- through `Array.ugetBorrowed` after a bounds check.
      ((`ProjectNameTests, `main), [`Array.ugetBorrowed])]
  contracts :=
    [ -- The `IO` entry point has no pure statement to prove; tests run it end to end.
      (`ProjectNameMain, `main)]
  uniqueness := []

/-- Dependencies the Lake manifest may contain. Each is pinned to a full commit. -/
def allowedPackages : List String := ["batteries", "plausible", "lean4lean"]

/-- Maximum line length in owned source, matching Mathlib. -/
def maxLineLength : Nat := 100

/-- Syntax node kinds reviewed against the binder rule. Every syntax node in an owned file has one
of these kinds or a structural kind that `structuralKinds` lists, so syntax that nobody has
reviewed fails closed. A kind is reviewed when every name it binds and every type it writes is
checked by a binder rule, or it binds and writes none, or a rule bans it; each group's comment
says which. Before adding a kind, read its parser in the toolchain or dependency source and check
that a rule in `Source.lean` checks each name it binds and each type it writes, or extend the rules
until one does. -/
def reviewedSyntax : List SyntaxNodeKind :=
  [ -- The module header: binds no names and writes no types.
    ``Lean.Parser.Module.header, ``Lean.Parser.Module.import, ``Lean.Parser.Module.moduleTk,
    ``Lean.Parser.Module.public,
    -- Commands and the parts of declarations that bind no names and write no types. A declaration's
    -- name and universe names, including those `universe` declares, are declared, not bound, and a
    -- `given` clause is a kind of its own.
    ``Lean.Parser.Command.commentBody, ``Lean.Parser.Command.contractDeclVal,
    ``Lean.Parser.Command.declId, ``Lean.Parser.Command.declModifiers,
    ``Lean.Parser.Command.declValSimple, ``Lean.Parser.Command.declaration,
    ``Lean.Parser.Command.derivingClass, ``Lean.Parser.Command.docComment,
    ``Lean.Parser.Command.end, ``Lean.Parser.Command.eoi, ``Lean.Parser.Command.in,
    ``Lean.Parser.Command.moduleDoc, ``Lean.Parser.Command.namedPrio,
    ``Lean.Parser.Command.namespace, ``Lean.Parser.Command.open,
    ``Lean.Parser.Command.openSimple, ``Lean.Parser.Command.optDeriving,
    ``Lean.Parser.Command.private, ``Lean.Parser.Command.protected, ``Lean.Parser.Command.public,
    ``Lean.Parser.Command.section, ``Lean.Parser.Command.sectionHeader,
    ``Lean.Parser.Command.structFields, ``Lean.Parser.Command.structureTk,
    ``Lean.Parser.Command.universe, ``Lean.Parser.Command.unsafe,
    ``Lean.Parser.Command.whereStructInst, ``Lean.Parser.Termination.decreasingBy,
    ``Lean.Parser.Termination.suffix,
    -- Attributes and their scopes: bind no names and write no types. `bannedAttributeRemedy?`
    -- rejects the attributes no owned declaration may carry, whatever syntax writes them.
    ``Lean.Parser.Term.attributes, ``Lean.Parser.Term.attrInstance, ``Lean.Parser.Term.attrKind,
    ``Lean.Parser.Term.scoped, ``Lean.Parser.Term.local, ``Lean.Parser.Attr.simple,
    ``Lean.Parser.Attr.simp,
    -- Declarations, `variable`, and their signatures: bind names that `untypedBinderMessage`
    -- checks, each with its type, and every definition, `abbrev`, and `example` states its result
    -- type, as the syntax of a theorem and an instance requires; `holeTypeMessage` checks the
    -- types. Inductive types, structures, constructors, and named instances declare names; their
    -- parameters and fields are the binders.
    ``Lean.Parser.Command.abbrev, ``Lean.Parser.Command.ctor, ``Lean.Parser.Command.declSig,
    ``Lean.Parser.Command.definition, ``Lean.Parser.Command.example,
    ``Lean.Parser.Command.givenClause, ``Lean.Parser.Command.inductive,
    ``Lean.Parser.Command.instance, ``Lean.Parser.Command.optDeclSig,
    ``Lean.Parser.Command.structExplicitBinder, ``Lean.Parser.Command.structSimpleBinder,
    ``Lean.Parser.Command.structure, ``Lean.Parser.Command.theorem,
    ``Lean.Parser.Command.variable,
    -- Binders and local definitions: bind names that `untypedBinderMessage` checks, each with its
    -- type, which `holeTypeMessage` checks. Reassigning a `let mut` variable binds no name.
    ``Lean.Parser.Term.basicFun, ``Lean.Parser.Term.depArrow, ``Lean.Parser.Term.explicitBinder,
    ``Lean.Parser.Term.forall, ``Lean.Parser.Term.implicitBinder, ``Lean.Parser.Term.instBinder,
    ``Lean.Parser.Term.strictImplicitBinder, ``Lean.bracketedExplicitBinders,
    ``Lean.explicitBinders, ``Lean.unbracketedExplicitBinders, ``«term∃_,_», ``«term{_:_//_}»,
    ``Std.Do.«term_⇓_=>_», ``Std.Do.«term_⇓?_=>_», ``Lean.Parser.Term.let, ``Lean.Parser.Term.have,
    ``Lean.Parser.Term.letId, ``Lean.Parser.Term.letIdDecl, ``Lean.Parser.Term.letEqnsDecl,
    ``Lean.Parser.Term.letRecDecl, ``Lean.Parser.Term.whereDecls,
    ``Lean.Parser.Term.structInstField, ``Lean.Parser.Term.doLet, ``Lean.Parser.Term.doLetArrow,
    ``Lean.Parser.Term.doIdDecl, ``Lean.Parser.Term.doCatch, ``Lean.Parser.Term.doErased,
    ``Lean.Parser.Term.doErasedArrow, ``Lean.Parser.Term.letIdDeclNoBinders,
    ``Lean.Parser.Term.doReassign, ``Lean.Parser.Term.doReassignArrow, ``Lean.Parser.Tactic.intro,
    ``tacticFunext___, ``Lean.Parser.Tactic.tacticHave__, ``Lean.Parser.Tactic.tacticLet__,
    ``Lean.Parser.Tactic.mhave, ``Lean.Parser.Tactic.mreplace,
    -- Write types, which `holeTypeMessage` checks, and bind a name only with a type they write: the
    -- hypotheses of `if h : c`, `by_cases h : p`, `suffices h : p`, `clear_value (h : a = b)`, and
    -- `grind`'s `have`. `show` states a goal, as a term or a tactic, and binds no name.
    ``Lean.Parser.Term.typeSpec, ``Lean.Parser.Term.typeAscription, ``Lean.Parser.Term.structInst,
    ``Lean.Parser.Term.sufficesDecl, ``Lean.Parser.Tactic.tacticSuffices_, ``termDepIfThenElse,
    ``Lean.Parser.Tactic.tacDepIfThenElse, ``Lean.Parser.Term.doIfProp, ``«tacticBy_cases_:_»,
    ``Lean.Parser.Tactic.clearValueHyp, ``Lean.Parser.Tactic.Grind.haveSilent,
    ``Std.WP.tripleNotation, ``Lean.Parser.Term.show, ``Lean.Parser.Tactic.show,
    -- Patterns: bind names that `patternMessage` or `barePatternMessage` checks. A pattern that
    -- destructures gives its names the types of the parts it matches, one that does not states its
    -- type, and the hypothesis of `for h : x in xs` has the type `x ∈ xs`.
    ``Lean.Parser.Term.letDecl, ``Lean.Parser.Term.letPatDecl, ``Lean.Parser.Term.doPatDecl,
    ``Lean.Parser.Term.doLetElse, ``Lean.Parser.Term.doIfLet, ``termIfLet,
    ``Lean.Parser.Term.doForDecl, ``Lean.Parser.Term.namedPattern, ``Lean.Parser.Tactic.rintro,
    ``Lean.Parser.Tactic.rintroPat.binder, ``Lean.Parser.Tactic.rintroPat.one,
    ``Lean.Parser.Tactic.obtain, ``Lean.Parser.Tactic.rcases, ``Lean.Parser.Tactic.rcasesPatLo,
    ``Lean.Parser.Tactic.rcasesPatMed, ``Lean.Parser.Tactic.rcasesPat.clear,
    ``Lean.Parser.Tactic.rcasesPat.explicit, ``Lean.Parser.Tactic.rcasesPat.ignore,
    ``Lean.Parser.Tactic.rcasesPat.one, ``Lean.Parser.Tactic.rcasesPat.paren,
    ``Lean.Parser.Tactic.rcasesPat.tuple,
    -- Banned by `bannedBinderMessage` in the forms that cannot state a type, and otherwise bind
    -- names that a binder rule checks. A structure-instance field written as match alternatives is
    -- banned with the field, and only `match_expr` patterns bind names. Syntax a rule bans in every
    -- form, such as `intros`, `ext`, and `conv`'s `ext`, needs no entry.
    ``Lean.Parser.Term.fun, ``Lean.Parser.Termination.terminationBy,
    ``Lean.Elab.Tactic.Ext.tacticExt1___, ``Batteries.Tactic.byContra,
    ``Lean.Parser.Term.structInstFieldEqns, ``Lean.Parser.Term.matchExpr,
    ``Lean.Parser.Term.matchExprAlts, ``Lean.Parser.Term.matchExprAlt,
    ``Lean.Parser.Term.matchExprElseAlt, ``Lean.Parser.Term.matchExprPat,
    -- Bind names whose types the syntax fixes, which the binder rule accepts: the parts of a value
    -- that a `match`, `induction`, `cases`, or `injection` alternative, an equation of a
    -- definition, or a `matches` pattern names, the hypothesis of `match h : e`, whose type is
    -- `e = pattern`, and the hypothesis `specialize h a` puts in place of `h`, whose type is that
    -- of `h a`. Std.WP `frames` patterns name a program's arguments; `vcgen` binds names that code
    -- can use only in them and in its `invariants` alternatives, which are kinds of their own.
    ``Lean.Parser.Term.match, ``Lean.Parser.Tactic.match, ``Lean.Parser.Term.doMatch,
    ``Lean.Parser.Term.matchDiscr, ``Lean.Parser.Term.matchAlts, ``Lean.Parser.Term.matchAlt,
    ``Lean.Parser.Term.matchAltsWhereDecls, ``Lean.Parser.Command.declValEqns,
    ``Lean.«term_Matches_|», ``Lean.Parser.Tactic.induction, ``Lean.Parser.Tactic.cases,
    ``Lean.Parser.Tactic.inductionAlts, ``Lean.Parser.Tactic.inductionAlt,
    ``Lean.Parser.Tactic.inductionAltLHS, ``Lean.Parser.Tactic.injection,
    ``Lean.Parser.Tactic.specialize, ``Lean.Parser.Tactic.vcgen, ``Lean.Parser.Tactic.frameAlt,
    -- Name hypotheses that already have types, which `namingKinds` exempts from `boundNameMessage`,
    -- or hold such names.
    ``Lean.Parser.Tactic.case, ``Lean.Parser.Tactic.caseArg, ``Lean.Parser.Tactic.«tacticNext_=>_»,
    ``Lean.Parser.Tactic.Conv.«convNext__=>_», ``Lean.Parser.Tactic.Grind.next,
    ``Lean.Parser.Tactic.renameI, ``Lean.Parser.Tactic.Grind.renameI,
    ``Lean.Parser.Tactic.elimTarget, ``Lean.Parser.Tactic.clearValue,
    ``Lean.Parser.Tactic.clearValueArg,
    -- A name or `_` that the node around it binds, which `boundNameMessage` rejects outside
    -- `namingKinds`.
    ``Lean.binderIdent,
    -- Terms that bind no names and write no types. `Type u` writes a universe level, and `_`,
    -- `?x`, and `..` stand for terms; `holeTypeMessage` rejects them in a written type.
    ``Lean.Parser.Term.anonymousCtor, ``Lean.Parser.Term.app, ``Lean.Parser.Term.arrow,
    ``Lean.Parser.Term.binderDefault, ``Lean.Parser.Term.binderTactic, ``Lean.Parser.Term.byTactic,
    ``Lean.Parser.Term.byTactic', ``Lean.Parser.Term.dotIdent, ``Lean.Parser.Term.doubleQuotedName,
    ``Lean.Parser.Term.ellipsis, ``Lean.Parser.Term.fromTerm, ``Lean.Parser.Term.hole,
    ``Lean.Parser.Term.hygienicLParen, ``Lean.Parser.Term.letConfig,
    ``Lean.Parser.Term.namedArgument, ``Lean.Parser.Term.nestedAction,
    ``Lean.Parser.Term.optEllipsis, ``Lean.Parser.Term.paren, ``Lean.Parser.Term.proj,
    ``Lean.Parser.Term.prop, ``Lean.Parser.Term.quotedName, ``Lean.Parser.Term.structInstFieldDef,
    ``Lean.Parser.Term.structInstFields, ``Lean.Parser.Term.structInstLVal,
    ``Lean.Parser.Term.syntheticHole, ``Lean.Parser.Term.tuple, ``Lean.Parser.Term.type,
    ``Lean.Parser.Level.hole, fieldIdxKind, interpolatedStrKind, interpolatedStrLitKind, ``termS!_,
    ``termIfThenElse, ``term!_, ``«term¬_», ``«term_&&_», ``«term_||_», ``«term_∧_», ``«term_∨_»,
    ``«term_↔_», ``«term_==_», ``«term_!=_», ``«term_=_», ``«term_≠_», ``«term_<_», ``«term_>_»,
    ``«term_≤_», ``«term_≥_», ``«term_+_», ``«term_-_», ``«term_*_», ``«term_/_», ``«term_%_»,
    ``«term_^_», ``«term_++_», ``«term_::_», ``«term_<|>_», ``«term_×_», ``«term_∘_», ``«term_|>_»,
    ``«term_<|_», ``«term_<$>_», ``«term_>>=_», ``«term[_]», ``«term#[_,]», ``«term{}», ``«term{_}»,
    ``«term__[_]», ``«term__[_]_?», ``«term__[_]_!», ``BitVec.«term__#'__», ``Vector.«term#v[_,]»,
    ``Std.Legacy.Range.«term[_:_]», ``Std.Do.«term⌜_⌝»,
    -- `do` elements that bind no names and write no types; the bindings in them are kinds of their
    -- own.
    ``Lean.Parser.Term.do, ``Lean.Parser.Term.doSeqIndent, ``Lean.Parser.Term.doSeqItem,
    ``Lean.Parser.Term.doExpr, ``Lean.Parser.Term.doReturn, ``Lean.Parser.Term.doBreak,
    ``Lean.Parser.Term.doIf, ``Lean.Parser.Term.doIfLetPure, ``Lean.Parser.Term.doFor,
    ``Lean.Parser.Term.doWhile, ``Lean.Parser.Term.doTry, ``Lean.Parser.Term.doFinally,
    -- Tactics that bind no names and write no types. The `?x` holes `apply` and `refine` leave
    -- are goals, not hypotheses, and `simp_all`, like `simp`, must name its lemmas with `only`.
    -- No declaration names the kinds of the `⊢` in a location and the node that holds it.
    ``Lean.Parser.Tactic.tacticSeq, ``Lean.Parser.Tactic.tacticSeq1Indented, ``Lean.cdot,
    ``Lean.cdotTk, ``Lean.Parser.Tactic.«tactic_<;>_», ``Lean.Parser.Tactic.allGoals,
    ``Lean.Parser.Tactic.apply, ``Lean.Parser.Tactic.assumption, ``Lean.Parser.Tactic.constructor,
    ``Lean.Parser.Tactic.contradiction, ``Lean.Parser.Tactic.exact,
    ``Lean.Parser.Tactic.«tacticExists_,,», ``Lean.Parser.Tactic.tacticExfalso,
    ``Lean.Parser.Tactic.first, ``Lean.Parser.Tactic.left, ``Lean.Parser.Tactic.refine,
    ``Lean.Parser.Tactic.right, ``Lean.Parser.Tactic.subst, ``Lean.Parser.Tactic.tacticRfl,
    ``Lean.Parser.Tactic.tacticTrivial, ``Lean.Parser.Tactic.tacticTry_,
    ``Lean.Parser.Tactic.unfold, ``Lean.Parser.Tactic.decide, ``Lean.Parser.Tactic.omega,
    ``Lean.Parser.Tactic.optConfig, ``Lean.Parser.Tactic.simp, ``Lean.Parser.Tactic.simpAll,
    ``Lean.Parser.Tactic.simpLemma,
    ``Lean.Parser.Tactic.rwSeq, ``Lean.Parser.Tactic.rwRuleSeq, ``Lean.Parser.Tactic.rwRule,
    ``Lean.Parser.Tactic.location, ``Lean.Parser.Tactic.locationHyp,
    ``Lean.Parser.Tactic.locationType, ``Lean.Parser.Tactic.locationWildcard, `patternIgnore,
    `token.«⊢», ``Lean.Parser.Tactic.grind, ``Lean.Parser.Tactic.Grind.grindSeq,
    ``Lean.Parser.Tactic.Grind.grindSeq1Indented, ``Lean.Parser.Tactic.Grind.grindStep,
    ``Lean.Parser.Tactic.Grind.finish, ``Lean.Parser.Tactic.Conv.conv,
    ``Lean.Parser.Tactic.Conv.convSeq, ``Lean.Parser.Tactic.Conv.convSeq1Indented,
    ``Lean.Parser.Tactic.Conv.convRw__, ``Plausible.Decorations.tacticMk_decorations]

end ProjectNameAudit
