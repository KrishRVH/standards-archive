package audit;

import com.google.errorprone.annotations.Var;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.TreeSet;
import org.jspecify.annotations.NullMarked;
import tla2sany.semantic.InstanceNode;
import tla2sany.semantic.ModuleNode;
import tla2sany.semantic.OpDeclNode;
import tla2sany.semantic.OpDefNode;

/// The rules that compare modules, configurations, and the policy: every model checks what a
/// theorem proves, every theorem's claim is model-checked, every checked property has a mutant that
/// breaks it, and nothing is unused or stale.
@NullMarked
final class Contracts {
  /// The project.
  private final Project project;

  /// Every owned module's parse, by name.
  private final Map<String, Sany.Parsed> parsed;

  /// What the module rules learned.
  private final Facts facts;

  /// The configurations as the rules resolved them.
  private final List<Resolved> configs = new ArrayList<>();

  /// Creates the comparison rules for a project.
  ///
  /// @param project the project
  /// @param parsed every owned module's parse
  /// @param facts what the module rules learned
  Contracts(Project project, Map<String, Sany.Parsed> parsed, Facts facts) {
    this.project = project;
    this.parsed = parsed;
    this.facts = facts;
  }

  /// A configuration with its names resolved to definitions.
  ///
  /// @param config the configuration's name
  /// @param checked the module its model module extends
  /// @param invariants the invariants it checks
  /// @param properties the properties it checks
  /// @param violation whether TLC must find a violation
  /// @param broken the invariant or property the configuration breaks, if it is a valid mutant
  private record Resolved(
      String config,
      String checked,
      Set<QualifiedName> invariants,
      Set<QualifiedName> properties,
      boolean violation,
      Optional<QualifiedName> broken) {
    /// Copies every collection, so the record cannot change once it is made.
    ///
    /// @param config the configuration's name
    /// @param checked the module its model module extends
    /// @param invariants the invariants it checks
    /// @param properties the properties it checks
    /// @param violation whether TLC must find a violation
    /// @param broken the invariant or property the configuration breaks, if it is a valid mutant
    Resolved(
        String config,
        String checked,
        Set<QualifiedName> invariants,
        Set<QualifiedName> properties,
        boolean violation,
        Optional<QualifiedName> broken) {
      this.config = config;
      this.checked = checked;
      this.invariants = Collections.unmodifiableSet(new LinkedHashSet<>(invariants));
      this.properties = Collections.unmodifiableSet(new LinkedHashSet<>(properties));
      this.violation = violation;
      this.broken = broken;
    }
  }

  /// Runs every comparison rule.
  void check() {
    for (Model model : project.models()) {
      read(model.config(), model.module(), /* violation= */ false);
    }
    for (Violation violation : project.violations()) {
      read(violation.config(), violation.module(), /* violation= */ true);
    }
    coverage();
    claims();
    mutants();
    policy();
    unused();
  }

  /// Reads one configuration, checks its shape, and resolves its names.
  ///
  /// @param config the configuration's name
  /// @param module the model module it checks
  /// @param violation whether TLC must find a violation
  private void read(String config, String module, boolean violation) {
    Sany.Parsed model = parsed.get(module);
    String checked = facts.modelOf.get(module);
    if (!Files.isRegularFile(project.configFile(config)) || model == null || checked == null) {
      return;
    }
    String where = project.relative(project.configFile(config));
    Optional<Configs.Config> read =
        Configs.read(project, project.configFile(config), facts.findings);
    if (read.isEmpty()) {
      return;
    }
    Configs.Config c = read.get();
    ModuleNode root = model.root();
    if (!c.spec().equals("Spec")) {
      facts.add(where, "SPECIFICATION must be Spec, the module's behavior specification");
    }
    resolve(root, c.spec(), where);
    Set<QualifiedName> invariants = new HashSet<>();
    Set<QualifiedName> properties = new HashSet<>();
    c.invariants().forEach(name -> resolve(root, name, where).ifPresent(invariants::add));
    c.properties().forEach(name -> resolve(root, name, where).ifPresent(properties::add));
    @Var Optional<QualifiedName> broken = Optional.empty();
    if (!violation) {
      if (!c.overrides().isEmpty()) {
        facts.add(where, "a passing model overrides nothing; move the override to a mutant");
      }
      if (invariants.isEmpty() && properties.isEmpty()) {
        facts.add(where, "the model checks no invariant or property");
      }
    } else {
      broken = violation(where, module, root, c, invariants, properties);
    }
    configs.add(new Resolved(config, checked, invariants, properties, violation, broken));
  }

  /// Checks the shape of a configuration that TLC must find violated.
  ///
  /// @param where the configuration's location
  /// @param module the model module
  /// @param root the model module's tree
  /// @param c the configuration
  /// @param invariants its resolved invariants
  /// @param properties its resolved properties
  /// @return the invariant or property the configuration checks, if it is a valid mutant
  private Optional<QualifiedName> violation(
      String where,
      String module,
      ModuleNode root,
      Configs.Config c,
      Set<QualifiedName> invariants,
      Set<QualifiedName> properties) {
    if (c.invariants().size() + c.properties().size() != 1) {
      facts.add(where, "a violation model checks exactly one invariant or property");
      return Optional.empty();
    }
    if (c.overrides().isEmpty()) {
      if (!c.properties().isEmpty()
          || invariants.stream().anyMatch(invariant -> !invariant.module().equals(module))) {
        facts.add(
            where,
            "a witness checks one INVARIANT defined in its model module, which TLC must find"
                + " false in some reachable state");
      }
      return Optional.empty();
    }
    if (c.overrides().size() > 1) {
      facts.add(where, "a mutant overrides exactly one definition");
      return Optional.empty();
    }
    Map.Entry<String, String> override = c.overrides().entrySet().iterator().next();
    Optional<QualifiedName> target = resolve(root, override.getKey(), where);
    Optional<QualifiedName> replacement = resolve(root, override.getValue(), where);
    Set<QualifiedName> checked = new HashSet<>(invariants);
    checked.addAll(properties);
    if (checked.size() != 1) {
      // The configuration names something its model module does not define; resolve reported it.
      return Optional.empty();
    }
    boolean valid =
        target.map(name -> project.modules().get(name.module()) == Role.SYSTEM).orElse(false)
            && replacement.map(name -> name.module().equals(module)).orElse(false)
            && checked.stream().noneMatch(formula -> formula.module().equals(module));
    if (!valid) {
      facts.add(
          where,
          "a mutant replaces one system definition with one its model module defines, and"
              + " checks an invariant or property of the system");
      return Optional.empty();
    }
    String name = c.invariants().isEmpty() ? c.properties().get(0) : c.invariants().get(0);
    Set<QualifiedName> design =
        Trees.definition(root, "Spec").map(Trees::dependencies).orElse(Set.of());
    Set<QualifiedName> claim =
        Trees.definition(root, name).map(Trees::dependencies).orElse(Set.of());
    QualifiedName replaced = target.orElseThrow();
    if (!design.contains(replaced) || claim.contains(replaced)) {
      facts.add(
          where,
          "a mutant replaces a definition that Spec uses and "
              + name
              + " does not, so TLC finds a broken design rather than a changed claim");
      return Optional.empty();
    }
    return Optional.of(checked.iterator().next());
  }

  /// Resolves a configuration name to the definition it names in a model module.
  ///
  /// @param root the model module
  /// @param name the name
  /// @param where the configuration's location
  /// @return the definition's qualified name, or empty when the module defines no such operator
  private Optional<QualifiedName> resolve(ModuleNode root, String name, String where) {
    Optional<OpDefNode> definition = Trees.definition(root, name);
    if (definition.isEmpty()) {
      facts.add(where, name + " is not a definition of " + Trees.name(root));
      return Optional.empty();
    }
    QualifiedName qualified = Trees.qualifiedName(definition.get());
    facts.uses.add(qualified);
    return Optional.of(qualified);
  }

  /// Checks that every system and inductive invariant is model-checked, and every spec refined.
  private void coverage() {
    for (String module : project.modulesWith(Set.of(Role.SYSTEM))) {
      if (passing(module).isEmpty()) {
        facts.add(
            project.relative(project.moduleFile(module)),
            "no passing model checks "
                + module
                + "; add a model module that extends it and a configuration in Policy.MODELS");
      }
    }
    for (String module : project.modulesWith(Set.of(Role.SPECIFICATION))) {
      if (!facts.refined.contains(module)) {
        facts.add(
            project.relative(project.moduleFile(module)),
            "no system module refines " + module + " with Refinement == Contract!Spec");
      }
    }
    for (Resolved config : configs) {
      if (config.violation()) {
        continue;
      }
      String where = project.relative(project.configFile(config.config()));
      String module = config.checked();
      if (project.modules().get(module) == Role.SYSTEM
          && !config.properties().contains(new QualifiedName(module, "Refinement"))) {
        facts.add(where, "a passing model of a system checks PROPERTY Refinement");
      }
      String inductive = project.inductiveInvariants().get(module);
      if (inductive == null) {
        facts.add(
            "audit/Policy.java",
            "Policy.INDUCTIVE_INVARIANTS names no inductive invariant for " + module);
      } else if (!config.invariants().contains(new QualifiedName(module, inductive))) {
        facts.add(where, "the model checks INVARIANT " + inductive + ", the inductive invariant");
      }
    }
  }

  /// Checks that models and theorems agree: each checked formula is proved, and the reverse.
  private void claims() {
    Set<Facts.Claim> checked = new HashSet<>();
    for (Resolved config : configs) {
      if (config.violation()) {
        continue;
      }
      String where = project.relative(project.configFile(config.config()));
      var spec = new QualifiedName(config.checked(), "Spec");
      for (QualifiedName invariant : config.invariants()) {
        checked.add(new Facts.Claim(spec, invariant, /* always= */ true));
        if (!facts.claims.containsKey(new Facts.Claim(spec, invariant, /* always= */ true))) {
          facts.add(
              where,
              "no theorem proves Spec => []"
                  + invariant.name()
                  + "; prove it in a proof module, for every value of the constants");
        }
      }
      for (QualifiedName property : config.properties()) {
        checked.add(new Facts.Claim(spec, property, /* always= */ false));
        if (!facts.claims.containsKey(new Facts.Claim(spec, property, /* always= */ false))) {
          facts.add(
              where,
              "no theorem proves Spec => "
                  + property.name()
                  + "; prove it in a proof module, for every value of the constants");
        }
      }
    }
    for (Map.Entry<Facts.Claim, String> claim : facts.claims.entrySet()) {
      if (!checked.contains(claim.getKey())) {
        facts.add(
            claim.getValue(),
            "no passing model checks "
                + claim.getKey().formula().name()
                + (claim.getKey().always() ? " as an INVARIANT" : " as a PROPERTY")
                + "; check it in a model so a wrong statement shows as a counterexample");
      }
    }
  }

  /// Checks that every checked invariant and property has a mutant that breaks it.
  private void mutants() {
    Set<QualifiedName> broken = new HashSet<>();
    configs.forEach(config -> config.broken().ifPresent(broken::add));
    Set<QualifiedName> checked = new TreeSet<>(Comparator.comparing(QualifiedName::toString));
    for (Resolved config : configs) {
      if (!config.violation()) {
        checked.addAll(config.invariants());
        checked.addAll(config.properties());
      }
    }
    for (QualifiedName formula : checked) {
      if (!broken.contains(formula)) {
        facts.add(
            project.relative(project.moduleFile(formula.module())),
            "no mutant shows that TLC finds "
                + formula.name()
                + " violated; add a configuration that overrides one definition and checks it");
      }
    }
  }

  /// Checks that every policy entry names something that needs it.
  private void policy() {
    for (String id : project.chooseExceptions()) {
      if (!facts.chooseUsers.contains(id)) {
        facts.add(
            "audit/Policy.java", "Policy.CHOOSE_EXCEPTIONS lists " + id + ", which uses no CHOOSE");
      }
    }
    Set<String> libraries = new TreeSet<>(project.libraries().standard());
    libraries.addAll(project.libraries().proof());
    for (String library : libraries) {
      if (!facts.librariesLoaded.contains(library)) {
        facts.add("audit/Policy.java", "no owned module loads library module " + library);
      }
    }
    Set<String> checked = new HashSet<>();
    configs.forEach(config -> checked.add(config.checked()));
    for (Map.Entry<String, String> entry : project.inductiveInvariants().entrySet()) {
      Sany.Parsed module = parsed.get(entry.getKey());
      boolean defined =
          module != null
              && Trees.definitions(module.root()).stream()
                  .anyMatch(definition -> Trees.name(definition).equals(entry.getValue()));
      if (!checked.contains(entry.getKey()) || !defined) {
        facts.add(
            "audit/Policy.java",
            "Policy.INDUCTIVE_INVARIANTS maps "
                + entry.getKey()
                + " to "
                + entry.getValue()
                + ", but no model checks that module or it defines no such operator");
      }
    }
  }

  /// Checks that every definition, constant, and instance of a model-checked module is used.
  private void unused() {
    var rules = new Rules(project, facts);
    for (Map.Entry<String, Sany.Parsed> entry : parsed.entrySet()) {
      if (project.modules().get(entry.getKey()) == Role.PROOFS) {
        continue;
      }
      ModuleNode root = entry.getValue().root();
      for (OpDefNode definition : Trees.definitions(root)) {
        if (!facts.uses.contains(Trees.qualifiedName(definition))) {
          facts.add(
              rules.where(definition),
              "definition "
                  + Trees.name(definition)
                  + " is unused; delete it, or use it in a model or a theorem");
        }
      }
      for (OpDeclNode constant : Trees.constants(root)) {
        if (!facts.uses.contains(Trees.qualifiedName(constant))) {
          facts.add(rules.where(constant), "constant " + Trees.name(constant) + " is unused");
        }
      }
      for (InstanceNode instance : Trees.instances(root)) {
        if (instance.getName() != null
            && !facts.instanceUses.contains(
                new QualifiedName(entry.getKey(), instance.getName().toString()))) {
          facts.add(rules.where(instance), "instance " + instance.getName() + " is unused");
        }
      }
    }
  }

  /// The passing configurations of a module.
  ///
  /// @param module a specification or system module
  /// @return the passing configurations whose model module extends it
  private List<Resolved> passing(String module) {
    return configs.stream()
        .filter(config -> !config.violation() && config.checked().equals(module))
        .toList();
  }
}
