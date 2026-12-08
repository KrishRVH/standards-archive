package audit;

import com.google.errorprone.annotations.Var;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Objects;
import java.util.Optional;
import java.util.Set;
import java.util.TreeSet;
import org.jspecify.annotations.NullMarked;
import org.jspecify.annotations.Nullable;
import tla2sany.semantic.ASTConstants;
import tla2sany.semantic.AssumeNode;
import tla2sany.semantic.ExprNode;
import tla2sany.semantic.ExprOrOpArgNode;
import tla2sany.semantic.FormalParamNode;
import tla2sany.semantic.InstanceNode;
import tla2sany.semantic.LeafProofNode;
import tla2sany.semantic.LevelConstants;
import tla2sany.semantic.LevelNode;
import tla2sany.semantic.ModuleNode;
import tla2sany.semantic.NonLeafProofNode;
import tla2sany.semantic.OpApplNode;
import tla2sany.semantic.OpArgNode;
import tla2sany.semantic.OpDeclNode;
import tla2sany.semantic.OpDefNode;
import tla2sany.semantic.ProofNode;
import tla2sany.semantic.SemanticNode;
import tla2sany.semantic.SymbolNode;
import tla2sany.semantic.TheoremNode;
import tla2sany.semantic.ThmOrAssumpDefNode;
import tla2sany.semantic.UseOrHideNode;

/// The rules each owned module must pass on its own, by its role.
@NullMarked
final class Rules {
  /// TLAPS pragmas a proof may name. Each selects a backend or a rewriting that the TLAPS manual
  /// documents. The solver-specific SMT pragmas are left out so that the gate's `--solver` choice
  /// re-proves every SMT step with a second solver, and so are the Zenon and Isabelle pragmas, so
  /// that Z3 and cvc5 each prove every step that does not cite PTL.
  static final Set<String> PRAGMAS =
      Set.of(
          "SMT",
          "SMTT",
          "PTL",
          "ExpandENABLED",
          "ExpandCdot",
          "AutoUSE",
          "Lambdify",
          "ENABLEDaxioms",
          "ENABLEDrewrites",
          "ENABLEDrules",
          "LevelComparison");

  /// Proof steps that take no proof of their own.
  private static final Set<String> PROOFLESS_STEPS = Set.of("$Take", "$Witness", "$Have");

  /// The project.
  private final Project project;

  /// What the rules learn, for the rules that compare modules.
  private final Facts facts;

  /// Creates the module rules for a project.
  ///
  /// @param project the project
  /// @param facts where to record findings and facts
  Rules(Project project, Facts facts) {
    this.project = project;
    this.facts = facts;
  }

  /// Checks one owned module.
  ///
  /// @param name the module's name
  /// @param parsed the module's parse
  void module(String name, Sany.Parsed parsed) {
    Role role =
        Objects.requireNonNull(project.modules().get(name), () -> name + " is not an owned module");
    ModuleNode root = parsed.root();
    for (ModuleNode inner : root.getInnerModules()) {
      facts.add(where(inner), "nested module " + Trees.name(inner) + "; move it to its own file");
    }
    loads(name, role, parsed.loaded());
    for (OpDeclNode declaration : Trees.constants(root)) {
      declaration(role, declaration, "constant");
    }
    for (OpDeclNode declaration : Trees.variables(root)) {
      declaration(role, declaration, "variable");
    }
    for (OpDefNode definition : Trees.definitions(root)) {
      definition(name, role, definition);
    }
    for (InstanceNode instance : Trees.instances(root)) {
      instance(name, role, instance);
    }
    for (AssumeNode assumption : Trees.assumptions(root)) {
      assumption(name, role, assumption);
    }
    for (TheoremNode theorem : Trees.theorems(root)) {
      theorem(role, theorem);
    }
    switch (role) {
      case SPECIFICATION -> shape(root);
      case SYSTEM -> {
        shape(root);
        refinement(root);
      }
      case PROOFS -> citations(root, /* owned= */ true);
      case MODEL -> extendee(name, root);
    }
    references(root);
  }

  /// Checks the modules a module loads against its role and the library lists.
  ///
  /// @param name the module's name
  /// @param role the module's role
  /// @param loaded every module its parse loaded
  private void loads(String name, Role role, List<ModuleNode> loaded) {
    String where = project.relative(project.moduleFile(name));
    for (ModuleNode module : loaded) {
      String other = Trees.name(module);
      Role otherRole = project.modules().get(other);
      if (other.equals(name)) {
        continue;
      }
      if (otherRole != null) {
        if (!mayLoad(role, otherRole)) {
          facts.add(
              where,
              "a "
                  + role
                  + " module may not load "
                  + other
                  + ", a "
                  + otherRole
                  + " module; specifications load only specifications, systems load no"
                  + " proofs or models, and proofs load no models");
        }
      } else if (project.libraries().standard().contains(other)) {
        facts.librariesLoaded.add(other);
      } else if (project.libraries().proof().contains(other)) {
        facts.librariesLoaded.add(other);
        if (role != Role.PROOFS) {
          facts.add(where, "only proof modules may load the TLAPS library module " + other);
        }
      } else {
        facts.add(
            where,
            "loads library module "
                + other
                + ", which Policy.LIBRARY_MODULES does not list; list it or stop loading it");
      }
    }
  }

  /// Whether a module of one role may load a module of another.
  ///
  /// @param role the loading module's role
  /// @param other the loaded module's role
  /// @return whether the load is allowed
  static boolean mayLoad(Role role, Role other) {
    return switch (role) {
      case SPECIFICATION -> other == Role.SPECIFICATION;
      case SYSTEM -> other == Role.SPECIFICATION || other == Role.SYSTEM;
      case PROOFS -> other != Role.MODEL;
      case MODEL -> other != Role.PROOFS;
    };
  }

  /// Checks one constant or variable declaration.
  ///
  /// @param role the declaring module's role
  /// @param declaration the declaration
  /// @param kind "constant" or "variable"
  private void declaration(Role role, OpDeclNode declaration, String kind) {
    String where = where(declaration);
    String label = kind + " " + Trees.name(declaration);
    if (role == Role.PROOFS || role == Role.MODEL) {
      facts.add(
          where,
          label
              + " is declared in a "
              + role
              + " module; declare it in the specification or system module it belongs to");
      return;
    }
    if (declaration.getArity() > 0) {
      facts.add(
          where,
          label + " is an operator; TLC needs an override for it and Apalache cannot type it");
    }
    documented(where, declaration, label, /* typed= */ true);
  }

  /// Checks one definition a module writes.
  ///
  /// @param module the module's name
  /// @param role the module's role
  /// @param definition the operator
  private void definition(String module, Role role, OpDefNode definition) {
    String label = "definition " + Trees.name(definition);
    documented(where(definition), definition, label, role != Role.PROOFS);
    if (definition.getInRecursive()) {
      recursive(definition);
    }
    for (SemanticNode node : Trees.nodes(definition.getBody())) {
      if (node instanceof OpDefNode inner && inner.getInRecursive()) {
        recursive(inner);
      }
      if (role != Role.PROOFS) {
        banned(module + "!" + Trees.name(definition), node);
      }
    }
  }

  /// Reports a RECURSIVE operator.
  ///
  /// @param definition the operator
  private void recursive(OpDefNode definition) {
    facts.add(
        where(definition),
        "RECURSIVE operator "
            + Trees.name(definition)
            + "; SANY does not check that the recursion ends, and TLAPS cannot reason about it;"
            + " write the definition without recursion");
  }

  /// Checks one node of a model-checked definition for constructs that TLC and Apalache cannot
  /// check faithfully.
  ///
  /// @param id the definition, as "Module!Definition"
  /// @param node a node of its body
  private void banned(String id, SemanticNode node) {
    String where = where(node);
    switch (Trees.operator(node)) {
      case "$UnboundedChoose", "$BoundedChoose" -> {
        facts.chooseUsers.add(id);
        if (!project.chooseExceptions().contains(id)) {
          facts.add(
              where,
              "CHOOSE; TLC checks only the value it happens to choose, so a model can pass for"
                  + " a reason the specification does not give; rewrite it, or add "
                  + id
                  + " to Policy.CHOOSE_EXCEPTIONS with the reason");
        }
      }
      case "$UnboundedExists", "$UnboundedForall" ->
          facts.add(where, "unbounded quantifier; TLC and Apalache cannot enumerate it; bound it");
      case "$TemporalExists", "$TemporalForall" ->
          facts.add(where, "temporal quantifier; TLC and Apalache cannot check it");
      case "$RecursiveFcnSpec" ->
          facts.add(
              where,
              "recursive function; nothing checks that the recursion is well founded; write it"
                  + " without recursion");
      default -> {}
    }
  }

  /// Checks one top-level instance, and its substitutions outside proof modules.
  ///
  /// @param module the module's name
  /// @param role the module's role
  /// @param instance the instance
  private void instance(String module, Role role, InstanceNode instance) {
    String where = where(instance);
    if (instance.getName() == null) {
      facts.add(
          where,
          "unnamed INSTANCE; name it, as in Contract == INSTANCE "
              + Trees.name(instance.getModule()));
      return;
    }
    documented(where, instance, "instance " + instance.getName(), /* typed= */ false);
    if (role != Role.PROOFS) {
      for (SemanticNode node : Trees.nodes(instance)) {
        banned(module + "!" + instance.getName(), node);
      }
    }
  }

  /// Checks one assumption.
  ///
  /// @param module the module's name
  /// @param role the module's role
  /// @param assumption the assumption
  private void assumption(String module, Role role, AssumeNode assumption) {
    String where = where(assumption);
    for (SemanticNode node : Trees.nodes(assumption.getAssume())) {
      banned(module + "!" + Trees.name(Optional.ofNullable(assumption.getDef())), node);
    }
    if (role != Role.SPECIFICATION && role != Role.SYSTEM) {
      facts.add(
          where,
          "ASSUME in a "
              + role
              + " module; TLC checks assumptions only in model-checked modules, so move it to"
              + " the specification or system module");
    }
    if (assumption.getIsAxiom()) {
      facts.add(where, "AXIOM; write ASSUME, which TLC checks against every model's constants");
    }
    if (assumption.getDef() == null) {
      facts.add(where, "unnamed ASSUME; name it so proofs can cite it");
    }
    documented(where, assumption, "assumption", /* typed= */ false);
  }

  /// Checks one theorem and its proof, and records what it claims.
  ///
  /// @param role the module's role
  /// @param theorem the theorem
  private void theorem(Role role, TheoremNode theorem) {
    String where = where(theorem);
    if (role != Role.PROOFS) {
      facts.add(
          where,
          "theorem in a " + role + " module; move it to a proof module, where TLAPS checks it");
      return;
    }
    if (theorem.getDef() == null) {
      facts.add(where, "unnamed theorem; name it, as in THEOREM TypeCorrect == ...");
    }
    documented(where, theorem, "theorem", /* typed= */ false);
    proof(theorem.getProof(), where);
    claim(theorem, where);
  }

  /// Checks that a proof proves every step.
  ///
  /// @param proof the proof, or null for none
  /// @param where the location of the claim it proves
  void proof(@Nullable ProofNode proof, String where) {
    if (proof == null) {
      facts.add(where, "no proof; TLAPS would assume the claim; prove it");
    } else if (proof instanceof LeafProofNode leaf) {
      if (leaf.getOmitted()) {
        facts.add(where(leaf), "PROOF OMITTED; TLAPS would assume the claim; prove it");
      }
    } else if (proof instanceof NonLeafProofNode steps) {
      for (LevelNode step : steps.getSteps()) {
        if (step instanceof TheoremNode assertion
            && !PROOFLESS_STEPS.contains(Trees.operator(assertion.getTheorem()))) {
          proof(assertion.getProof(), where(assertion));
        }
      }
    }
  }

  /// Records a theorem of the form `Spec => []F` or `Spec => F`, where `Spec` is the behavior
  /// specification of a specification or system module. A copy that an INSTANCE makes does not
  /// count: its substitutions can fix the constants or replace the variables, so a theorem about it
  /// says nothing about the module's own `Spec`.
  ///
  /// @param theorem the theorem
  /// @param where its location
  private void claim(TheoremNode theorem, String where) {
    LevelNode statement = theorem.getTheorem();
    List<SemanticNode> sides = Trees.operands(statement);
    if (!Trees.operator(statement).equals("=>") || sides.size() != 2) {
      return;
    }
    Optional<QualifiedName> spec =
        Trees.reference(sides.get(0)).filter(Trees::direct).map(Trees::qualifiedName);
    if (spec.isEmpty() || !spec.get().name().equals("Spec") || !checkable(spec.get().module())) {
      return;
    }
    SemanticNode right = sides.get(1);
    boolean always = Trees.operator(right).equals("[]");
    SemanticNode formula = always ? Trees.operands(right).get(0) : right;
    Trees.reference(formula)
        .filter(Trees::direct)
        .ifPresent(definition ->
            facts.claims.put(
                new Facts.Claim(spec.get(), Trees.qualifiedName(definition), always), where));
  }

  /// Whether a module is a specification or system module, which a model module may extend.
  ///
  /// @param module a module's name
  /// @return whether a passing model may check the module
  private boolean checkable(String module) {
    Role role = project.modules().get(module);
    return role == Role.SPECIFICATION || role == Role.SYSTEM;
  }

  /// Records the library theorems a proof module cites, and checks its pragmas when it is owned.
  ///
  /// @param root the proof module, or a library companion
  /// @param owned whether the project owns the module
  void citations(ModuleNode root, boolean owned) {
    String self = Trees.name(root);
    List<SemanticNode> tops = new ArrayList<>();
    tops.addAll(Trees.theorems(root));
    tops.addAll(Trees.definitions(root));
    tops.addAll(Trees.uses(root));
    for (SemanticNode top : tops) {
      for (SemanticNode node : Trees.nodes(top)) {
        if (node instanceof OpApplNode apply) {
          cited(apply.getOperator(), where(node), self, owned);
        }
        if (node instanceof LeafProofNode leaf) {
          for (SymbolNode symbol : leaf.getDefs()) {
            cited(symbol, where(node), self, owned);
          }
        }
        if (node instanceof UseOrHideNode use && use.defs != null) {
          for (SymbolNode symbol : use.defs) {
            cited(symbol, where(node), self, owned);
          }
        }
      }
    }
  }

  /// Checks one symbol a proof names: a TLAPS pragma in an owned module must be on the allowlist,
  /// and a library theorem must have a companion module that proves it.
  ///
  /// @param symbol the symbol
  /// @param where where the proof names it
  /// @param self the module whose proof names it
  /// @param owned whether the project owns that module
  private void cited(SymbolNode symbol, String where, String self, boolean owned) {
    String origin = symbol.getLocation().source();
    if (symbol instanceof OpDefNode && Objects.equals(origin, "TLAPS")) {
      if (owned && !PRAGMAS.contains(Trees.name(symbol))) {
        facts.add(
            where,
            "TLAPS pragma "
                + Trees.name(symbol)
                + " is not allowed; use one of "
                + new TreeSet<>(PRAGMAS));
      }
    } else if (symbol instanceof ThmOrAssumpDefNode
        && !project.modules().containsKey(origin)
        && !Objects.equals(origin, self)) {
      if (Files.isRegularFile(companion(origin))) {
        facts.citedLibraries.add(origin);
      } else {
        facts.add(
            where,
            "cites theorem "
                + Trees.name(symbol)
                + " of "
                + origin
                + ", which has no "
                + origin
                + "_proofs.tla to re-prove it; prove the fact in a proof module instead");
      }
    }
  }

  /// The TLAPS library module that proves the theorems a library module states.
  ///
  /// @param library a library module's name
  /// @return its `_proofs` companion in the TLAPS library
  Path companion(String library) {
    return project.tlapsLibrary().resolve(library + "_proofs.tla");
  }

  /// Checks the shape of a behavior specification: `vars` lists every variable once, and `Spec ==
  /// Init /\ [][Next]_vars` conjoined only with fairness of the named actions that `Next` is a
  /// disjunction of, which keeps the specification machine closed.
  ///
  /// @param root a specification or system module
  private void shape(ModuleNode root) {
    String where = project.relative(project.moduleFile(Trees.name(root)));
    Optional<OpDefNode> init = part(root, "Init", where);
    Optional<OpDefNode> next = part(root, "Next", where);
    Optional<OpDefNode> vars = part(root, "vars", where);
    Optional<OpDefNode> spec = part(root, "Spec", where);
    if (init.isPresent() && next.isPresent() && vars.isPresent() && spec.isPresent()) {
      definitions(root, init.get(), next.get(), vars.get(), spec.get());
    }
  }

  /// Finds one of the definitions every specification and system writes.
  ///
  /// @param root the module
  /// @param name the definition's name
  /// @param where the module's location
  /// @return the definition, or empty after a finding when the module does not write it
  private Optional<OpDefNode> part(ModuleNode root, String name, String where) {
    Optional<OpDefNode> definition =
        Trees.definitions(root).stream()
            .filter(candidate -> Trees.name(candidate).equals(name))
            .findFirst();
    if (definition.isEmpty()) {
      facts.add(where, "defines no " + name + "; write Init, Next, vars, and Spec");
    }
    return definition;
  }

  /// Checks the shape of a module's Init, Next, vars, and Spec.
  ///
  /// @param root the module
  /// @param init the Init definition
  /// @param next the Next definition
  /// @param vars the vars definition
  /// @param spec the Spec definition
  private void definitions(
      ModuleNode root, OpDefNode init, OpDefNode next, OpDefNode vars, OpDefNode spec) {
    variables(root, vars);
    for (OpDefNode part : List.of(init, next, vars)) {
      if (part.getArity() != 0) {
        facts.add(where(part), Trees.name(part) + " takes no arguments");
      }
    }
    if (init.getBody().getLevel() > LevelConstants.VariableLevel) {
      facts.add(where(init), "Init must be a state predicate");
    }
    if (next.getBody().getLevel() > LevelConstants.ActionLevel) {
      facts.add(where(next), "Next must be an action");
    }
    for (SemanticNode disjunct : Trees.disjuncts(next.getBody())) {
      if (Trees.applied(disjunct).isEmpty()) {
        facts.add(
            where(disjunct),
            "Next must be a disjunction of named actions, so coverage and fairness can name"
                + " them; define this disjunct as an action");
      }
    }
    Set<Step> steps = new HashSet<>();
    steps.add(new Step(next, List.of()));
    steps(next.getBody(), List.of(), List.of(), steps);
    spec(init, next, vars, spec, steps);
  }

  /// A step that `Next` takes: a named action, applied to the variables of the bounded existential
  /// quantifiers around it in order, and the constant or definition of constant level that each
  /// variable ranges over. Symbols compare as nodes, so the copies that two instances make of one
  /// definition stay apart.
  ///
  /// @param action the action
  /// @param domains what each argument ranges over
  private record Step(SymbolNode action, List<SymbolNode> domains) {
    /// Copies the domains, so the record cannot change once it is made.
    ///
    /// @param action the action
    /// @param domains what each argument ranges over
    Step(SymbolNode action, List<SymbolNode> domains) {
      this.action = action;
      this.domains = List.copyOf(domains);
    }
  }

  /// Adds the steps that a part of `Next` takes.
  ///
  /// @param node `Next`'s body, or a part of it
  /// @param bound the variables of the existential quantifiers around the part
  /// @param domains what each variable ranges over, when that is a constant or a definition
  /// @param steps where to add the steps
  private static void steps(
      SemanticNode node,
      List<FormalParamNode> bound,
      List<Optional<SymbolNode>> domains,
      Set<Step> steps) {
    String operator = Trees.operator(node);
    if (operator.equals("\\lor") || operator.equals("$DisjList")) {
      for (SemanticNode operand : Trees.operands(node)) {
        steps(operand, bound, domains, steps);
      }
    } else if (operator.equals("$BoundedExists") && node instanceof OpApplNode quantifier) {
      List<FormalParamNode> inner = new ArrayList<>(bound);
      List<Optional<SymbolNode>> over = new ArrayList<>(domains);
      quantified(quantifier, inner, over);
      steps(quantifier.getArgs()[0], inner, over, steps);
    } else {
      step(node, bound, domains).ifPresent(steps::add);
    }
  }

  /// Adds the variables that a bounded quantifier binds, and what each ranges over when that is a
  /// constant, or a definition of constant level.
  ///
  /// @param quantifier the quantifier
  /// @param bound where to add the variables
  /// @param domains where to add what each ranges over
  private static void quantified(
      OpApplNode quantifier, List<FormalParamNode> bound, List<Optional<SymbolNode>> domains) {
    FormalParamNode[][] lists = quantifier.getBdedQuantSymbolLists();
    ExprNode[] ranges = quantifier.getBdedQuantBounds();
    boolean[] tuples = quantifier.isBdedQuantATuple();
    for (int index = 0; index < lists.length; index++) {
      Optional<SymbolNode> domain =
          tuples[index] || ranges[index].getLevel() != LevelConstants.ConstantLevel
              ? Optional.empty()
              : Trees.symbol(ranges[index]);
      for (FormalParamNode variable : lists[index]) {
        bound.add(variable);
        domains.add(domain);
      }
    }
  }

  /// The step a node takes when it applies a named action to exactly the given variables, in order,
  /// and each variable ranges over a constant or a definition of constant level.
  ///
  /// @param node a node
  /// @param bound the variables
  /// @param domains what each variable ranges over, when that is a constant or a definition
  /// @return the step, if the node takes one
  private static Optional<Step> step(
      SemanticNode node, List<FormalParamNode> bound, List<Optional<SymbolNode>> domains) {
    Optional<OpDefNode> action = Trees.applied(node);
    if (action.isEmpty()
        || !(node instanceof OpApplNode apply)
        || apply.getArgs().length != bound.size()
        || domains.stream().anyMatch(Optional::isEmpty)) {
      return Optional.empty();
    }
    ExprOrOpArgNode[] arguments = apply.getArgs();
    for (int index = 0; index < arguments.length; index++) {
      if (!(arguments[index] instanceof OpApplNode argument
          && argument.getArgs().length == 0
          && argument.getOperator().equals(bound.get(index)))) {
        return Optional.empty();
      }
    }
    return Optional.of(
        new Step(action.get(), domains.stream().map(domain -> domain.orElseThrow()).toList()));
  }

  /// Whether a formula is only fairness of steps that `Next` takes. Conjunctions, bounded universal
  /// quantifiers, and definitions without arguments may group the fairness conditions.
  ///
  /// @param node the formula
  /// @param bound the variables of the universal quantifiers around it
  /// @param domains what each variable ranges over, when that is a constant or a definition
  /// @param vars the qualified name of `vars`
  /// @param steps the steps `Next` takes
  /// @return whether every fair action is a step of `Next`
  private static boolean fair(
      SemanticNode node,
      List<FormalParamNode> bound,
      List<Optional<SymbolNode>> domains,
      QualifiedName vars,
      Set<Step> steps) {
    String operator = Trees.operator(node);
    if (operator.equals("\\land") || operator.equals("$ConjList")) {
      return Trees.operands(node).stream()
          .allMatch(operand -> fair(operand, bound, domains, vars, steps));
    }
    if (operator.equals("$BoundedForall") && node instanceof OpApplNode quantifier) {
      List<FormalParamNode> inner = new ArrayList<>(bound);
      List<Optional<SymbolNode>> over = new ArrayList<>(domains);
      quantified(quantifier, inner, over);
      return fair(quantifier.getArgs()[0], inner, over, vars, steps);
    }
    Optional<OpDefNode> named = Trees.reference(node).filter(Trees::direct);
    if (named.isPresent()) {
      return fair(named.get().getBody(), bound, domains, vars, steps);
    }
    List<SemanticNode> operands = Trees.operands(node);
    return (operator.equals("$WF") || operator.equals("$SF"))
        && Trees.refersTo(operands.get(0), vars)
        && step(operands.get(1), bound, domains).map(steps::contains).orElse(false);
  }

  /// Checks that `vars` is a tuple of every variable in scope, each once.
  ///
  /// @param root the module
  /// @param vars the `vars` definition
  private void variables(ModuleNode root, OpDefNode vars) {
    List<String> listed = new ArrayList<>();
    @Var boolean tuple = Trees.operator(vars.getBody()).equals("$Tuple");
    for (SemanticNode element : Trees.operands(vars.getBody())) {
      if (element instanceof OpApplNode apply
          && apply.getOperator() instanceof OpDeclNode declaration
          && declaration.getKind() == ASTConstants.VariableDeclKind) {
        listed.add(Trees.name(declaration));
      } else {
        tuple = false;
      }
    }
    List<String> declared =
        List.of(root.getVariableDecls()).stream().map(Trees::name).sorted().toList();
    if (!tuple || !listed.stream().sorted().toList().equals(declared)) {
      facts.add(
          where(vars),
          "vars must be a tuple of every variable, each once: << "
              + String.join(", ", declared)
              + " >>");
    }
  }

  /// Checks that `Spec` is `Init /\ [][Next]_vars` conjoined with fairness of steps of `Next`.
  ///
  /// @param init the Init definition
  /// @param next the Next definition
  /// @param tuple the vars definition
  /// @param spec the Spec definition
  /// @param steps the steps Next takes
  private void spec(
      OpDefNode init, OpDefNode next, OpDefNode tuple, OpDefNode spec, Set<Step> steps) {
    QualifiedName vars = Trees.qualifiedName(tuple);
    List<SemanticNode> conjuncts = Trees.conjuncts(spec.getBody());
    boolean safety =
        conjuncts.size() >= 2
            && Trees.refersTo(conjuncts.get(0), Trees.qualifiedName(init))
            && Trees.operator(conjuncts.get(1)).equals("[]")
            && Trees.operator(Trees.operands(conjuncts.get(1)).get(0)).equals("$SquareAct")
            && Trees.refersTo(
                Trees.operands(Trees.operands(conjuncts.get(1)).get(0)).get(0),
                Trees.qualifiedName(next))
            && Trees.refersTo(Trees.operands(Trees.operands(conjuncts.get(1)).get(0)).get(1), vars);
    if (!safety) {
      facts.add(where(spec), "Spec must begin Init /\\ [][Next]_vars");
      return;
    }
    for (SemanticNode conjunct : conjuncts.subList(2, conjuncts.size())) {
      if (!fair(conjunct, List.of(), List.of(), vars, steps)) {
        facts.add(
            where(conjunct),
            "after Init /\\ [][Next]_vars, Spec may conjoin only WF_vars(A) or SF_vars(A) for"
                + " Next or an action A that Next takes, quantified as Next quantifies it:"
                + " \\A x \\in S : WF_vars(A(x)) when Next has the disjunct \\E x \\in S : A(x),"
                + " with S a constant or a definition of constant level, grouped only by"
                + " conjunctions, such quantifiers, and definitions without arguments; then every"
                + " fair action is a step of Next, so fairness cannot constrain safety");
      }
    }
  }

  /// Checks that a system module defines `Refinement` as the `Spec` of an instance of a
  /// specification module.
  ///
  /// @param root a system module
  private void refinement(ModuleNode root) {
    Optional<OpDefNode> refinement =
        Trees.definitions(root).stream()
            .filter(definition -> Trees.name(definition).equals("Refinement"))
            .findFirst();
    if (refinement.isEmpty()) {
      facts.add(
          project.relative(project.moduleFile(Trees.name(root))),
          "a system module defines Refinement == Contract!Spec over an INSTANCE of the"
              + " specification module it refines");
      return;
    }
    Optional<QualifiedName> target =
        Trees.reference(refinement.get().getBody())
            .filter(definition -> Trees.name(definition).contains("!"))
            .map(Trees::qualifiedName)
            .filter(spec ->
                spec.name().equals("Spec")
                    && project.modules().get(spec.module()) == Role.SPECIFICATION);
    if (target.isEmpty()) {
      facts.add(
          where(refinement.get()),
          "Refinement must be the Spec of an INSTANCE of a specification module, as in"
              + " Refinement == Contract!Spec");
    } else {
      facts.refined.add(target.get().module());
    }
  }

  /// Checks that a model module extends exactly one specification or system module.
  ///
  /// @param name the model module's name
  /// @param root the model module
  private void extendee(String name, ModuleNode root) {
    List<String> owned =
        root.getExtendedModuleSet(false).stream()
            .map(Trees::name)
            .filter(this::checkable)
            .sorted()
            .toList();
    if (owned.size() != 1) {
      facts.add(
          project.relative(project.moduleFile(name)),
          "a model module extends exactly one specification or system module, not " + owned);
    } else {
      facts.modelOf.put(name, owned.get(0));
    }
  }

  /// Records every definition and declaration that a module's own text refers to.
  ///
  /// @param root the module
  private void references(ModuleNode root) {
    List<SemanticNode> tops = new ArrayList<>();
    tops.addAll(Trees.assumptions(root));
    tops.addAll(Trees.theorems(root));
    tops.addAll(Trees.instances(root));
    tops.addAll(Trees.uses(root));
    for (SemanticNode top : tops) {
      references(top, Optional.empty());
    }
    for (OpDefNode definition : Trees.definitions(root)) {
      references(definition.getBody(), Optional.of(Trees.qualifiedName(definition)));
    }
  }

  /// Records every definition and declaration a subtree refers to.
  ///
  /// @param top the subtree
  /// @param self the definition whose body the subtree is, which does not count as using itself
  private void references(SemanticNode top, Optional<QualifiedName> self) {
    for (SemanticNode node : Trees.nodes(top)) {
      SymbolNode operator;
      if (node instanceof OpApplNode apply) {
        operator = apply.getOperator();
      } else if (node instanceof OpArgNode argument) {
        operator = argument.getOp();
      } else {
        continue;
      }
      if (operator instanceof OpDefNode definition
          && definition.getKind() == ASTConstants.UserDefinedOpKind) {
        QualifiedName used = Trees.qualifiedName(definition);
        if (!self.equals(Optional.of(used))) {
          facts.uses.add(used);
        }
        String name = Trees.name(definition);
        if (name.contains("!")) {
          facts.instanceUses.add(
              new QualifiedName(
                  definition.getLocation().source(), name.substring(0, name.indexOf('!'))));
        }
      } else if (operator instanceof OpDeclNode declaration) {
        facts.uses.add(Trees.qualifiedName(declaration));
      }
    }
  }

  /// Checks that a node has a doc comment, and an Apalache type annotation when required.
  ///
  /// @param where the node's location
  /// @param node the declaration, definition, instance, assumption, or theorem
  /// @param label what the node is, for findings
  /// @param typed whether the node needs a type annotation
  private void documented(String where, SemanticNode node, String label, boolean typed) {
    @Var boolean doc = false;
    @Var boolean type = false;
    for (String comment : node.getPreComments()) {
      if (comment.contains("@type:")) {
        type = true;
      } else if (!comment.replaceAll("[\\\\*()\\s]", "").isEmpty()) {
        doc = true;
      }
    }
    if (!doc) {
      facts.add(where, label + " has no doc comment; write one on the line above it");
    }
    if (typed && !type) {
      facts.add(where, label + " has no Apalache type annotation; write \\* @type: ...; above it");
    }
  }

  /// A finding location for a node.
  ///
  /// @param node a node
  /// @return its file and line when an owned module holds it, or its module's name and line
  String where(SemanticNode node) {
    return Sany.location(project, node.getLocation(), node.getLocation().source());
  }
}
