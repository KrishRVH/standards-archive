import Batteries.Tactic.Congr
import Batteries.Tactic.Init
import ProjectNameAudit.Finding
import ProjectNameAudit.Policy
import Std.Tactic.Do.Syntax

/-!
# Source audit

Checks every owned `.lean` file: the text rules that stand in for a formatter,
and syntax rules the compiler cannot express, which reject syntax of any kind
not yet reviewed against the binder rule. The syntax rules run before any
owned code is compiled, and they parse without elaborating: a banned command
such as `#eval` would otherwise run, inside the build or inside this audit,
before the rule that bans it. Each file is parsed with the syntax of its
dependency imports and the scope its `namespace`, `section`, and `open` commands
set, as the compiler parses it. Owned imports are skipped: owned modules may not
be built yet, and they cannot define syntax.
-/

namespace ProjectNameAudit

open Lean System

/-- Keywords no owned file may contain, grouped by what each one does, each group with the
remedy its findings state. `bannedAtomRemedy?` also bans every `#` command, every `builtin_` and
`register_` command, and `unsafe` outside the audit tool. -/
def bannedAtoms : List (String × List String) :=
  [ -- Bypasses the kernel or hides code from it.
    ("finish the proof", ["sorry", "admit"]),
    ("use `decide` or another proof the kernel checks", ["native_decide", "bv_decide", "bv_check"]),
    ("state it as a theorem and prove it", ["axiom"]),
    ("write a total definition that recurses structurally or proves termination with " ++
      "`termination_by`", ["opaque", "partial"]),
    ("give it a computable definition", ["noncomputable"]),
    ("define it in Lean", ["extern", "test_extern", "init_quot"]),
    -- Changes options that belong in the Lake configuration.
    ("set options in `lakefile.toml`, and split a slow proof into lemmas",
      ["set_option", "unlock_limits"]),
    -- Runs code during elaboration, or defines syntax, macros, elaborators, simplification
    -- procedures, or initializers.
    ("write plain definitions and theorems; owned code defines no syntax and runs nothing " ++
      "while it compiles",
      ["run_cmd", "run_elab", "run_meta", "run_tac", "set_library_suggestions", "macro",
        "macro_rules", "syntax", "declare_syntax_cat", "elab", "elab_rules", "elab_stx_quot",
        "declare_config_elab", "declare_config_elab_legacy", "declare_command_config_elab",
        "declare_command_config_elab_legacy", "declare_core_config_elab",
        "declare_term_config_elab", "declare_simp_like_tactic", "binder_predicate", "notation",
        "infix", "infixl", "infixr", "prefix", "postfix", "initialize", "simproc",
        "simproc_decl", "dsimproc", "dsimproc_decl", "cbv_simproc", "cbv_simproc_decl",
        "simproc_pattern%", "cbv_simproc_pattern%", "grind_propagator", "declare_sint_simprocs",
        "declare_uint_simprocs"]),
    -- Leaves an unpinned search behind.
    ("run it in your editor, then write the call it suggests",
      ["simp?", "simp?!", "simp_all?", "simp_all?!", "dsimp?", "dsimp?!", "simpa?", "simpa?!",
        "exact?", "apply?", "rw?", "try?", "grind?", "bv_decide?", "mvcgen?"])]

/-- Whether a keyword is a `#` command, such as `#eval` or `#print`. The literal openers `#[`
and `#v[` are not commands. -/
def isHashCommand (value : String) : Bool :=
  match value.toList with
  | '#' :: first :: rest =>
    first.isAlpha &&
      rest.all (fun (char : Char) => char.isAlphanum || char == '_' || char == '!' || char == '?')
  | _ => false

/-- The remedy for a keyword an owned file of the given role may not contain, or `none` if it
may. `builtin_` commands belong to Lean itself, and every `register_` command declares an
initializer. The audit tool may use `unsafe`, because it must call Lean's importer. -/
def bannedAtomRemedy? (role : Role) (value : String) : Option String :=
  match bannedAtoms.find? (fun (group : String × List String) => group.2.contains value) with
  | some group => some group.1
  | none =>
    if isHashCommand value then
      some "check concrete cases with `example ... := by decide` or in the test executable"
    else if value.startsWith "builtin_" || value.startsWith "register_" then
      some "owned code runs nothing when it is imported"
    else if value == "unsafe" && role != .audit then some "write it in safe Lean"
    else none

/-- Attributes no owned declaration may carry, grouped by what each one does, each group with
the remedy its findings state. `bannedAttributeRemedy?` also bans every `builtin_` attribute and
every parser attribute. -/
def bannedAttributes : List (String × List Name) :=
  [("remove it, so the kernel checks the code that runs",
      [`implemented_by, `export, `extern, `never_extract, `csimp, `cpass]),
    -- The audit itself imports the module, which would run an initializer.
    ("remove it: owned code runs nothing when it is imported", [`init]),
    ("remove it: owned code registers nothing the elaborator, simplifier, or pretty printer runs",
      [`command_elab, `term_elab, `tactic, `macro, `doElem_elab, `doElem_control_info,
        `inductive_elab, `grind_tactic, `try_tactic, `try_suggestion, `library_suggestions,
        `sym_discharger, `sym_simproc, `sym_dsimproc, `frameproc, `simprocAttr, `sevalprocAttr,
        `cbvSimprocAttr, `simprocBuiltinAttr, `sevalprocBuiltinAttr, `cbvSimprocBuiltinAttr,
        `grindPropagatorBuiltinAttr, `delab, `app_unexpander, `formatter, `parenthesizer,
        `combinator_formatter, `combinator_parenthesizer, `category_parenthesizer,
        `quot_precheck, `run_parser_attribute_hooks, `run_builtin_parser_attribute_hooks,
        `doc_role, `doc_directive, `doc_code_block, `doc_command, `doc_block_md, `doc_inline_md,
        `doc_code_block_suggestions, `doc_code_suggestions, `deferred_doc_check]),
    -- The audit's own linter pass runs registered linters.
    ("remove it: owned code registers no linters",
      [`env_linter, `missing_docs_handler, `unused_variables_ignore_fn,
        `package_code_quality_check]),
    ("fix what the linter reports instead of exempting the declaration", [`nolint]),
    ("remove it: owned code registers nothing the language server runs",
      [`code_action_provider, `command_code_action, `hole_code_action, `server_rpc_method,
        `widget_module])]

/-- The remedy for an attribute no owned declaration may carry, or `none` if it may. `builtin_`
attributes belong to Lean itself, and every parser attribute registers code the parser runs. -/
def bannedAttributeRemedy? (name : Name) : Option String :=
  match bannedAttributes.find? (fun (group : String × List Name) => group.2.contains name) with
  | some group => some group.1
  | none =>
    if name.toString.startsWith "builtin_" || name.toString.endsWith "_parser" then
      some "remove it: owned code registers nothing the parser or elaborator runs"
    else none

/-- The attribute an attribute instance applies, named as Lean's elaborator names it: the
identifier of a simple attribute, otherwise the last component of its syntax kind. -/
def attributeName? (stx : Syntax) : Option Name :=
  if stx.isOfKind ``Lean.Parser.Term.attrInstance then
    let attr : Syntax := stx[1]
    if attr.isOfKind ``Lean.Parser.Attr.simple then some attr[0].getId.eraseMacroScopes
    else
      match attr.getKind with
      | .str _ last => some (Name.mkSimple last)
      | _ => none
  else none

/-- Simplifier tactics that must name their lemmas with `only`. -/
def onlyRequired : List SyntaxNodeKind :=
  [``Lean.Parser.Tactic.simp, ``Lean.Parser.Tactic.simpAll, ``Lean.Parser.Tactic.dsimp,
    ``Lean.Parser.Tactic.simpa, ``Lean.Parser.Tactic.simpaUsingBang,
    ``Lean.Parser.Tactic.simpArith, ``Lean.Parser.Tactic.simpAllArith,
    ``Lean.Parser.Tactic.simpAutoUnfold, ``Lean.Parser.Tactic.dsimpAutoUnfold]

/-- Characters that render invisibly or reorder text, so source can read differently from
what the compiler sees. -/
def invisibleChars : List Char :=
  [0x00A0, 0x00AD, 0x200B, 0x200C, 0x200D, 0x200E, 0x200F, 0x2028, 0x2029, 0x202A, 0x202B,
    0x202C, 0x202D, 0x202E, 0x2060, 0x2066, 0x2067, 0x2068, 0x2069, 0xFEFF].map Char.ofNat

/-- The module name a source path compiles to. -/
def moduleOf (path : FilePath) : Name :=
  (path.withExtension "").components.foldl
    (fun (name : Name) (component : String) =>
      if component == "." then name else Name.str name component)
    Name.anonymous

/-- The directories at the project root that hold no owned source: Lake's build output and package
checkouts, and git's repository data. Lake builds a `.lean` file in any other directory, hidden or
not, when a module name reaches it, so every other directory is searched. -/
def skippedDirectories : List FilePath :=
  [FilePath.mk "." / ".lake", FilePath.mk "." / ".git"]

/-- Every `.lean` file under the project outside `skippedDirectories`. -/
def sourceFiles : IO (Array FilePath) := do
  let files : Array FilePath ← FilePath.walkDir "."
    (fun (dir : FilePath) => pure !(skippedDirectories.contains dir))
  pure ((files.filter (fun (file : FilePath) => file.extension == some "lean")).qsort
    (fun (left : FilePath) (right : FilePath) => left.toString < right.toString))

/-- Owned modules, found by source path, whose role is one of `roles`. -/
def modulesFor (roles : List Role) : IO (Array Name) := do
  let modules : Array Name := (← sourceFiles).map moduleOf
  pure (modules.filter (fun (module : Name) =>
    match roleOf module with
    | some role => roles.contains role
    | none => false))

/-- Text rules: LF line endings, no tabs, no trailing whitespace, no invisible characters,
bounded line length, and exactly one final newline. -/
def textFindings (path : FilePath) (text : String) : Array Finding := Id.run do
  let mut findings : Array Finding := #[]
  let lines : List String := text.splitOn "\n"
  let mut number : Nat := 0
  for (line : String) in lines do
    number := number + 1
    let at_ : String := s!"{path}:{number}"
    if line.contains '\r' then
      findings := findings.push ⟨at_, "carriage return; use LF line endings"⟩
    if line.contains '\t' then
      findings := findings.push ⟨at_, "tab character; indent with spaces"⟩
    if line.endsWith " " then
      findings := findings.push ⟨at_, "trailing whitespace; delete it"⟩
    if line.any (fun (char : Char) => invisibleChars.contains char) then
      findings := findings.push
        ⟨at_, "invisible or bidirectional control character; delete it, or escape it in a string"⟩
    if line.length > maxLineLength then
      findings := findings.push ⟨at_, s!"line longer than {maxLineLength} characters; wrap it"⟩
  if !text.endsWith "\n" || text.endsWith "\n\n" then
    findings := findings.push ⟨s!"{path}", "file must end with exactly one newline"⟩
  pure findings

/-- Whether a simplifier call names its lemmas with `only`, searching its own arguments but
not nested tactic blocks. -/
def hasOnly (stx : Syntax) : Bool :=
  let level1 : Array Syntax := stx.getArgs
  let level2 : Array Syntax := level1.flatMap (fun (child : Syntax) => child.getArgs)
  let level3 : Array Syntax := level2.flatMap (fun (child : Syntax) => child.getArgs)
  (level1 ++ level2 ++ level3).any (fun (child : Syntax) => child.isToken "only")

/-- The number of nodes and tokens in a syntax tree, which bounds how deeply its nodes nest. -/
def syntaxSize (stx : Syntax) : Nat := Id.run do
  let mut size : Nat := 0
  for (_ : Syntax) in stx.topDown do
    size := size + 1
  return size

/-- Whether a binder syntax carries its type. Bare names, holes, anonymous constructor patterns,
and `(name :)`, which writes no type, do not. -/
def isTypedBinder (binder : Syntax) : Bool :=
  (binder.isOfKind ``Lean.Parser.Term.typeAscription && binder[3].getNumArgs > 0) ||
    binder.isOfKind ``Lean.Parser.Term.instBinder ||
    (binder.isOfKind ``Lean.Parser.Term.explicitBinder && binder[2].getNumArgs > 0) ||
    (binder.isOfKind ``Lean.Parser.Term.implicitBinder && binder[2].getNumArgs > 0) ||
    (binder.isOfKind ``Lean.Parser.Term.strictImplicitBinder && binder[2].getNumArgs > 0)

/-- Whether any binder in a group of binders lacks a type. -/
def hasUntypedBinder (binders : Syntax) : Bool :=
  binders.getArgs.any (fun (binder : Syntax) => !isTypedBinder binder)

/-- The parts of a node: its children, with the children of each `null` node among them spliced
in, two levels deep, as the parser groups optional and repeated parts. -/
def nodeParts (stx : Syntax) : Array Syntax :=
  let splice (nodes : Array Syntax) : Array Syntax := nodes.flatMap (fun (child : Syntax) =>
    if child.isOfKind nullKind then child.getArgs else #[child])
  splice (splice stx.getArgs)

/-- The rule for binders that can state their type: each one does, and every definition, local
definition, and structure field states its type. A `do` binding with `←` is checked where it
binds a name, not where `name ← ...` reassigns a `let mut` variable. -/
def untypedBinderMessage (stx : Syntax) : Option String :=
  let kind : SyntaxNodeKind := stx.getKind
  if kind == ``Lean.Parser.Term.explicitBinder || kind == ``Lean.Parser.Term.implicitBinder ||
      kind == ``Lean.Parser.Term.strictImplicitBinder then
    if stx[2].getNumArgs == 0 then some "binder without a type; write `(name : Type)`" else none
  else if kind == ``Lean.Parser.Command.optDeclSig || kind == ``Lean.Parser.Command.declSig then
    if hasUntypedBinder stx[0] then
      some "declaration binder without a type; write `(name : Type)`"
    else none
  else if kind == ``Lean.Parser.Command.givenClause then
    if hasUntypedBinder stx[1] then
      some "declaration binder without a type; write `(name : Type)`"
    else none
  else if kind == ``Lean.Parser.Command.definition || kind == ``Lean.Parser.Command.abbrev ||
      kind == ``Lean.Parser.Command.example then
    let signature : Syntax :=
      if kind == ``Lean.Parser.Command.example then stx[1] else stx[2]
    if signature[1].getNumArgs == 0 then
      some "definition without a result type; write `: Type` after its binders"
    else none
  else if kind == ``Lean.Parser.Command.structSimpleBinder ||
      kind == ``Lean.Parser.Command.structExplicitBinder then
    let signature : Syntax :=
      if kind == ``Lean.Parser.Command.structSimpleBinder then stx[2] else stx[3]
    if signature[1].getNumArgs == 0 then
      some "structure field without a type; write `name : Type`"
    else none
  else if kind == ``Lean.Parser.Term.basicFun then
    if stx[1].getNumArgs == 0 && hasUntypedBinder stx[0] then
      some "fun binder without a type; write `fun (name : Type) => ...`"
    else none
  else if kind == ``Lean.Parser.Term.forall then
    if stx[2].getNumArgs == 0 && hasUntypedBinder stx[1] then
      some "∀ binder without a type; write `∀ (name : Type), ...`"
    else none
  else if kind == ``Lean.unbracketedExplicitBinders then
    if stx[1].getNumArgs == 0 then some "∃ binder without a type; write `∃ (name : Type), ...`"
    else none
  else if kind == ``«term{_:_//_}» then
    if stx[2].getNumArgs == 0 then
      some "subtype binder without a type; write `{ name : Type // ... }`"
    else none
  else if kind == ``Lean.Parser.Term.letIdDecl || kind == ``Lean.Parser.Term.letEqnsDecl then
    if hasUntypedBinder stx[1] then
      some "let, have, where, or let rec binder without a type; write `(name : Type)`"
    else if stx[2].getNumArgs == 0 then
      some ("let, have, where, or let rec definition without a type; write `name : Type` " ++
        "before its `:=` or alternatives")
    else none
  else if kind == ``Lean.Parser.Term.structInstField then
    if hasUntypedBinder stx[1][0] then
      some "structure instance field binder without a type; write `field (name : Type) := ...`"
    else none
  else if kind == ``Lean.Parser.Term.doLetArrow then
    if stx[3].isOfKind ``Lean.Parser.Term.doIdDecl && stx[3][1].getNumArgs == 0 then
      some "do binding without a type; write `let name : Type ← ...`"
    else none
  else if kind == ``Lean.Parser.Term.doCatch then
    if stx[2].getNumArgs == 0 then some "catch without a type; write `catch name : Type => ...`"
    else none
  else if kind == ``Lean.Parser.Term.doErased then
    if stx[2][2].getNumArgs == 0 then
      some "erased binding without a type; write `erased name : Type := ...`"
    else none
  else if kind == ``Lean.Parser.Term.doErasedArrow then
    if stx[2][1].getNumArgs == 0 then
      some "erased binding without a type; write `erased name : Type ← ...`"
    else none
  else if kind == ``Std.Do.«term_⇓_=>_» || kind == ``Std.Do.«term_⇓?_=>_» then
    if hasUntypedBinder stx[2] then some "⇓ binder without a type; write `⇓ (name : Type) => ...`"
    else none
  else if kind == ``Lean.Parser.Tactic.intro then
    if stx[1].getNumArgs == 0 || hasUntypedBinder stx[1] then
      some "intro without a type; write `intro (name : Type)`"
    else none
  else if kind == ``tacticFunext___ then
    if stx[1].getNumArgs == 0 || hasUntypedBinder stx[1] then
      some "funext without a type; write `funext (name : Type)`"
    else none
  else if kind == ``Lean.Parser.Tactic.mhave || kind == ``Lean.Parser.Tactic.mreplace then
    if stx[2].getNumArgs == 0 then
      some s!"{stx[0].getAtomVal} without a type; write `{stx[0].getAtomVal} name : Type := ...`"
    else none
  else none

/-- Tactics that apply extensionality lemmas as long as they can: `ext`, and Batteries' `rcongr`
and `congr ... with`, which run it. Once their patterns run out, each introduces the remaining
variables without names or types, and how many remain depends on the lemmas, which syntax cannot
show, so none of their forms can state every type. -/
def extIntroducers : List (SyntaxNodeKind × String) :=
  [(``Lean.Elab.Tactic.Ext.ext, "ext"), (``Batteries.Tactic.rcongr, "rcongr"),
    (``Batteries.Tactic.congrConfigWith, "congr ... with")]

/-- Whether syntax is an `rintro` pattern. -/
def isIntroPattern (stx : Syntax) : Bool :=
  stx.isOfKind ``Lean.Parser.Tactic.rintroPat.one ||
    stx.isOfKind ``Lean.Parser.Tactic.rintroPat.binder

/-- The rule for syntax that binds names it cannot state the type of: it is banned, and each
finding names the form to write instead. -/
def bannedBinderMessage (stx : Syntax) : Option String :=
  let kind : SyntaxNodeKind := stx.getKind
  if kind == ``Lean.Parser.Term.fun && stx[1].isOfKind ``Lean.Parser.Term.matchAlts then
    some ("fun with match alternatives cannot state its argument's type; write " ++
      "`fun (name : Type) => match name with ...`")
  else if kind == ``Lean.Parser.Tactic.introMatch then
    some ("intro with match alternatives cannot state its variable's type; write " ++
      "`intro (name : Type)`, then `match name with ...`")
  else if kind == ``Lean.Parser.Term.doCatchMatch then
    some ("catch with match alternatives cannot state the exception's type; write " ++
      "`catch name : Type => match name with ...`")
  else if kind == ``Lean.Parser.Term.structInstField &&
      stx[1][2].isOfKind ``Lean.Parser.Term.structInstFieldEqns then
    some ("structure instance field with match alternatives cannot state its arguments' types; " ++
      "write `field (name : Type) := match name with ...`")
  else if kind == ``Lean.Parser.Tactic.intros then
    some "intros cannot state types; write `intro (name : Type)`"
  else if kind == ``Lean.«term∀__,_» || kind == ``Lean.«term∃__,_» then
    some ("binder predicate cannot state its variable's type; write " ++
      "`∀ (name : Type), name ∈ s → ...` or `∃ (name : Type), name ∈ s ∧ ...`")
  else if kind == ``Lean.Parser.Term.cdot then
    some "`·` stands for an argument without a type; write `fun (name : Type) => ...`"
  else if kind == ``Lean.Parser.Termination.terminationBy && stx[2].getNumArgs > 0 then
    some ("termination_by binders cannot state types; name the parameters with types before " ++
      "the colon and write `termination_by measure`")
  else if kind == ``Lean.Parser.Tactic.generalize then
    some ("generalize cannot state its variable's type; write " ++
      "`obtain ⟨name, h⟩ : ∃ (name : Type), value = name := ⟨value, rfl⟩` and rewrite with `h`")
  else if kind == ``Lean.Parser.Tactic.extractLets ||
      kind == ``Lean.Parser.Tactic.Conv.extractLets then
    some "extract_lets cannot state its variables' types; write `intro (name : Type)`"
  else if let some (tactic : String) := extIntroducers.lookup kind then
    some (s!"{tactic} introduces the variables its patterns leave out without types; write " ++
      "`funext (name : Type)`, or `apply` the extensionality lemma, then `intro (name : Type)`")
  else if kind == ``Lean.Elab.Tactic.Ext.tacticExt1___ && !(nodeParts stx).any isIntroPattern then
    some ("ext1 without patterns introduces variables without types; write a `(name : Type)` " ++
      "pattern for each")
  else if kind == ``Lean.Parser.Tactic.Conv.ext then
    some ("conv's ext introduces variables without types; prove the equation of functions with " ++
      "`funext (name : Type)` before `conv`, or rewrite under the binder with `simp only [...]`")
  else if kind == ``Batteries.Tactic.byContra && stx[1].getNumArgs == 0 &&
      stx[2].getNumArgs == 0 then
    some "by_contra without a type; write `by_contra name : ¬Type`"
  else if kind == ``Lean.Parser.Term.letMVar then
    some ("let_mvar% binds a metavariable without a type; it is elaborator syntax, so write " ++
      "`let name : Type := ...`")
  else if kind == ``Lean.Parser.Tactic.mspecializePure then
    some ("mspecialize_pure cannot state its result's type; write " ++
      "`mhave name : Type := ...`")
  else if kind == ``Lean.Parser.Tactic.mdup then
    some "mdup cannot state its copy's type; write `mhave name : Type := ...`"
  else if kind == ``Lean.Parser.Term.matchExprPat &&
      (stx[0].getNumArgs > 0 || stx[2].getArgs.any Syntax.isIdent) then
    some ("match_expr and let_expr patterns cannot state the types of the names they bind; " ++
      "take the expression apart with typed bindings, such as `let name : Expr := ...`")
  else none

/-- Whether a term pattern binds a name, or nothing, without destructuring: a name, `_`, or such
a pattern in parentheses, as `name@pattern`, or as `(pattern :)`, which writes no type. A
pattern that states a type, as `(pattern : Type)`, does not count, and neither does a name of
several components, such as `Option.none`, which names a constant the pattern matches. `fuel`
bounds the layers it looks through; past it, the pattern counts as binding a name. -/
def bindsWithoutDestructuring : Nat → Syntax → Bool
  | 0, _ => true
  | fuel + 1, pattern =>
    if pattern.isIdent then pattern.getId.isAtomic
    else if pattern.isOfKind ``Lean.Parser.Term.hole then true
    else if pattern.isOfKind ``Lean.Parser.Term.paren then
      bindsWithoutDestructuring fuel pattern[1]
    else if pattern.isOfKind ``Lean.Parser.Term.namedPattern then
      bindsWithoutDestructuring fuel pattern[3]
    else if pattern.isOfKind ``Lean.Parser.Term.typeAscription then
      pattern[3].getNumArgs == 0 && bindsWithoutDestructuring fuel pattern[1]
    else false

/-- Whether a term pattern destructures nothing, as `bindsWithoutDestructuring` describes. -/
def isBarePattern (pattern : Syntax) : Bool :=
  bindsWithoutDestructuring (syntaxSize pattern) pattern

/-- Whether an `rcases` pattern binds a name, or nothing, without destructuring: a name other
than `rfl`, `_`, or such a pattern after `@` or in parentheses, with no type. `-` binds nothing
and `rfl` substitutes the equation it matches, so neither counts. `fuel` bounds the layers it
looks through; past it, the pattern counts as binding a name. -/
def bindsCaseWithoutDestructuring : Nat → Syntax → Bool
  | 0, _ => true
  | fuel + 1, pattern =>
    if pattern.isOfKind ``Lean.Parser.Tactic.rcasesPat.one then pattern[0].getId != `rfl
    else if pattern.isOfKind ``Lean.Parser.Tactic.rcasesPat.ignore then true
    else if pattern.isOfKind ``Lean.Parser.Tactic.rcasesPat.explicit ||
        pattern.isOfKind ``Lean.Parser.Tactic.rcasesPat.paren then
      bindsCaseWithoutDestructuring fuel pattern[1]
    else if pattern.isOfKind ``Lean.Parser.Tactic.rcasesPatLo then
      pattern[1].getNumArgs == 0 && bindsCaseWithoutDestructuring fuel pattern[0]
    else if pattern.isOfKind ``Lean.Parser.Tactic.rcasesPatMed then
      pattern[0].getNumArgs == 1 && bindsCaseWithoutDestructuring fuel pattern[0][0]
    else false

/-- Whether an `rcases` pattern destructures nothing, as `bindsCaseWithoutDestructuring`
describes. -/
def isBareCasesPattern (pattern : Syntax) : Bool :=
  bindsCaseWithoutDestructuring (syntaxSize pattern) pattern

/-- The top-level components of an `rcases` pattern, as `rcases` and `obtain` split a pattern
across several targets: the components of a tuple, looking through parentheses, `@`, and a
single alternative, or else the pattern itself. A pattern with a type is one component. `fuel`
bounds the layers it looks through. -/
def casesComponents : Nat → Syntax → Array Syntax
  | 0, pattern => #[pattern]
  | fuel + 1, pattern =>
    if pattern.isOfKind ``Lean.Parser.Tactic.rcasesPatMed && pattern[0].getNumArgs == 1 then
      casesComponents fuel pattern[0][0]
    else if pattern.isOfKind ``Lean.Parser.Tactic.rcasesPatLo && pattern[1].getNumArgs == 0 then
      casesComponents fuel pattern[0]
    else if pattern.isOfKind ``Lean.Parser.Tactic.rcasesPat.paren ||
        pattern.isOfKind ``Lean.Parser.Tactic.rcasesPat.explicit then
      casesComponents fuel pattern[1]
    else if pattern.isOfKind ``Lean.Parser.Tactic.rcasesPat.tuple then pattern[1].getSepArgs
    else #[pattern]

/-- Whether matching a pattern, given by its top-level `components`, against `targets` targets,
two or more, binds a target without destructuring it: `rcases` and `obtain` give each target but
the last one component, the last target the remaining components as a tuple, and a target left
without a component the pattern `_`. -/
def leavesTargetBare (targets : Nat) (components : Array Syntax) : Bool :=
  components.size < targets || (components.extract 0 (targets - 1)).any isBareCasesPattern ||
    (components.size == targets && components.back?.any isBareCasesPattern)

/-- The finding for `rcases` or `obtain` with several targets, one of which its pattern binds
without destructuring it. -/
def severalTargetsMessage (tactic : String) : String :=
  s!"{tactic} with several targets binds one without destructuring it or stating its type; " ++
    "give each target its own component of a tuple pattern, written `(name : Type)` where it " ++
    "only names the target"

/-- Whether a top-level `rintro` or `rcases` pattern states its type, as `(pattern : Type)`
or `(pattern pattern : Type)`. -/
def isTypedPattern (pattern : Syntax) : Bool :=
  (pattern.isOfKind ``Lean.Parser.Tactic.rintroPat.binder && pattern[2].getNumArgs > 0) ||
    (pattern.isOfKind ``Lean.Parser.Tactic.rintroPat.one &&
      pattern[0].isOfKind ``Lean.Parser.Tactic.rcasesPat.paren &&
      pattern[0][1][1].getNumArgs > 0) ||
    (pattern.isOfKind ``Lean.Parser.Tactic.rcasesPatMed && pattern[0].getNumArgs == 1 &&
      pattern[0][0].isOfKind ``Lean.Parser.Tactic.rcasesPat.paren &&
      pattern[0][0][1][1].getNumArgs > 0)

/-- The rule for patterns that introduce variables from the goal, as in `rintro`, `ext1`, and
Batteries' `by_contra`: each top-level pattern states its type, or `rintro`, `obtain`, or
`by_contra` gives one type after the patterns. Patterns nested in a pattern destructure the
value of the pattern around them. An `obtain` with a value destructures that value, so it needs
a type only when its pattern destructures nothing; with several values, each value's component of
the pattern is judged on its own, as `leavesTargetBare` describes. The rule applies to the node
that holds the patterns, not to the `null` node that groups them. -/
def patternMessage (stx : Syntax) : Option String :=
  let kind : SyntaxNodeKind := stx.getKind
  let patterns : Array Syntax := (nodeParts stx).filter (fun (part : Syntax) =>
    isIntroPattern part || part.isOfKind ``Lean.Parser.Tactic.rcasesPatMed)
  let nested : Bool := kind == nullKind || kind == ``Lean.Parser.Tactic.rintroPat.binder ||
    kind == ``Lean.Parser.Tactic.rcasesPatLo
  let typedAfter : Bool := (kind == ``Lean.Parser.Tactic.rintro ||
    kind == ``Lean.Parser.Tactic.obtain || kind == ``Batteries.Tactic.byContra) &&
    stx[2].getNumArgs > 0
  if kind == ``Lean.Parser.Tactic.obtain && stx[3].getNumArgs > 0 then
    let targets : Nat := stx[3][1].getSepArgs.size
    if targets > 1 then
      if typedAfter ||
          leavesTargetBare targets (casesComponents (syntaxSize stx[1][0]) stx[1][0]) then
        some (severalTargetsMessage "obtain")
      else none
    else if !typedAfter && (stx[1].getNumArgs == 0 || isBareCasesPattern stx[1][0]) then
      some ("obtain pattern that destructures nothing, without a type; write " ++
        "`obtain name : Type := ...`")
    else none
  else if nested || typedAfter || patterns.all isTypedPattern then none
  else some "pattern introduced without a type; write `(pattern : Type)`"

/-- The rule for term and `rcases` patterns that bind a name without destructuring anything: such
a pattern takes no type from what it matches, so it states one like any other binder, and a
refutable form whose pattern always matches has an alternative that never runs. Patterns that
destructure, such as `(a, b)`, `⟨a, b⟩`, or `some a`, give their names the types of the parts
they match, and `match` alternatives are not checked. Reassigning a `let mut` variable, as
`(a, b) := ...` or `name ← ...`, binds no name. `rcases` with several targets judges each
target's component of the pattern on its own, as `leavesTargetBare` describes. -/
def barePatternMessage (stx : Syntax) : Option String :=
  let kind : SyntaxNodeKind := stx.getKind
  if kind == ``Lean.Parser.Term.letDecl && stx[0].isOfKind ``Lean.Parser.Term.letPatDecl &&
      stx[0][2].getNumArgs == 0 && isBarePattern stx[0][0] then
    some ("let or have pattern that destructures nothing, without a type; write " ++
      "`let name : Type := ...` or `have name : Type := ...`")
  else if kind == ``Lean.Parser.Term.doLetArrow &&
      stx[3].isOfKind ``Lean.Parser.Term.doPatDecl && stx[3][1].getNumArgs == 0 &&
      isBarePattern stx[3][0] then
    some "do pattern that destructures nothing, without a type; write `let name : Type ← ...`"
  else if kind == ``Lean.Parser.Term.doLetElse && isBarePattern stx[3] then
    some ("let pattern that destructures nothing, without a type, whose `|` alternative never " ++
      "runs; write `let name : Type := ...`")
  else if (kind == ``Lean.Parser.Term.doIfLet && isBarePattern stx[1]) ||
      (kind == ``termIfLet && isBarePattern stx[2]) then
    some ("if let pattern that destructures nothing, without a type, whose `else` branch never " ++
      "runs; write `let name : Type := ...`")
  else if kind == ``Lean.Parser.Term.doForDecl && isBarePattern stx[1] then
    some "for loop variable without a type; write `for (name : Type) in ...`"
  else if kind == ``Lean.Parser.Tactic.rcases then
    let targets : Nat := stx[1].getSepArgs.size
    if targets > 1 &&
        leavesTargetBare targets (casesComponents (syntaxSize stx[2][1]) stx[2][1]) then
      some (severalTargetsMessage "rcases")
    else if stx[2].getNumArgs > 0 && isBareCasesPattern stx[2][1] then
      some ("rcases pattern that destructures nothing, without a type; write " ++
        "`rcases value with name : Type`")
    else none
  else none

/-- The children of a node that hold the types it writes: for its binders, definitions, patterns,
and hypotheses, for the value of a structure instance, for the goal `show` states, and for the
monad of a Std.WP triple's program. Each is the type itself, or the `null` node that holds it,
with or without its colon; the type `clear_value` writes is an equation, given as its two sides.
A `do` block's `if c` writes no type, since `c` is a condition, but `if h : c` writes `h`'s
type. -/
def typeIndices (stx : Syntax) : List Nat :=
  let kind : SyntaxNodeKind := stx.getKind
  if kind == ``Lean.Parser.Term.typeSpec || kind == ``Lean.Parser.Term.sufficesDecl ||
      kind == ``Lean.unbracketedExplicitBinders || kind == ``Lean.Parser.Tactic.rcasesPatLo ||
      kind == ``Lean.Parser.Term.show || kind == ``Lean.Parser.Tactic.show then
    [1]
  else if kind == ``Lean.Parser.Term.doIfProp then
    if stx[0].getNumArgs > 0 then [1] else []
  else if kind == ``Lean.Parser.Term.explicitBinder || kind == ``Lean.Parser.Term.implicitBinder ||
      kind == ``Lean.Parser.Term.strictImplicitBinder || kind == ``Lean.Parser.Term.instBinder ||
      kind == ``«term{_:_//_}» || kind == ``Lean.Parser.Term.doCatch ||
      kind == ``Lean.Parser.Tactic.rintroPat.binder || kind == ``Lean.Parser.Tactic.rintro ||
      kind == ``Lean.Parser.Tactic.obtain || kind == ``Batteries.Tactic.byContra ||
      kind == ``Lean.Parser.Tactic.mhave || kind == ``Lean.Parser.Tactic.mreplace ||
      kind == ``«tacticBy_cases_:_» then
    [2]
  else if kind == ``Lean.Parser.Term.typeAscription || kind == ``Lean.bracketedExplicitBinders ||
      kind == ``Lean.Parser.Tactic.Grind.haveSilent || kind == ``termDepIfThenElse ||
      kind == ``Lean.Parser.Tactic.tacDepIfThenElse || kind == ``Std.WP.tripleNotation then
    [3]
  else if kind == ``Lean.Parser.Term.structInst then [4]
  else if kind == ``Lean.Parser.Tactic.clearValueHyp then [3, 5]
  else []

/-- The children of a node that name binders or match patterns, so a `_` or `..` there binds or
matches anything instead of standing for part of a type: the names of `fun`, `∀`, `∃`, and bracketed
binders, Std.Do `⇓` binders, and `let` definitions, and the patterns of `match` alternatives,
`let`, `if let`, and `do` bindings, and `for` loops. -/
def bindingParts (stx : Syntax) : List Nat :=
  let kind : SyntaxNodeKind := stx.getKind
  if kind == ``Lean.binderIdent || kind == ``Lean.Parser.Term.basicFun ||
      kind == ``Lean.Parser.Term.letIdDecl || kind == ``Lean.Parser.Term.letPatDecl ||
      kind == ``Lean.Parser.Term.doPatDecl then
    [0]
  else if kind == ``Lean.Parser.Term.forall || kind == ``Lean.Parser.Term.matchAlt ||
      kind == ``Lean.Parser.Term.explicitBinder || kind == ``Lean.Parser.Term.implicitBinder ||
      kind == ``Lean.Parser.Term.strictImplicitBinder || kind == ``Lean.Parser.Term.doIfLet ||
      kind == ``Lean.Parser.Term.doForDecl then
    [1]
  else if kind == ``termIfLet || kind == ``Std.Do.«term_⇓_=>_» ||
      kind == ``Std.Do.«term_⇓?_=>_» then
    [2]
  else if kind == ``Lean.Parser.Term.doLetElse then [3]
  else []

/-- Whether syntax in a written type has a hole, as `_`, `?_`, or `?x`, where a term goes, or as
`..`, which fills the remaining arguments of an application, or the remaining fields of a structure
instance, with holes. A hole leaves the type, or part of it, to be inferred: as the whole type, in
parentheses, under a type ascription such as `(_ : Type)`, or inside a larger type, such as
`List _`, `id _`, or `Prod ..`. The children `bindingParts` lists are skipped, and so are the types
a nested node writes, which the rule checks where they are written. `fuel` bounds the depth it
looks; past it, the syntax counts as having a hole. -/
def hasTypeHole : Nat → Syntax → Bool
  | 0, _ => true
  | fuel + 1, stx =>
    if stx.isOfKind ``Lean.Parser.Term.hole || stx.isOfKind ``Lean.Parser.Term.syntheticHole ||
        stx.isOfKind ``Lean.Parser.Term.ellipsis ||
        (stx.isOfKind ``Lean.Parser.Term.optEllipsis && stx[0].getNumArgs > 0) then
      true
    else
      let skipped : List Nat := typeIndices stx ++ bindingParts stx
      (List.range stx.getNumArgs).any (fun (index : Nat) =>
        !skipped.contains index && hasTypeHole fuel stx[index])

/-- The rule for written types: none has a hole where a term goes, since a hole leaves the type,
or part of it, to be inferred. -/
def holeTypeMessage (stx : Syntax) : Option String :=
  if (typeIndices stx).any (fun (index : Nat) =>
      hasTypeHole (syntaxSize stx[index]) stx[index]) then
    some "a hole is not a type; write the type it stands for"
  else none

/-- Syntax whose `binderIdent`s take their types from elsewhere: names for hypotheses that
already have types (`case`, `next`, and `rename_i`, and their `conv` and `grind` forms), the
typed hypotheses of `if h : c`, `rcases h : e`, and `clear_value`, Std.WP frame patterns that
match a program's arguments, and the binders of `∃`, which `untypedBinderMessage` checks. -/
def namingKinds : List SyntaxNodeKind :=
  [``Lean.Parser.Tactic.caseArg, ``Lean.Parser.Tactic.«tacticNext_=>_»,
    ``Lean.Parser.Tactic.Conv.«convNext__=>_», ``Lean.Parser.Tactic.Grind.next,
    ``Lean.Parser.Tactic.renameI, ``Lean.Parser.Tactic.Grind.renameI, ``termDepIfThenElse,
    ``Lean.Parser.Tactic.tacDepIfThenElse, ``Lean.Parser.Tactic.elimTarget,
    ``Lean.Parser.Tactic.clearValueHyp, ``Lean.Parser.Tactic.frameAlt,
    ``Lean.unbracketedExplicitBinders, ``Lean.bracketedExplicitBinders]

/-- The rule for any other syntax that binds a `binderIdent`, such as Batteries' `∀ᵉ`: the binder
rule does not accept it. The rule applies to the node that holds the name, not
to the `null` node that groups it. Syntax that binds a plain identifier is listed in the rules
above, since an identifier that binds a name parses like one that refers to a name. -/
def boundNameMessage (stx : Syntax) : Option String :=
  if !stx.isOfKind nullKind && !namingKinds.contains stx.getKind &&
      (nodeParts stx).any (fun (part : Syntax) => part.isOfKind ``Lean.binderIdent) then
    some ("name bound by syntax that the binder rule does not accept; bind it with a form that " ++
      "states its type, such as `intro (name : Type)`")
  else none

/-- The binder rule for one syntax node: every binder states its type, which is not a hole,
syntax that cannot state one is banned, and only patterns that destructure take their names'
types from the value they match. -/
def binderMessage (stx : Syntax) : Option String :=
  untypedBinderMessage stx <|> bannedBinderMessage stx <|> patternMessage stx <|>
    barePatternMessage stx <|> holeTypeMessage stx <|> boundNameMessage stx

/-- Node kinds that only structure syntax or hold a literal, so they bind no names and write no
types. `null` and `group` nodes hold parts of the node around them, which has a kind of its
own. A `choice` node holds the parses of ambiguous syntax, and the rules see every one, since
`Syntax.topDown` visits each alternative. A hygiene node records the scope of a name the syntax
around it leaves implicit, and a literal node holds one number, string, character, scientific, or
name literal. -/
def structuralKinds : List SyntaxNodeKind :=
  [nullKind, groupKind, choiceKind, hygieneInfoKind, numLitKind, strLitKind, charLitKind,
    scientificLitKind, nameLitKind]

/-- The rule for syntax nobody has reviewed: every node's kind is structural or on
`reviewedSyntax`, so syntax whose names and types the binder rule might not see fails closed.
Atoms and identifiers are not nodes. -/
def unreviewedMessage (stx : Syntax) : Option String :=
  match stx with
  | .node _ kind _ =>
    if structuralKinds.contains kind || reviewedSyntax.contains kind then none
    else
      some (s!"syntax `{kind}` has not been reviewed for the binder rule; write it with " ++
        "reviewed syntax, or check that every name it binds and every type it writes is " ++
        "checked, then add it to `reviewedSyntax` in `Policy.lean`")
  | _ => none

/-- The finding for a keyword the file's role bans, when the syntax is one. -/
def atomMessages (role : Role) (stx : Syntax) : List String :=
  match stx with
  | .atom _ value =>
    (bannedAtomRemedy? role value).toList.map (fun (remedy : String) =>
      s!"banned keyword `{value}`; {remedy}")
  | _ => []

/-- Syntax rules for one node, given the role of the file it is in. A node whose kind has not
been reviewed is reported only when no other rule reports it or one of its own keywords, so
syntax a rule bans gets only that rule's finding. -/
def nodeMessages (role : Role) (stx : Syntax) : List String :=
  let atomRule : List String := atomMessages role stx
  let attributeRule : List String :=
    match attributeName? stx with
    | some name =>
      (bannedAttributeRemedy? name).toList.map (fun (remedy : String) =>
        s!"banned attribute `{name}`; {remedy}")
    | none => []
  let simpRule : List String :=
    if onlyRequired.contains stx.getKind && !hasOnly stx then
      ["simplifier call without `only`; list its lemmas as `simp only [...]`, which `simp?` " ++
        "prints when run in your editor"]
    else []
  let nativeRule : List String :=
    if (stx.isOfKind ``Lean.Parser.Tactic.posConfigItem ||
        stx.isOfKind ``Lean.Parser.Tactic.valConfigItem) && stx[1].getId == `native then
      ["native evaluation bypasses the kernel; use plain `decide`"]
    else []
  let binderRule : List String := (binderMessage stx).toList
  let messages : List String := atomRule ++ attributeRule ++ simpRule ++ nativeRule ++ binderRule
  let keywordReported : Bool :=
    stx.getArgs.any (fun (child : Syntax) => !(atomMessages role child).isEmpty)
  if messages.isEmpty && !keywordReported then (unreviewedMessage stx).toList else messages

/-- Findings for every node of one command. -/
def commandFindings (path : FilePath) (fileMap : FileMap) (role : Role) (command : Syntax) :
    Array Finding := Id.run do
  let mut findings : Array Finding := #[]
  for (stx : Syntax) in command.topDown do
    for (message : String) in nodeMessages role stx do
      let line : Nat := match stx.getPos? with
        | some pos => (fileMap.toPosition pos).line
        | none => 0
      findings := findings.push ⟨s!"{path}:{line}", message⟩
  pure findings

/-- Commands the source audit elaborates as it parses: they only set the scope later commands
parse in, such as a namespace whose scoped syntax a dependency defines. -/
def scopeCommands : List SyntaxNodeKind :=
  [``Lean.Parser.Command.namespace, ``Lean.Parser.Command.section, ``Lean.Parser.Command.end,
    ``Lean.Parser.Command.open]

/-- Parses every command after the header and returns its findings. A scope command that breaks
no rule is elaborated, and every other command only parsed. Each command consumes input, so the
input's length bounds the loop. -/
def parseCommands (path : FilePath) (role : Role) (fuel : Nat) :
    Elab.Frontend.FrontendM (Array Finding) := do
  let fileMap : FileMap := (← Elab.Frontend.getInputContext).fileMap
  let mut findings : Array Finding := #[]
  for (_ : Nat) in [0:fuel] do
    Elab.Frontend.updateCmdPos
    let commandState : Elab.Command.State ← Elab.Frontend.getCommandState
    let scope : Elab.Command.Scope := commandState.scopes.head!
    let context : Parser.ParserModuleContext :=
      { env := commandState.env, options := scope.opts, currNamespace := scope.currNamespace,
        openDecls := scope.openDecls }
    let (command, parserState, messages) := Parser.parseCommand
      (← Elab.Frontend.getInputContext) context (← Elab.Frontend.getParserState)
      commandState.messages
    Elab.Frontend.setParserState parserState
    Elab.Frontend.setMessages messages
    let commandRules : Array Finding := commandFindings path fileMap role command
    findings := findings ++ commandRules
    if scopeCommands.contains command.getKind && commandRules.isEmpty then
      Elab.Frontend.elabCommandAtFrontend command
      -- Only parse errors are findings; an `open` of an owned namespace fails to elaborate.
      Elab.Frontend.setMessages messages
    if Parser.isTerminalCommand command then
      break
  pure findings

/-- A file's header, parsed, and the imports from outside the project it parses with. -/
structure ParsedHeader where
  /-- The file's text and name. -/
  inputCtx : Parser.InputContext
  /-- The header syntax. -/
  header : Elab.HeaderSyntax
  /-- The parser state after the header. -/
  parserState : Parser.ModuleParserState
  /-- Messages from parsing the header. -/
  messages : MessageLog
  /-- The header's imports from outside the project, and whether the file is a module. Owned
  modules may not be built yet, and they cannot define syntax. -/
  key : Array Import × Bool

/-- Parses one file's header. -/
def parseFileHeader (path : FilePath) (text : String) : IO ParsedHeader := do
  let inputCtx : Parser.InputContext := Parser.mkInputContext text path.toString
  let (header, parserState, messages) ← Parser.parseHeader inputCtx
  let imports : Array Import := (Elab.HeaderSyntax.imports header).filter
    (fun (imported : Import) => (roleOf imported.module).isNone)
  pure ⟨inputCtx, header, parserState, messages, (imports, Elab.HeaderSyntax.isModule header)⟩

/-- Syntax findings for one file, parsed after its header in `env`, which holds the syntax of
its imports, or in an empty environment with a finding when those failed to import. -/
def syntaxFindings (path : FilePath) (role : Role) (parsed : ParsedHeader)
    (env : Except String Environment) : IO (Array Finding) := do
  let mut findings : Array Finding := commandFindings path parsed.inputCtx.fileMap role
    parsed.header.raw
  let base : Environment ← match env with
    | .ok imported => pure (imported.setMainModule (moduleOf path))
    | .error message =>
      findings := findings.push ⟨s!"{path}", s!"imports fail to load: {message}; build the " ++
        "dependency modules first with `scripts/check.sh build`"⟩
      mkEmptyEnvironment
  let state : Elab.Frontend.State :=
    { commandState := Elab.Command.mkState base parsed.messages {},
      parserState := parsed.parserState, cmdPos := parsed.parserState.pos }
  let fuel : Nat := parsed.inputCtx.inputString.length + 1
  let (commandRules, final) ←
    ((parseCommands path role fuel).run { inputCtx := parsed.inputCtx }).run state
  for (message : Message) in final.commandState.messages.toList do
    if message.severity == .error then
      findings := findings.push ⟨s!"{path}:{message.pos.line}", s!"does not parse: " ++
        s!"{(← message.data.toString).trimAscii}; owned code may use only syntax that Lean " ++
        "and the project's dependencies define"⟩
  pure (findings ++ commandRules)

/-- Syntax findings for the given files, each with its role, parsed without running any of
them. Imports outside the project are loaded once per distinct set for their syntax;
`allowInitializers` must re-enable their initializers, since each import consumes it. -/
def syntaxAudit (allowInitializers : BaseIO Unit) (files : Array (FilePath × Role)) :
    IO (Array Finding) := do
  let mut environments : List ((Array Import × Bool) × Except String Environment) := []
  let mut findings : Array Finding := #[]
  for (path, role) in files do
    let parsed : ParsedHeader ← parseFileHeader path (← IO.FS.readFile path)
    let env : Except String Environment ← match environments.lookup parsed.key with
      | some env => pure env
      | none =>
        allowInitializers
        let level : OLeanLevel := if parsed.key.2 then .exported else .private
        try
          pure (.ok (← importModules parsed.key.1 {} (trustLevel := 1024) (loadExts := true)
            (level := level)))
        catch error : IO.Error => pure (.error (toString error))
    environments := (parsed.key, env) :: environments
    findings := findings ++ (← syntaxFindings path role parsed env)
  pure findings

/-- Formatting findings for every owned file: the text rules alone. -/
def formatAudit : IO (Array Finding) := do
  let mut findings : Array Finding := #[]
  for (path : FilePath) in ← sourceFiles do
    findings := findings ++ textFindings path (← IO.FS.readFile path)
  pure findings

/-- Source findings for every owned file: ownership and syntax rules. -/
def sourceAudit (allowInitializers : BaseIO Unit) : IO (Array Finding) := do
  let mut findings : Array Finding := #[]
  let mut files : Array (FilePath × Role) := #[]
  if ← FilePath.pathExists "lakefile.lean" then
    findings := findings.push ⟨"lakefile.lean", "use lakefile.toml; it cannot run code"⟩
  for (path : FilePath) in ← sourceFiles do
    match roleOf (moduleOf path) with
    | none =>
      findings := findings.push ⟨s!"{path}",
        "not part of an owned module root; move it under one or delete it"⟩
    | some role => files := files.push (path, role)
  pure (findings ++ (← syntaxAudit allowInitializers files))

/-- The modules owned files import from the project's dependencies, which the source audit
loads for their syntax and so must be built first. Toolchain modules are always built. -/
def dependencyImports : IO (Array Name) := do
  let toolchain : FilePath := (← findSysroot) / "lib" / "lean"
  let mut modules : Array Name := #[]
  for (path : FilePath) in ← sourceFiles do
    if (roleOf (moduleOf path)).isSome then
      for (imported : Import) in (← parseFileHeader path (← IO.FS.readFile path)).key.1 do
        if !modules.contains imported.module then
          let inToolchain : Bool ←
            try pure (toolchain.components.isPrefixOf (← findOLean imported.module).components)
            catch _ : IO.Error => pure false
          if !inToolchain then
            modules := modules.push imported.module
  pure modules

end ProjectNameAudit
