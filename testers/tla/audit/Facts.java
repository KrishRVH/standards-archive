package audit;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeSet;
import org.jspecify.annotations.NullMarked;

/// What the module rules learn about a project, for the rules that compare modules, configurations,
/// and the policy.
@NullMarked
final class Facts {
  /// Creates empty facts.
  Facts() {}

  /// Findings so far.
  final List<Finding> findings = new ArrayList<>();

  /// Every definition and declaration that an owned module or a configuration refers to.
  final Set<QualifiedName> uses = new HashSet<>();

  /// Named instances that some reference goes through, by instantiating module and name.
  final Set<QualifiedName> instanceUses = new HashSet<>();

  /// Library modules that some owned module loads.
  final Set<String> librariesLoaded = new HashSet<>();

  /// Definitions in model-checked modules that use CHOOSE, as "Module!Definition".
  final Set<String> chooseUsers = new HashSet<>();

  /// TLAPS library modules whose theorems proofs cite.
  final Set<String> citedLibraries = new TreeSet<>();

  /// Specification modules that some system module refines.
  final Set<String> refined = new HashSet<>();

  /// What each proved theorem of the form `Spec => F` claims, with its location.
  final Map<Claim, String> claims = new HashMap<>();

  /// The module each model module extends.
  final Map<String, String> modelOf = new HashMap<>();

  /// Adds a finding.
  ///
  /// @param location where the finding is
  /// @param message what is wrong and how to fix it
  void add(String location, String message) {
    findings.add(new Finding(location, message));
  }

  /// A theorem of the form `Spec => []F` or `Spec => F`.
  ///
  /// @param spec the behavior specification on the left
  /// @param formula the definition on the right
  /// @param always whether the right side is `[]F`, an invariant
  record Claim(QualifiedName spec, QualifiedName formula, boolean always) {}
}
