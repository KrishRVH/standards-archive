package audit;

import com.google.errorprone.annotations.Var;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.function.Consumer;
import org.jspecify.annotations.NullMarked;

/// The audit's own tests. A compliant fixture project must pass the source audit with no findings,
/// and each case breaks one rule of the fixture and must get a finding from that rule. The text
/// rules and the TLC and Apalache output checks run on small inputs the same way, and the table of
/// which roles may load which is checked entry by entry.
@NullMarked
final class SelfTest {
  /// Not instantiable.
  private SelfTest() {}

  /// A change to the fixture and the finding it must cause.
  ///
  /// @param name what the changed fixture has
  /// @param change the change
  /// @param expected text a finding's message must contain, or empty when the change breaks no rule
  private record Case(String name, Consumer<Fixture> change, String expected) {}

  /// The failures of the checks run so far, and how many ran.
  private static final class Results {
    /// What each failed check reported.
    private final List<String> failures = new ArrayList<>();

    /// How many checks ran.
    private int checks;

    /// Starts with no checks.
    Results() {}

    /// Records one check.
    ///
    /// @param passed whether the check passed
    /// @param failure what to report when it failed
    void check(boolean passed, String failure) {
      checks++;
      if (!passed) {
        failures.add(failure);
      }
    }
  }

  /// A compliant project with a specification, a system, proofs, and models.
  static final class Fixture {
    /// Every file, by its path under the project root.
    final Map<String, String> files = new TreeMap<>();

    /// The policy's modules.
    final Map<String, Role> modules = new HashMap<>();

    /// The policy's passing models.
    final List<Model> models = new ArrayList<>();

    /// The policy's violation models.
    final List<Violation> violations = new ArrayList<>();

    /// The policy's inductive invariants.
    final Map<String, String> inductive = new HashMap<>();

    /// The policy's CHOOSE exceptions.
    final Set<String> choose = new HashSet<>();

    /// The policy's standard modules.
    final Set<String> standard = new HashSet<>();

    /// Library modules beside TLAPS, by name; when there are any, they and a copy of TLAPS form the
    /// fixture's TLAPS library, and every one not named `_proofs` is a TLAPS library module.
    final Map<String, String> library = new TreeMap<>();

    /// Creates the compliant fixture.
    Fixture() {
      put(
          "src/ToySpec.tla",
          """
          ---- MODULE ToySpec ----
          EXTENDS Naturals

          CONSTANT
              \\* The largest value.
              \\* @type: Int;
              Limit

          \\* The limit is a natural number.
          ASSUME LimitIsNat == Limit \\in Nat

          VARIABLE
              \\* The count.
              \\* @type: Int;
            x

          \\* Every variable.
          \\* @type: <<Int>>;
          vars == << x >>

          \\* The count starts at zero.
          \\* @type: Bool;
          Init == x = 0

          \\* The count goes up by one, up to the limit.
          \\* @type: Bool;
          Up == x < Limit /\\ x' = x + 1

          \\* Some step.
          \\* @type: Bool;
          Next == Up

          \\* Every behavior.
          \\* @type: Bool;
          Spec == Init /\\ [][Next]_vars
          ====
          """);
      put(
          "src/Toy.tla",
          """
          ---- MODULE Toy ----
          EXTENDS Naturals

          CONSTANT
              \\* The largest value.
              \\* @type: Int;
              Limit

          \\* The limit is a natural number.
          ASSUME LimitIsNat == Limit \\in Nat

          VARIABLE
              \\* The count.
              \\* @type: Int;
            x

          \\* Every variable.
          \\* @type: <<Int>>;
          vars == << x >>

          \\* The count stays in range.
          \\* @type: Bool;
          TypeOK == x \\in 0 .. Limit

          \\* The count starts at zero.
          \\* @type: Bool;
          Init == x = 0

          \\* The count goes up by one, up to the limit.
          \\* @type: Bool;
          Up == x < Limit /\\ x' = x + 1

          \\* Some step.
          \\* @type: Bool;
          Next == Up

          \\* Every behavior, with fairness.
          \\* @type: Bool;
          Spec == Init /\\ [][Next]_vars /\\ WF_vars(Up)

          \\* The contract.
          Contract == INSTANCE ToySpec

          \\* The toy refines its contract.
          \\* @type: Bool;
          Refinement == Contract!Spec

          \\* The count reaches the limit.
          \\* @type: Bool;
          Done == <>(x = Limit)
          ====
          """);
      put(
          "src/ToyProofs.tla",
          """
          ---- MODULE ToyProofs ----
          EXTENDS Toy, TLAPS

          \\* The type holds.
          THEOREM TypeCorrect == Spec => []TypeOK
          <1>1. Init => TypeOK
              BY LimitIsNat DEF Init, TypeOK
          <1>2. TypeOK /\\ [Next]_vars => TypeOK'
              BY DEF TypeOK, Next, Up, vars
          <1>3. QED
              BY <1>1, <1>2, PTL DEF Spec

          \\* The toy refines its contract.
          THEOREM Refines == Spec => Refinement
              BY PTL DEF Spec, Refinement, Contract!Spec

          \\* The count reaches the limit.
          THEOREM Finishes == Spec => Done
              BY PTL DEF Spec, Done

          \\* A step that takes no proof.
          THEOREM NatsAreNats == \\A n \\in Nat : n \\in Nat
          <1>1. TAKE n \\in Nat
          <1>2. QED
              OBVIOUS
          ====
          """);
      put(
          "tests/MCToy.tla",
          """
          ---- MODULE MCToy ----
          EXTENDS Toy

          \\* False at the limit.
          \\* @type: Bool;
          NotDone == x < Limit

          \\* Up past the limit.
          \\* @type: Bool;
          UpPast == x' = x + 1

          \\* A step back to zero.
          \\* @type: Bool;
          Reset == x' = 0

          \\* No fairness.
          \\* @type: Bool;
          UnfairSpec == Init /\\ [][Next]_vars
          ====
          """);
      put(
          "tests/MCToy.cfg",
          """
          CONSTANTS
              Limit = 2

          SPECIFICATION Spec
          INVARIANT TypeOK
          PROPERTIES Refinement Done
          """);
      put(
          "tests/MCToyDone.cfg",
          """
          CONSTANTS
              Limit = 2

          SPECIFICATION Spec
          INVARIANT NotDone
          """);
      put(
          "tests/MCToyPast.cfg",
          """
          CONSTANTS
              Limit = 2
              Up <- UpPast

          SPECIFICATION Spec
          INVARIANT TypeOK
          """);
      put(
          "tests/MCToyReset.cfg",
          """
          CONSTANTS
              Limit = 2
              Up <- Reset

          SPECIFICATION Spec
          PROPERTY Refinement
          """);
      put(
          "tests/MCToyLazy.cfg",
          """
          CONSTANTS
              Limit = 2
              Spec <- UnfairSpec

          SPECIFICATION Spec
          PROPERTY Done
          """);
      modules.put("ToySpec", Role.SPECIFICATION);
      modules.put("Toy", Role.SYSTEM);
      modules.put("ToyProofs", Role.PROOFS);
      modules.put("MCToy", Role.MODEL);
      models.add(new Model("MCToy", "MCToy", 3, 3));
      violations.add(new Violation("MCToyDone", "MCToy"));
      violations.add(new Violation("MCToyPast", "MCToy"));
      violations.add(new Violation("MCToyReset", "MCToy"));
      violations.add(new Violation("MCToyLazy", "MCToy"));
      inductive.put("Toy", "TypeOK");
      standard.add("Naturals");
    }

    /// Adds or replaces a file.
    ///
    /// @param path the file's path under the project root
    /// @param content the file's content
    void put(String path, String content) {
      files.put(path, content);
    }

    /// Deletes a file.
    ///
    /// @param path the file's path under the project root
    void remove(String path) {
      if (files.remove(path) == null) {
        throw new IllegalArgumentException("the fixture has no " + path);
      }
    }

    /// Replaces exactly one occurrence of text in a file.
    ///
    /// @param path the file's path under the project root
    /// @param old the text to replace, which must occur exactly once
    /// @param replacement the new text
    void replace(String path, String old, String replacement) {
      String content = files.get(path);
      if (content == null
          || content.indexOf(old) < 0
          || content.indexOf(old) != content.lastIndexOf(old)) {
        throw new IllegalArgumentException(path + " does not contain exactly one " + old);
      }
      files.put(path, content.replace(old, replacement));
    }

    /// Writes the fixture to a directory and describes it as a project.
    ///
    /// @param root the directory
    /// @param tlaps the TLAPS library directory
    /// @return the project
    /// @throws IOException if a file cannot be written
    Project write(Path root, Path tlaps) throws IOException {
      Files.createDirectories(root.resolve("src"));
      Files.createDirectories(root.resolve("tests"));
      for (Map.Entry<String, String> file : files.entrySet()) {
        Files.writeString(root.resolve(file.getKey()), file.getValue(), StandardCharsets.US_ASCII);
      }
      @Var Path libraryDirectory = tlaps;
      Set<String> proofLibraries = new HashSet<>(Set.of("TLAPS"));
      if (!library.isEmpty()) {
        libraryDirectory = root.resolve("library");
        Files.createDirectories(libraryDirectory);
        Files.copy(tlaps.resolve("TLAPS.tla"), libraryDirectory.resolve("TLAPS.tla"));
        for (Map.Entry<String, String> module : library.entrySet()) {
          Files.writeString(
              libraryDirectory.resolve(module.getKey() + ".tla"),
              module.getValue(),
              StandardCharsets.US_ASCII);
          if (!module.getKey().endsWith("_proofs")) {
            proofLibraries.add(module.getKey());
          }
        }
      }
      return new Project(
          root,
          libraryDirectory,
          Map.copyOf(modules),
          new Libraries(Set.copyOf(standard), Set.copyOf(proofLibraries)),
          List.copyOf(models),
          List.copyOf(violations),
          Map.copyOf(inductive),
          Set.copyOf(choose));
    }
  }

  /// Every source rule case.
  private static final List<Case> CASES =
      List.of(
          new Case(
              "an unlisted module",
              f -> f.put("src/Extra.tla", "---- MODULE Extra ----\n====\n"),
              "is not in Policy.MODULES"),
          new Case(
              "a listed module without a file", f -> f.remove("src/ToySpec.tla"), "has no file"),
          new Case(
              "an unlisted configuration",
              f -> f.put("tests/Other.cfg", "SPECIFICATION Spec\n"),
              "is not in Policy.MODELS"),
          new Case(
              "a constant with arguments in a configuration",
              f ->
                  f.replace("tests/MCToy.cfg", "    Limit = 2\n", "    Limit = 2\n    Op(1) = 2\n"),
              "constant Op has arguments"),
          new Case(
              "a model module in src",
              f -> {
                f.remove("tests/MCToy.tla");
                f.put(
                    "src/MCToy.tla",
                    """
                    ---- MODULE MCToy ----
                    EXTENDS Toy

                    \\* False at the limit.
                    \\* @type: Bool;
                    NotDone == x < Limit

                    \\* Up past the limit.
                    \\* @type: Bool;
                    UpPast == x' = x + 1

                    \\* A step back to zero.
                    \\* @type: Bool;
                    Reset == x' = 0

                    \\* No fairness.
                    \\* @type: Bool;
                    UnfairSpec == Init /\\ [][Next]_vars
                    ====
                    """);
              },
              "belongs in"),
          new Case(
              "another kind of file in src",
              f -> f.put("src/notes.txt", "notes\n"),
              "files belong here"),
          new Case(
              "a SANY error",
              f -> f.replace("src/Toy.tla", "Init == x = 0", "Init == x = = 0"),
              "SANY"),
          new Case(
              "a SANY warning",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "TypeOK == x \\in 0 .. Limit",
                      "TypeOK == x \\in 0 .. Limit /\\ [x |-> 1].x = 1"),
              "RECORD_CONSTRUCTOR_FIELD_NAME_CLASH"),
          new Case(
              "a nested module",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "Done == <>(x = Limit)\n",
                      "Done == <>(x = Limit)\n\n---- MODULE Inner ----\n====\n"),
              "nested module"),
          new Case(
              "a library outside the allowlist",
              f -> f.replace("src/Toy.tla", "EXTENDS Naturals", "EXTENDS Naturals, Sequences"),
              "does not list"),
          new Case(
              "a specification that loads a system",
              f -> {
                f.modules.put("ToyBad", Role.SPECIFICATION);
                f.put("src/ToyBad.tla", "---- MODULE ToyBad ----\nEXTENDS Toy\n====\n");
              },
              "may not load Toy"),
          new Case(
              "TLAPS outside a proof module",
              f -> f.replace("src/Toy.tla", "EXTENDS Naturals", "EXTENDS Naturals, TLAPS"),
              "TLAPS"),
          new Case(
              "an undocumented definition",
              f -> f.replace("src/Toy.tla", "\\* The count stays in range.\n", ""),
              "definition TypeOK has no doc comment"),
          new Case(
              "an untyped definition",
              f -> f.replace("src/Toy.tla", "\\* @type: Bool;\nTypeOK", "TypeOK"),
              "definition TypeOK has no Apalache type annotation"),
          new Case(
              "an untyped variable",
              f -> f.replace("src/Toy.tla", "    \\* @type: Int;\n  x", "  x"),
              "variable x has no Apalache type annotation"),
          new Case(
              "an undocumented constant",
              f -> f.replace("src/Toy.tla", "    \\* The largest value.\n", ""),
              "constant Limit has no doc comment"),
          new Case(
              "a constant in a model module",
              f ->
                  f.replace(
                      "tests/MCToy.tla",
                      "EXTENDS Toy\n",
                      """
                      EXTENDS Toy

                      CONSTANT
                          \\* Another.
                          \\* @type: Int;
                          Extra
                      """),
              "declare it in the specification"),
          new Case(
              "an operator constant",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "ASSUME LimitIsNat",
                      """
                      CONSTANT
                          \\* An operator.
                          \\* @type: Int => Int;
                          Op(_)

                      \\* Op is used.
                      ASSUME OpIsUsed == Op(1) = Op(1)

                      \\* The limit is a natural number.
                      ASSUME LimitIsNat\
                      """),
              "is an operator"),
          new Case(
              "a RECURSIVE operator",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "Done == <>(x = Limit)\n",
                      """
                      Done == <>(x = Limit)

                      RECURSIVE Fact(_)

                      \\* A factorial.
                      \\* @type: Int => Int;
                      Fact(n) == IF n = 0 THEN 1 ELSE n * Fact(n - 1)
                      """),
              "RECURSIVE operator Fact"),
          new Case(
              "a recursive function",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "Done == <>(x = Limit)\n",
                      """
                      Done == <>(x = Limit)

                      \\* A countdown.
                      \\* @type: Int -> Int;
                      Down[n \\in Nat] == IF n = 0 THEN 0 ELSE Down[n - 1]
                      """),
              "recursive function"),
          new Case(
              "CHOOSE",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "TypeOK == x \\in 0 .. Limit",
                      "TypeOK == x \\in 0 .. Limit /\\ x = CHOOSE y \\in {x} : TRUE"),
              "CHOOSE; TLC checks"),
          new Case(
              "CHOOSE inside LET",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "Init == x = 0",
                      "Init == LET zero == CHOOSE y \\in {0} : TRUE IN x = zero"),
              "add Toy!Init to Policy.CHOOSE_EXCEPTIONS"),
          new Case(
              "CHOOSE in an assumption",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "ASSUME LimitIsNat == Limit \\in Nat",
                      """
                      ASSUME LimitIsNat == Limit \\in Nat /\\ Limit = CHOOSE n \\in {Limit} : TRUE\
                      """),
              "add Toy!LimitIsNat to"),
          new Case("a stale CHOOSE exception", f -> f.choose.add("Toy!Init"), "uses no CHOOSE"),
          new Case(
              "an unbounded existential",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "TypeOK == x \\in 0 .. Limit",
                      "TypeOK == x \\in 0 .. Limit /\\ \\E y : y = x"),
              "unbounded quantifier"),
          new Case(
              "an unbounded universal",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "TypeOK == x \\in 0 .. Limit",
                      "TypeOK == x \\in 0 .. Limit /\\ \\A y : y = y"),
              "unbounded quantifier"),
          new Case(
              "a temporal quantifier",
              f ->
                  f.replace(
                      "src/Toy.tla", "Done == <>(x = Limit)", "Done == \\EE y : <>(x = Limit)"),
              "temporal quantifier"),
          new Case(
              "an AXIOM",
              f -> f.replace("src/ToySpec.tla", "ASSUME LimitIsNat", "AXIOM LimitIsNat"),
              "AXIOM; write ASSUME"),
          new Case(
              "an unnamed ASSUME",
              f -> f.replace("src/ToySpec.tla", "ASSUME LimitIsNat == Limit", "ASSUME Limit"),
              "unnamed ASSUME"),
          new Case(
              "an ASSUME in a model module",
              f ->
                  f.replace(
                      "tests/MCToy.tla",
                      "EXTENDS Toy\n",
                      "EXTENDS Toy\n\n\\* The limit is positive.\nASSUME Positive == Limit > 0\n"),
              "ASSUME in a MODEL module"),
          new Case(
              "a theorem in a system module",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "Done == <>(x = Limit)\n",
                      """
                      Done == <>(x = Limit)

                      \\* A truth.
                      THEOREM Truth == TRUE
                          OBVIOUS
                      """),
              "theorem in a SYSTEM module"),
          new Case(
              "a theorem without a proof",
              f ->
                  f.replace(
                      "src/ToyProofs.tla",
                      "THEOREM Finishes == Spec => Done\n    BY PTL DEF Spec, Done\n",
                      "THEOREM Finishes == Spec => Done\n"),
              "no proof"),
          new Case(
              "an omitted proof",
              f -> f.replace("src/ToyProofs.tla", "    BY PTL DEF Spec, Done", "    OMITTED"),
              "PROOF OMITTED"),
          new Case(
              "a step without a proof",
              f ->
                  f.replace(
                      "src/ToyProofs.tla",
                      "<1>1. Init => TypeOK\n    BY LimitIsNat DEF Init, TypeOK\n",
                      "<1>1. Init => TypeOK\n"),
              "no proof"),
          new Case(
              "an unnamed theorem",
              f -> f.replace("src/ToyProofs.tla", "THEOREM NatsAreNats ==", "THEOREM"),
              "unnamed theorem"),
          new Case(
              "an undocumented theorem",
              f -> f.replace("src/ToyProofs.tla", "\\* A step that takes no proof.\n", ""),
              "theorem has no doc comment"),
          new Case(
              "a solver-specific pragma",
              f ->
                  f.replace(
                      "src/ToyProofs.tla",
                      "BY <1>1, <1>2, PTL DEF Spec",
                      "BY <1>1, <1>2, Z3 DEF Spec"),
              "TLAPS pragma Z3"),
          new Case(
              "a library theorem without a companion",
              f ->
                  f.replace(
                      "src/ToyProofs.tla",
                      "BY PTL DEF Spec, Refinement, Contract!Spec",
                      "BY SetExtensionality, PTL DEF Spec, Refinement, Contract!Spec"),
              "_proofs.tla to re-prove it"),
          new Case(
              "backend pragma syntax",
              f ->
                  f.replace(
                      "src/ToyProofs.tla",
                      "EXTENDS Toy, TLAPS\n",
                      "EXTENDS Toy, TLAPS\n\n(*{ by (prover:\"z33\") }*)\n"),
              "TLAPS backend pragma syntax"),
          new Case(
              "a PlusCal algorithm",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "EXTENDS Naturals\n",
                      "EXTENDS Naturals\n\n(* --algorithm toy *)\n"),
              "PlusCal"),
          new Case(
              "vars without every variable",
              f -> f.replace("src/Toy.tla", "vars == << x >>", "vars == << x, x >>"),
              "vars must be a tuple"),
          new Case(
              "Spec without Init first",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "Spec == Init /\\ [][Next]_vars /\\ WF_vars(Up)",
                      "Spec == [][Next]_vars /\\ Init /\\ WF_vars(Up)"),
              "Spec must begin"),
          new Case(
              "fairness outside Next",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "Spec == Init /\\ [][Next]_vars /\\ WF_vars(Up)",
                      "Spec == Init /\\ [][Next]_vars /\\ WF_vars(Up) /\\ WF_vars(Init)"),
              "may conjoin only"),
          new Case(
              "an unnamed disjunct in Next",
              f -> f.replace("src/Toy.tla", "Next == Up", "Next == Up \\/ x' = x"),
              "disjunction of named actions"),
          new Case(
              "a specification without vars",
              f -> {
                f.replace("src/ToySpec.tla", "vars == << x >>", "vrs == << x >>");
                f.replace("src/ToySpec.tla", "[][Next]_vars", "[][Next]_vrs");
              },
              "defines no vars"),
          new Case(
              "a Refinement of something else",
              f ->
                  f.replace(
                      "src/Toy.tla", "Refinement == Contract!Spec", "Refinement == Contract!Init"),
              "Refinement must be the Spec"),
          new Case(
              "an unused definition",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "Done == <>(x = Limit)\n",
                      "Done == <>(x = Limit)\n\n\\* Nothing.\n\\* @type: Bool;\nUnused == TRUE\n"),
              "definition Unused is unused"),
          new Case(
              "an unused constant",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "ASSUME LimitIsNat",
                      """
                      CONSTANT
                          \\* Another.
                          \\* @type: Int;
                          Extra

                      \\* The limit is a natural number.
                      ASSUME LimitIsNat\
                      """),
              "constant Extra is unused"),
          new Case(
              "an unused instance",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "Contract == INSTANCE ToySpec\n",
                      """
                      Contract == INSTANCE ToySpec

                      \\* Another contract.
                      Other == INSTANCE ToySpec
                      """),
              "instance Other is unused"),
          new Case(
              "CHECK_DEADLOCK FALSE",
              f ->
                  f.replace(
                      "tests/MCToy.cfg",
                      "SPECIFICATION Spec\n",
                      "SPECIFICATION Spec\nCHECK_DEADLOCK FALSE\n"),
              "CHECK_DEADLOCK FALSE is not allowed"),
          new Case(
              "INIT in a configuration",
              f -> f.replace("tests/MCToy.cfg", "SPECIFICATION Spec\n", "INIT Init\nNEXT Next\n"),
              "INIT is not allowed"),
          new Case(
              "a CONSTRAINT",
              f ->
                  f.replace(
                      "tests/MCToy.cfg",
                      "SPECIFICATION Spec\n",
                      "SPECIFICATION Spec\nCONSTRAINT TypeOK\n"),
              "CONSTRAINT is not allowed"),
          new Case(
              "a SYMMETRY",
              f ->
                  f.replace(
                      "tests/MCToy.cfg",
                      "SPECIFICATION Spec\n",
                      "SPECIFICATION Spec\nSYMMETRY TypeOK\n"),
              "SYMMETRY is not allowed"),
          new Case(
              "a VIEW",
              f ->
                  f.replace(
                      "tests/MCToy.cfg", "SPECIFICATION Spec\n", "SPECIFICATION Spec\nVIEW vars\n"),
              "VIEW is not allowed"),
          new Case(
              "an override in a passing model",
              f ->
                  f.replace(
                      "tests/MCToy.cfg", "    Limit = 2\n", "    Limit = 2\n    Up <- UpPast\n"),
              "overrides nothing"),
          new Case(
              "a mutant with two overrides",
              f ->
                  f.replace(
                      "tests/MCToyPast.cfg",
                      "    Up <- UpPast\n",
                      "    Up <- UpPast\n    Spec <- UnfairSpec\n"),
              "exactly one definition"),
          new Case(
              "a mutant of a model definition",
              f ->
                  f.replace("tests/MCToyPast.cfg", "    Up <- UpPast\n", "    NotDone <- UpPast\n"),
              "replaces one system definition"),
          new Case(
              "a witness of a system invariant",
              f -> f.replace("tests/MCToyDone.cfg", "INVARIANT NotDone", "INVARIANT TypeOK"),
              "a witness checks one INVARIANT"),
          new Case(
              "a violation model with two checks",
              f ->
                  f.replace("tests/MCToyDone.cfg", "INVARIANT NotDone", "INVARIANT NotDone TypeOK"),
              "exactly one invariant or property"),
          new Case(
              "an invariant without a theorem",
              f ->
                  f.replace(
                      "src/ToyProofs.tla",
                      "THEOREM TypeCorrect == Spec => []TypeOK",
                      "THEOREM TypeCorrect == Spec => [](TypeOK \\/ FALSE)"),
              "no theorem proves Spec => []TypeOK"),
          new Case(
              "a theorem no model checks",
              f ->
                  f.replace(
                      "tests/MCToy.cfg", "PROPERTIES Refinement Done", "PROPERTIES Refinement"),
              "no passing model checks Done"),
          new Case(
              "a property without a mutant",
              f -> {
                f.violations.removeIf(v -> v.config().equals("MCToyLazy"));
                f.remove("tests/MCToyLazy.cfg");
              },
              "no mutant shows that TLC finds Done violated"),
          new Case(
              "a system without a model",
              f -> {
                f.models.clear();
                f.remove("tests/MCToy.cfg");
              },
              "no passing model checks Toy"),
          new Case(
              "a specification nothing refines",
              f -> {
                f.modules.put("ToyOther", Role.SPECIFICATION);
                f.put(
                    "src/ToyOther.tla",
                    """
                    ---- MODULE ToyOther ----
                    EXTENDS Naturals

                    CONSTANT
                        \\* The largest value.
                        \\* @type: Int;
                        Limit

                    \\* The limit is a natural number.
                    ASSUME LimitIsNat == Limit \\in Nat

                    VARIABLE
                        \\* The count.
                        \\* @type: Int;
                      x

                    \\* Every variable.
                    \\* @type: <<Int>>;
                    vars == << x >>

                    \\* The count starts at zero.
                    \\* @type: Bool;
                    Init == x = 0

                    \\* The count goes up by one, up to the limit.
                    \\* @type: Bool;
                    Up == x < Limit /\\ x' = x + 1

                    \\* Some step.
                    \\* @type: Bool;
                    Next == Up

                    \\* Every behavior.
                    \\* @type: Bool;
                    Spec == Init /\\ [][Next]_vars
                    ====
                    """);
              },
              "no system module refines ToyOther"),
          new Case(
              "a missing inductive invariant",
              f -> f.inductive.clear(),
              "names no inductive invariant for Toy"),
          new Case(
              "a stale inductive invariant",
              f -> f.inductive.put("ToySpec", "Init"),
              "Policy.INDUCTIVE_INVARIANTS maps ToySpec"),
          new Case(
              "a passing model without Refinement",
              f -> f.replace("tests/MCToy.cfg", "PROPERTIES Refinement Done", "PROPERTIES Done"),
              "checks PROPERTY Refinement"),
          new Case(
              "a passing model without the inductive invariant",
              f -> f.inductive.put("Toy", "Init"),
              "the inductive invariant"),
          new Case(
              "a stale library entry",
              f -> f.standard.add("Sequences"),
              "no owned module loads library module Sequences"),
          new Case(
              "a module named like a library module",
              f -> {
                f.modules.put("Sequences", Role.SPECIFICATION);
                f.put("src/Sequences.tla", "---- MODULE Sequences ----\n====\n");
              },
              "has the name of a library module"),
          new Case(
              "a listed configuration without a file",
              f -> f.violations.add(new Violation("Ghost", "MCToy")),
              "is listed but missing"),
          new Case(
              "a configuration of a non-model module",
              f -> {
                f.violations.add(new Violation("MCToyGhost", "Toy"));
                f.put("tests/MCToyGhost.cfg", "SPECIFICATION Spec\n");
              },
              "which is not a MODEL module"),
          keyword("NEXT", "NEXT Next"),
          keyword("ACTION_CONSTRAINT", "ACTION_CONSTRAINT Up"),
          keyword("ALIAS", "ALIAS vars"),
          keyword("POSTCONDITION", "POSTCONDITION TypeOK"),
          keyword("_PERIODIC", "_PERIODIC TypeOK"),
          keyword("_RL_REWARD", "_RL_REWARD TypeOK"),
          keyword("_POSSIBLE", "_POSSIBLE TypeOK"),
          new Case(
              "a module-scoped CONSTANT",
              f -> f.replace("tests/MCToy.cfg", "    Limit = 2\n", "    Limit = [Toy] 2\n"),
              "a module-scoped CONSTANT is not allowed"),
          new Case(
              "a module-scoped override",
              f ->
                  f.replace(
                      "tests/MCToyPast.cfg", "    Up <- UpPast\n", "    Up <- [Toy] UpPast\n"),
              "a module-scoped override is not allowed"),
          new Case(
              "a SPECIFICATION other than Spec",
              f ->
                  f.replace(
                      "tests/MCToy.cfg", "SPECIFICATION Spec\n", "SPECIFICATION UnfairSpec\n"),
              "SPECIFICATION must be Spec"),
          new Case(
              "a passing model that checks nothing",
              f ->
                  f.replace(
                      "tests/MCToy.cfg", "INVARIANT TypeOK\nPROPERTIES Refinement Done\n", ""),
              "the model checks no invariant or property"),
          new Case(
              "an Init that is not a state predicate",
              f -> {
                f.replace("src/Toy.tla", "Init == x = 0", "Init == x = 0 /\\ x' = 0");
                f.replace(
                    "tests/MCToy.tla",
                    "UnfairSpec == Init /\\ [][Next]_vars",
                    "UnfairSpec == x = 0 /\\ [][Next]_vars");
                f.replace(
                    "src/Toy.tla",
                    "Spec == Init /\\ [][Next]_vars",
                    "Spec == x = 0 /\\ [][Next]_vars");
              },
              "Init must be a state predicate"),
          new Case(
              "a Next that is not an action",
              f -> {
                f.replace("src/Toy.tla", "Next == Up", "Next == <>(x = Limit)");
                f.replace("src/Toy.tla", "[][Next]_vars", "[][Up]_vars");
                f.replace("tests/MCToy.tla", "[][Next]_vars", "[][Up]_vars");
                f.replace("src/ToyProofs.tla", "[Next]_vars", "[Up]_vars");
              },
              "Next must be an action"),
          new Case(
              "a model module that extends no specification or system",
              f -> f.put("tests/MCToy.tla", "---- MODULE MCToy ----\nEXTENDS Naturals\n====\n"),
              "a model module extends exactly one specification or system module"),
          new Case(
              "a system that loads a proof module",
              f -> {
                f.modules.put("Lemmas", Role.PROOFS);
                f.put("src/Lemmas.tla", "---- MODULE Lemmas ----\n====\n");
                f.replace("src/Toy.tla", "EXTENDS Naturals", "EXTENDS Naturals, Lemmas");
              },
              "may not load Lemmas"),
          new Case(
              "a property without a theorem",
              f ->
                  f.replace(
                      "src/ToyProofs.tla",
                      "THEOREM Finishes == Spec => Done\n    BY PTL DEF Spec, Done\n",
                      ""),
              "no theorem proves Spec => Done"),
          new Case(
              "a theorem about an instance with substitutions",
              f -> {
                f.replace(
                    "src/ToyProofs.tla",
                    "\\* The type holds.\n",
                    """
                    \\* The toy with a fixed limit.
                    Fixed == INSTANCE Toy WITH Limit <- 7

                    \\* The type holds.
                    """);
                f.replace(
                    "src/ToyProofs.tla",
                    "THEOREM TypeCorrect == Spec => []TypeOK\n",
                    "THEOREM TypeCorrect == Fixed!Spec => []Fixed!TypeOK\n");
              },
              "no theorem proves Spec => []TypeOK"),
          new Case(
              "fairness of a quantified action outside its range",
              f -> withSizes(f, "WF_vars(By(0))"),
              "may conjoin only"),
          new Case(
              "fairness over a wider range than Next's",
              f -> withSizes(f, "\\A n \\in Nat : WF_vars(By(n))"),
              "may conjoin only"),
          new Case(
              "fairness over a range that is not a constant or a definition",
              f -> withSizes(f, "\\A n \\in {1} : WF_vars(By(n))"),
              "may conjoin only"),
          new Case(
              "fairness of every step Next takes",
              f -> withSizes(f, "(\\A n \\in Sizes : WF_vars(By(n))) /\\ WF_vars(Next)"),
              ""),
          new Case(
              "a mutant of the formula it checks",
              f ->
                  f.replace("tests/MCToyPast.cfg", "    Up <- UpPast\n", "    TypeOK <- NotDone\n"),
              "so TLC finds a broken design"),
          new Case(
              "a mutant of a definition Spec does not use",
              f -> f.replace("tests/MCToyPast.cfg", "    Up <- UpPast\n", "    Done <- NotDone\n"),
              "so TLC finds a broken design"),
          new Case(
              "a mutant of a definition the checked formula uses",
              f -> {
                f.replace(
                    "src/Toy.tla",
                    "\\* The count stays in range.\n",
                    """
                    \\* The values of the count.
                    \\* @type: Set(Int);
                    Range == 0 .. Limit

                    \\* The count stays in range.
                    """);
                f.replace("src/Toy.tla", "TypeOK == x \\in 0 .. Limit", "TypeOK == x \\in Range");
                f.replace(
                    "src/Toy.tla",
                    "Up == x < Limit /\\ x' = x + 1",
                    "Up == x < Limit /\\ x' = x + 1 /\\ x' \\in Range");
                f.replace(
                    "tests/MCToy.tla",
                    "\\* Up past the limit.\n",
                    """
                    \\* More values.
                    \\* @type: Set(Int);
                    Wide == 0 .. Limit + 1

                    \\* Up past the limit.
                    """);
                f.replace("tests/MCToyPast.cfg", "    Up <- UpPast\n", "    Range <- Wide\n");
              },
              "so TLC finds a broken design"),
          new Case(
              "a mutant that checks an undefined name",
              f -> f.replace("tests/MCToyPast.cfg", "INVARIANT TypeOK", "INVARIANT Typo"),
              "Typo is not a definition of MCToy"),
          new Case(
              "a mutant that checks a model-module formula",
              f -> f.replace("tests/MCToyPast.cfg", "INVARIANT TypeOK", "INVARIANT NotDone"),
              "replaces one system definition"),
          new Case(
              "CHOOSE in an INSTANCE substitution",
              f ->
                  f.replace(
                      "src/Toy.tla",
                      "Contract == INSTANCE ToySpec",
                      "Contract == INSTANCE ToySpec WITH x <- CHOOSE v \\in 0 .. Limit : v = x"),
              "CHOOSE; TLC checks only"),
          new Case(
              "an unnamed INSTANCE",
              f ->
                  f.replace(
                      "tests/MCToy.tla",
                      "UnfairSpec == Init /\\ [][Next]_vars\n",
                      "UnfairSpec == Init /\\ [][Next]_vars\n\nINSTANCE Naturals\n"),
              "unnamed INSTANCE"),
          new Case(
              "a library module loaded from the project",
              f -> f.put("src/Naturals.tla", "---- MODULE Naturals ----\n====\n"),
              "SANY loaded module Naturals from src/Naturals.tla"),
          new Case(
              "a configuration listed twice",
              f -> f.violations.add(new Violation("MCToyDone", "MCToy")),
              "is listed twice"),
          new Case(
              "a model that expects no states",
              f -> f.models.set(0, new Model("MCToy", "MCToy", 0, 3)),
              "must expect a positive number of states"),
          new Case(
              "a Zenon pragma",
              f ->
                  f.replace(
                      "src/ToyProofs.tla",
                      "BY LimitIsNat DEF Init, TypeOK",
                      "BY LimitIsNat, Zenon DEF Init, TypeOK"),
              "TLAPS pragma Zenon is not allowed"),
          new Case(
              "a companion that cites a library without a companion",
              f -> {
                f.library.put("LibA", "---- MODULE LibA ----\nTHEOREM A == TRUE\n====\n");
                f.library.put(
                    "LibA_proofs",
                    """
                    ---- MODULE LibA_proofs ----
                    EXTENDS LibB
                    THEOREM A == TRUE
                      BY B
                    ====
                    """);
                f.library.put("LibB", "---- MODULE LibB ----\nTHEOREM B == TRUE\n====\n");
                f.replace("src/ToyProofs.tla", "EXTENDS Toy, TLAPS", "EXTENDS Toy, TLAPS, LibA");
                f.replace("src/ToyProofs.tla", "    OBVIOUS\n", "    BY A\n");
              },
              "cites theorem B of LibB"),
          new Case(
              "fairness of another instance's copy of a step Next takes",
              f -> {
                f.replace(
                    "src/Toy.tla",
                    "\\* Some step.\n",
                    """
                    \\* One copy of the contract.
                    One == INSTANCE ToySpec

                    \\* Another copy of the contract.
                    Two == INSTANCE ToySpec WITH x <- x + 0

                    \\* Some step.
                    """);
                f.replace("src/Toy.tla", "Next == Up", "Next == Up \\/ One!Up");
                f.replace("src/Toy.tla", "/\\ WF_vars(Up)", "/\\ WF_vars(Up) /\\ WF_vars(Two!Up)");
              },
              "may conjoin only"),
          new Case(
              "fairness of an instance's step that Next takes",
              f -> {
                f.replace(
                    "src/Toy.tla",
                    "\\* Some step.\n",
                    """
                    \\* One copy of the contract.
                    One == INSTANCE ToySpec

                    \\* Another copy of the contract.
                    Two == INSTANCE ToySpec WITH x <- x + 0

                    \\* Some step.
                    """);
                f.replace("src/Toy.tla", "Next == Up", "Next == Up \\/ One!Up \\/ Two!Up");
                f.replace("src/Toy.tla", "/\\ WF_vars(Up)", "/\\ WF_vars(Up) /\\ WF_vars(One!Up)");
              },
              ""),
          new Case(
              "fairness over a range of state level",
              f -> {
                withSizes(f, "\\A n \\in Sizes : WF_vars(By(n))");
                f.replace("src/Toy.tla", "Sizes == {1}", "Sizes == {x - x + 1}");
              },
              "may conjoin only"),
          new Case(
              "fairness in a named definition and under one quantifier",
              f -> {
                withSizes(f, "Fairness");
                f.replace(
                    "src/Toy.tla",
                    "\\* Every behavior, with fairness.\n",
                    """
                    \\* Fairness of every step.
                    \\* @type: Bool;
                    Fairness ==
                        /\\ \\A n \\in Sizes : WF_vars(By(n)) /\\ SF_vars(By(n))
                        /\\ WF_vars(Next)

                    \\* Every behavior, with fairness.
                    """);
              },
              ""),
          new Case(
              "CHOOSE inside a LAMBDA",
              f -> {
                f.replace(
                    "src/Toy.tla",
                    "\\* The count stays in range.\n",
                    """
                    \\* Whether an operator holds of the count.
                    \\* @type: (Int => Bool) => Bool;
                    Holds(P(_)) == P(x)

                    \\* The count stays in range.
                    """);
                f.replace(
                    "src/Toy.tla",
                    "TypeOK == x \\in 0 .. Limit",
                    "TypeOK == Holds(LAMBDA v : v = CHOOSE w \\in 0 .. Limit : w = v)");
              },
              "CHOOSE; TLC checks only"),
          new Case(
              "a definition used only as an operator argument",
              f -> {
                f.replace(
                    "src/Toy.tla",
                    "\\* The count stays in range.\n",
                    """
                    \\* Whether an operator holds of the count.
                    \\* @type: (Int => Bool) => Bool;
                    Holds(P(_)) == P(x)

                    \\* Whether a value is in range.
                    \\* @type: Int => Bool;
                    InRange(v) == v \\in 0 .. Limit

                    \\* The count stays in range.
                    """);
                f.replace("src/Toy.tla", "TypeOK == x \\in 0 .. Limit", "TypeOK == Holds(InRange)");
              },
              ""));

  /// A case that adds a configuration keyword outside the allowlist to the passing model.
  ///
  /// @param keyword the keyword
  /// @param line the configuration line that uses it
  /// @return the case
  private static Case keyword(String keyword, String line) {
    return new Case(
        "a configuration with " + keyword,
        f ->
            f.replace(
                "tests/MCToy.cfg", "SPECIFICATION Spec\n", "SPECIFICATION Spec\n" + line + "\n"),
        keyword + " is not allowed");
  }

  /// Gives the toy a quantified action that Next takes, and conjoins fairness to Spec.
  ///
  /// @param f the fixture
  /// @param fairness the fairness conjunct
  private static void withSizes(Fixture f, String fairness) {
    f.replace(
        "src/Toy.tla",
        "\\* Some step.\n",
        """
        \\* The sizes of a step.
        \\* @type: Set(Int);
        Sizes == {1}

        \\* A step of a given size, up to the limit.
        \\* @type: (Int) => Bool;
        By(n) == x + n <= Limit /\\ x' = x + n

        \\* Some step.
        """);
    f.replace("src/Toy.tla", "Next == Up", "Next == Up \\/ \\E n \\in Sizes : By(n)");
    f.replace("src/Toy.tla", "/\\ WF_vars(Up)", "/\\ WF_vars(Up) /\\ " + fairness);
  }

  /// Text rule inputs and the finding each must cause; an empty expectation means none.
  private static final Map<String, String> TEXT =
      Map.ofEntries(
          Map.entry("ok\n", ""),
          Map.entry("", "empty file"),
          Map.entry("a\tb\n", "tab"),
          Map.entry("a\r\n", "carriage return"),
          Map.entry("a \n", "trailing whitespace"),
          Map.entry("x" + (char) 0xe9 + "\n", "non-ASCII"),
          Map.entry("a" + (char) 1 + "\n", "control character"),
          Map.entry("abcdefghijk\n", "wrap it at 10"),
          Map.entry("a", "no final newline"),
          Map.entry("a\n\n", "blank lines at the end"));

  /// Runs every self-test.
  ///
  /// @param tlaps the TLAPS library directory
  /// @return the exit status: 0 when every test passes
  /// @throws IOException if a fixture cannot be written
  static int run(Path tlaps) throws IOException {
    var results = new Results();
    control(tlaps, results);
    for (Case c : CASES) {
      var fixture = new Fixture();
      c.change().accept(fixture);
      expect(c.name(), audit(fixture, tlaps), c.expected(), results);
    }
    // SANY keeps global state between parses, so the control runs again after the cases.
    control(tlaps, results);
    text(results);
    tlc(results);
    apalache(results);
    roles(results);
    for (String failure : results.failures) {
      Output.OUT.println("self-test: " + failure);
    }
    if (results.failures.isEmpty()) {
      Output.OUT.println("self-test: " + results.checks + " checks passed");
      return 0;
    }
    Output.OUT.println(
        "self-test: " + results.failures.size() + " of " + results.checks + " checks failed");
    return 1;
  }

  /// Checks that the compliant fixture has no findings.
  ///
  /// @param tlaps the TLAPS library directory
  /// @param results where to record the check
  /// @throws IOException if the fixture cannot be written
  private static void control(Path tlaps, Results results) throws IOException {
    expect("the compliant fixture", audit(new Fixture(), tlaps), "", results);
  }

  /// Runs the source audit on a fixture in a temporary directory.
  ///
  /// @param fixture the fixture
  /// @param tlaps the TLAPS library directory
  /// @return the findings
  /// @throws IOException if the fixture cannot be written
  private static List<Finding> audit(Fixture fixture, Path tlaps) throws IOException {
    Path root = Files.createTempDirectory("tla-self-test");
    try {
      return Source.audit(fixture.write(root, tlaps)).findings();
    } finally {
      Processes.delete(root);
    }
  }

  /// Checks the text rules.
  ///
  /// @param results where to record the checks
  private static void text(Results results) {
    for (Map.Entry<String, String> input : TEXT.entrySet()) {
      List<Finding> findings =
          Text.check("input", input.getKey().getBytes(StandardCharsets.ISO_8859_1), 10);
      expect("text rule on " + input.getKey().strip(), findings, input.getValue(), results);
    }
  }

  /// The role pairs a module may load: the loading module's role, then the loaded module's.
  private static final Set<List<Role>> LOADS =
      Set.of(
          List.of(Role.SPECIFICATION, Role.SPECIFICATION),
          List.of(Role.SYSTEM, Role.SPECIFICATION),
          List.of(Role.SYSTEM, Role.SYSTEM),
          List.of(Role.PROOFS, Role.SPECIFICATION),
          List.of(Role.PROOFS, Role.SYSTEM),
          List.of(Role.PROOFS, Role.PROOFS),
          List.of(Role.MODEL, Role.SPECIFICATION),
          List.of(Role.MODEL, Role.SYSTEM),
          List.of(Role.MODEL, Role.MODEL));

  /// Checks which roles may load which. Only a misplaced file could let a module load one its role
  /// forbids, since each role's directory is on the search path of the roles that may load it, so
  /// the table is checked directly.
  ///
  /// @param results where to record the checks
  private static void roles(Results results) {
    for (Role role : Role.values()) {
      for (Role other : Role.values()) {
        boolean expected = LOADS.contains(List.of(role, other));
        results.check(
            Rules.mayLoad(role, other) == expected,
            "a "
                + role
                + " module "
                + (expected ? "may" : "may not")
                + " load a "
                + other
                + " module");
      }
    }
  }

  /// One TLC tool-mode message.
  ///
  /// @param code the message code
  /// @param level the message class
  /// @param text the message text
  /// @return the message as TLC prints it
  private static String message(int code, int level, String text) {
    return "@!@!@STARTMSG "
        + code
        + ":"
        + level
        + " @!@!@\n"
        + text
        + "\n@!@!@ENDMSG "
        + code
        + " @!@!@\n";
  }

  /// Checks the TLC output checks on synthetic output.
  ///
  /// @param results where to record the checks
  private static void tlc(Results results) {
    var model = new Model("MCToy", "MCToy", 3, 2);
    String action = message(2772, 0, "<Up line 1, col 1 to line 1, col 2 of module Toy>: 2:3");
    String expression = message(2221, 0, "  |line 2, col 3 to line 2, col 9 of module Toy: 3");
    String success =
        message(2193, 0, "Model checking completed. No error has been found.")
            + message(
                2199, 0, "4 states generated, 3 distinct states found, 0 states left on queue.")
            + message(2194, 0, "The depth of the complete state graph search is 2.");
    String covered = success + action + expression;
    passing("a passing run", model, 0, covered, "", results);
    passing("an exit code", model, 1, covered, "TLC exited 1", results);
    passing("a state count", new Model("MCToy", "MCToy", 4, 2), 0, covered, "expects 4", results);
    passing(
        "a warning", model, 0, covered + message(2259, 3, "hint"), "TLC reported 2259", results);
    passing("no success", model, 0, action + expression, "did not report", results);
    passing("no action coverage", model, 0, success + expression, "no action coverage", results);
    passing(
        "no expression coverage", model, 0, success + action, "no expression coverage", results);
    passing(
        "an action that finds only states other actions find",
        model,
        0,
        success
            + expression
            + message(2772, 0, "<Up line 1, col 1 to line 1, col 2 of module Toy>: 0:3"),
        "",
        results);
    passing(
        "an action no model takes",
        model,
        0,
        success
            + expression
            + message(2772, 0, "<Up line 1, col 1 to line 1, col 2 of module Toy>: 0:0"),
        "no model takes this action",
        results);
    passing(
        "an expression no model evaluates",
        model,
        0,
        covered + message(2775, 0, "  ||line 4, col 3 to line 4, col 9 of module Toy: 0:0"),
        "no model evaluates",
        results);
    String invariant =
        message(2110, 1, "Invariant NotDone is violated.")
            + message(2121, 1, "The behavior up to this point is:")
            + message(2217, 4, "1: <Initial predicate>");
    violating("an invariant violation", 12, invariant, "", results);
    violating(
        "a liveness violation",
        13,
        message(2116, 1, "Temporal property Done was violated.")
            + message(2264, 1, "The following behavior constitutes a counter-example:")
            + message(2259, 3, "The stuttering counterexample above may be caused by"),
        "",
        results);
    violating("a wrong exit code", 13, invariant, "a violation exits 12", results);
    violating("no violation", 0, success, "0 violations", results);
    violating("a deadlock", 11, invariant + message(2114, 1, "Deadlock reached."), "2114", results);
  }

  /// Checks the Apalache output check and the configurations it generates on synthetic inputs.
  ///
  /// @param results where to record the checks
  private static void apalache(Results results) {
    List<String> expected = Symbolic.expectations("TypeOK", List.of("TypeOK"));
    String clean =
        """
          > Set the initialization predicate to TypeOK
          > Set the transition predicate to Next
          > Set an invariant to TypeOK
        The outcome is: NoError
        """;
    apalacheRun("a clean run", 0, clean, "", expected, "", results);
    apalacheRun(
        "an initial predicate Apalache replaced",
        0,
        clean.replace("predicate to TypeOK", "predicate to Init"),
        "",
        expected,
        "Set the initialization predicate to TypeOK",
        results);
    apalacheRun(
        "an invariant Apalache did not check",
        0,
        clean.replace("  > Set an invariant to TypeOK\n", ""),
        "",
        expected,
        "Set an invariant to TypeOK",
        results);
    apalacheRun(
        "an invariant with a longer name",
        0,
        clean.replace("invariant to TypeOK", "invariant to TypeOKStrong"),
        "",
        expected,
        "Set an invariant to TypeOK",
        results);
    apalacheRun(
        "a counterexample",
        12,
        clean.replace("NoError", "Error"),
        "",
        expected,
        "exited 12",
        results);
    apalacheRun("no outcome", 0, "", "", List.of(Symbolic.TYPES_OK), "Type checker [OK]", results);
    List<String> solved = new ArrayList<>(expected);
    solved.add(Symbolic.solverContext("cvc5"));
    apalacheRun(
        "a solver context in the detailed log",
        0,
        clean,
        "Creating CVC5 solver context",
        solved,
        "",
        results);
    apalacheRun(
        "a solver Apalache did not use",
        0,
        clean,
        "Creating Z3 solver context",
        solved,
        "Creating CVC5 solver context",
        results);
    String generated =
        Symbolic.configuration("MCToy", List.of("Limit = 2", "Steps = {1, 2}"), "TypeOK", "Safe");
    String want =
        """
        \\* Generated by the audit from MCToy.cfg.
        CONSTANTS
          Limit = 2
          Steps = {1, 2}

        INIT TypeOK
        NEXT Next
        INVARIANT Safe
        """;
    results.check(
        generated.equals(want), "generated configuration: expected\n" + want + "got\n" + generated);
  }

  /// Checks the Apalache output check on one input.
  ///
  /// @param name the test's name
  /// @param exit Apalache's exit code
  /// @param output Apalache's output
  /// @param logs Apalache's detailed log
  /// @param lines the lines the output or the detailed log must contain
  /// @param expected text a finding must contain, or empty for no findings
  /// @param results where to record the checks
  private static void apalacheRun(
      String name,
      int exit,
      String output,
      String logs,
      List<String> lines,
      String expected,
      Results results) {
    expect(
        "Apalache check of " + name,
        Symbolic.verdict("run", List.of("check"), new Processes.Result(exit, output), logs, lines)
            .stream()
            .toList(),
        expected,
        results);
  }

  /// Checks the passing-model output check on one input.
  ///
  /// @param name the test's name
  /// @param model the model
  /// @param exit TLC's exit code
  /// @param output TLC's output
  /// @param expected text a finding must contain, or empty for no findings
  /// @param results where to record the checks
  private static void passing(
      String name, Model model, int exit, String output, String expected, Results results) {
    var coverage = new Models.Coverage();
    List<Finding> findings =
        new ArrayList<>(Models.passing("run", model, new Processes.Result(exit, output), coverage));
    var project =
        new Project(
            Path.of("").toAbsolutePath(),
            Path.of(""),
            Map.of("Toy", Role.SYSTEM),
            new Libraries(Set.of(), Set.of()),
            List.of(),
            List.of(),
            Map.of(),
            Set.of());
    findings.addAll(Models.covered(project, coverage));
    expect("TLC check of " + name, findings, expected, results);
  }

  /// Checks the violation-model output check on one input.
  ///
  /// @param name the test's name
  /// @param exit TLC's exit code
  /// @param output TLC's output
  /// @param expected text a finding must contain, or empty for no findings
  /// @param results where to record the checks
  private static void violating(
      String name, int exit, String output, String expected, Results results) {
    expect(
        "TLC check of " + name,
        Models.violating("run", new Processes.Result(exit, output)),
        expected,
        results);
  }

  /// Compares findings with an expectation.
  ///
  /// @param name the test's name
  /// @param findings the findings
  /// @param expected text a finding must contain, or empty for no findings
  /// @param results where to record the checks
  private static void expect(
      String name, List<Finding> findings, String expected, Results results) {
    boolean passed =
        expected.isEmpty()
            ? findings.isEmpty()
            : findings.stream().anyMatch(finding -> finding.message().contains(expected));
    results.check(passed, name + ": expected \"" + expected + "\", got " + findings);
  }
}
