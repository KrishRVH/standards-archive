package audit;

import java.nio.file.Path;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.jspecify.annotations.NullMarked;

/// The project-specific inputs to the audit. Everything else in the audit is generic. Each entry
/// says why it exists, and the audit reports an entry that nothing needs.
@NullMarked
final class Policy {
  /// Not instantiable: the policy is a set of constants.
  private Policy() {}

  /// Owned modules and their roles. A module's role selects the rules it must pass.
  static final Map<String, Role> MODULES =
      Map.of(
          "CounterSpec", Role.SPECIFICATION,
          "Counter", Role.SYSTEM,
          "CounterProofs", Role.PROOFS,
          "MCCounter", Role.MODEL);

  /// Standard modules owned modules may load, directly or through another module. TLC, the
  /// formatter, and Apalache bundle their own copies, and TLAPS builds them in.
  static final Set<String> LIBRARY_MODULES = Set.of("Naturals");

  /// TLAPS library modules proof modules may load. Only proof modules may load these.
  static final Set<String> PROOF_LIBRARY_MODULES = Set.of("TLAPS");

  /// Models that TLC must check exhaustively, with the state graph each must find.
  static final List<Model> MODELS =
      List.of(
          // Two step sizes, so requests interleave with saturation.
          new Model("MCCounter", "MCCounter", 18, 8),
          // A zero limit, so every apply saturates.
          new Model("MCCounterZero", "MCCounter", 3, 2));

  /// Models whose one invariant or property TLC must find violated.
  static final List<Violation> VIOLATIONS =
      List.of(
          new Violation("MCCounterSaturates", "MCCounter"),
          new Violation("MCCounterUnbounded", "MCCounter"),
          new Violation("MCCounterDoubled", "MCCounter"),
          new Violation("MCCounterUnfair", "MCCounter"));

  /// The inductive invariant of each module a passing model checks. For each model's constants,
  /// Apalache proves that it holds initially, that every step preserves it, and that it implies
  /// every invariant the model checks.
  static final Map<String, String> INDUCTIVE_INVARIANTS = Map.of("Counter", "TypeOK");

  /// Definitions in model-checked modules that may use CHOOSE, as "Module!Definition". Each entry
  /// needs a comment that says why the definition cannot be written without it.
  static final Set<String> CHOOSE_EXCEPTIONS = Set.of();

  /// The audit's view of this project.
  ///
  /// @param root the project directory
  /// @param tlapsLibrary the TLAPS library directory that `tlapm --where` prints
  /// @return the project with this policy
  static Project project(Path root, Path tlapsLibrary) {
    return new Project(
        root,
        tlapsLibrary,
        MODULES,
        new Libraries(LIBRARY_MODULES, PROOF_LIBRARY_MODULES),
        MODELS,
        VIOLATIONS,
        INDUCTIVE_INVARIANTS,
        CHOOSE_EXCEPTIONS);
  }
}
