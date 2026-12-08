package audit;

import com.google.errorprone.annotations.Var;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;
import org.jspecify.annotations.NullMarked;
import tla2sany.semantic.TheoremNode;

/// The source audit: inventory, SANY, the module rules, and the comparison rules.
@NullMarked
final class Source {
  /// Not instantiable.
  private Source() {}

  /// Text that no owned module may contain: TLAPS backend pragma syntax, which would let a module
  /// define its own pragma around the allowlist, and PlusCal algorithms, whose translation the gate
  /// cannot keep in step with the algorithm.
  static final Map<String, String> BANNED_TEXT =
      Map.of(
          "(*{", "TLAPS backend pragma syntax; cite an allowed pragma from TLAPS instead",
          "--algorithm", "a PlusCal algorithm; write the specification in TLA+",
          "--fair", "a PlusCal algorithm; write the specification in TLA+");

  /// What the source audit found.
  ///
  /// @param findings the findings
  /// @param companions the TLAPS library proof modules the gate must re-prove
  /// @param modelOf the module each model module extends
  record Result(List<Finding> findings, List<Path> companions, Map<String, String> modelOf) {
    /// Copies every collection, so the record cannot change once it is made.
    ///
    /// @param findings the findings
    /// @param companions the TLAPS library proof modules the gate must re-prove
    /// @param modelOf the module each model module extends
    Result(List<Finding> findings, List<Path> companions, Map<String, String> modelOf) {
      this.findings = List.copyOf(findings);
      this.companions = List.copyOf(companions);
      this.modelOf = Collections.unmodifiableSortedMap(new TreeMap<>(modelOf));
    }
  }

  /// Runs the source audit.
  ///
  /// @param project the project
  /// @return the findings, the library companions to re-prove, and what each model module extends
  /// @throws IOException if a file cannot be read
  static Result audit(Project project) throws IOException {
    var facts = new Facts();
    facts.findings.addAll(Inventory.check(project));
    Map<String, Sany.Parsed> parsed = new TreeMap<>();
    @Var boolean complete = true;
    for (String module : new TreeSet<>(project.modules().keySet())) {
      Path file = project.moduleFile(module);
      if (!Files.isRegularFile(file)) {
        complete = false;
        continue;
      }
      String text = Files.readString(file, StandardCharsets.ISO_8859_1);
      for (Map.Entry<String, String> banned : new TreeMap<>(BANNED_TEXT).entrySet()) {
        if (text.contains(banned.getKey())) {
          facts.add(project.relative(file), banned.getValue());
        }
      }
      Optional<Sany.Parsed> result =
          Sany.parse(project, file, project.searchPath(module), facts.findings);
      if (result.isPresent()) {
        parsed.put(module, result.get());
      } else {
        complete = false;
      }
    }
    List<Path> companions = new ArrayList<>();
    if (complete) {
      var rules = new Rules(project, facts);
      parsed.forEach(rules::module);
      new Contracts(project, parsed, facts).check();
      // A companion's proofs can cite theorems of other libraries, whose companions join in.
      Set<String> proved = new HashSet<>();
      @Var boolean added = true;
      while (added) {
        added = false;
        for (String library : new TreeSet<>(facts.citedLibraries)) {
          if (proved.add(library)) {
            added = true;
            Path companion = rules.companion(library);
            companions.add(companion);
            companion(project, rules, companion, facts);
          }
        }
      }
    }
    return new Result(facts.findings, companions, facts.modelOf);
  }

  /// Checks that a TLAPS library companion proves every theorem it states, and records the library
  /// theorems its proofs cite.
  ///
  /// @param project the project
  /// @param rules the module rules, for the proof walk
  /// @param companion the companion's file
  /// @param facts where to record findings
  private static void companion(Project project, Rules rules, Path companion, Facts facts) {
    Optional<Sany.Parsed> result =
        Sany.parse(project, companion, List.of(project.tlapsLibrary()), facts.findings);
    if (result.isEmpty()) {
      return;
    }
    for (TheoremNode theorem : Trees.theorems(result.get().root())) {
      rules.proof(theorem.getProof(), companion + ":" + theorem.getLocation().beginLine());
    }
    rules.citations(result.get().root(), /* owned= */ false);
  }

  /// The module files of the given roles.
  ///
  /// @param project the project
  /// @param roles the roles
  /// @return the files, in module name order
  static List<Path> files(Project project, Set<Role> roles) {
    return project.modulesWith(roles).stream().map(project::moduleFile).toList();
  }
}
