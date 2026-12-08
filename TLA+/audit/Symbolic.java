package audit;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.regex.Pattern;
import java.util.stream.Stream;
import org.jspecify.annotations.NullMarked;

/// Runs Apalache, a symbolic model checker with its own front end and an SMT backend: it
/// type-checks every model-checked module, bounded-checks each passing model's invariants to TLC's
/// depth, and proves for each model's constants that the inductive invariant holds initially, is
/// preserved by every step, and implies every invariant the model checks.
@NullMarked
final class Symbolic {
  /// Not instantiable.
  private Symbolic() {}

  /// What Apalache prints when a check finds no counterexample.
  static final String NO_ERROR = "The outcome is: NoError";

  /// What Apalache prints when a module type-checks.
  static final String TYPES_OK = "Type checker [OK]";

  /// The SMT solvers every check runs with: a counterexample from either one is a finding.
  static final List<String> SOLVERS = List.of("z3", "cvc5");

  /// Runs every Apalache check.
  ///
  /// @param project the project
  /// @return the findings
  /// @throws IOException if Apalache cannot run
  /// @throws InterruptedException if the audit is interrupted
  static List<Finding> audit(Project project) throws IOException, InterruptedException {
    List<Finding> findings = new ArrayList<>();
    Source.Result source = Source.audit(project);
    if (!source.findings().isEmpty()) {
      findings.add(new Finding("audit", "the source audit has findings; fix them first"));
      return findings;
    }
    Path scratch = Files.createTempDirectory("tla-apalache");
    try {
      Path stage = Files.createDirectory(scratch.resolve("stage"));
      Path home = Files.createDirectory(scratch.resolve("home"));
      Path temporary = Files.createDirectory(scratch.resolve("tmp"));
      // Apalache searches only the directory of the module it checks, so every module and
      // configuration it needs is staged in one directory.
      var checked = Set.of(Role.SPECIFICATION, Role.SYSTEM, Role.MODEL);
      for (Path file : Source.files(project, checked)) {
        Files.copy(file, stage.resolve(file.getFileName()), StandardCopyOption.COPY_ATTRIBUTES);
      }
      for (Model model : project.models()) {
        Path config = project.configFile(model.config());
        Files.copy(config, stage.resolve(config.getFileName()), StandardCopyOption.COPY_ATTRIBUTES);
      }
      var runner =
          new Runner(
              stage,
              Files.createDirectory(scratch.resolve("out")),
              Map.of(
                  "HOME",
                  home.toString(),
                  "TMPDIR",
                  temporary.toString(),
                  "JVM_ARGS",
                  "-Duser.home=" + home),
              findings);
      for (String module : project.modulesWith(checked)) {
        runner.typecheck(module + ".tla");
      }
      for (Model model : project.models()) {
        String extended = source.modelOf().get(model.module());
        if (extended == null) {
          findings.add(
              new Finding(model.module() + ".tla", "extends no specification or system module"));
        } else {
          models(project, model, extended, runner);
        }
      }
    } finally {
      Processes.delete(scratch);
    }
    return findings;
  }

  /// Runs the bounded and inductive checks of one passing model.
  ///
  /// @param project the project
  /// @param model the model
  /// @param checked the module the model module extends
  /// @param runner the Apalache runner
  /// @throws IOException if Apalache cannot run
  /// @throws InterruptedException if the audit is interrupted
  private static void models(Project project, Model model, String checked, Runner runner)
      throws IOException, InterruptedException {
    String file = model.module() + ".tla";
    List<Finding> unread = new ArrayList<>();
    Optional<Configs.Config> read =
        Configs.read(project, project.configFile(model.config()), unread);
    if (read.isEmpty() || !unread.isEmpty()) {
      runner.findings().add(new Finding(file, "cannot read " + model.config() + ".cfg"));
      return;
    }
    Configs.Config config = read.get();
    // The model's own configuration, to TLC's depth: Init and Next come from its SPECIFICATION.
    runner.check(
        file,
        expectations("Init", config.invariants()),
        List.of("--config=" + model.config() + ".cfg", "--length=" + model.depth()));
    // Apalache takes INIT and NEXT from a configuration file over its command-line options, so
    // each inductive check gets a generated configuration with the model's constants.
    String invariant = project.inductiveInvariants().get(checked);
    if (invariant == null) {
      runner
          .findings()
          .add(
              new Finding(
                  file, checked + " has no inductive invariant in Policy.INDUCTIVE_INVARIANTS"));
      return;
    }
    inductive(runner, file, model, config, "init", "Init", invariant, 0);
    inductive(runner, file, model, config, "step", invariant, invariant, 1);
    for (String other : config.invariants()) {
      if (!other.equals(invariant)) {
        inductive(runner, file, model, config, "implies-" + other, invariant, other, 0);
      }
    }
  }

  /// Runs one inductive check: every state that satisfies an initial predicate, and every state
  /// reached from one in the given number of steps, satisfies an invariant.
  ///
  /// @param runner the Apalache runner
  /// @param file the model module file in the staging directory
  /// @param model the model
  /// @param config the model's configuration
  /// @param name the check's name, for the generated configuration's file name
  /// @param init the initial predicate
  /// @param invariant the invariant
  /// @param length the number of steps
  /// @throws IOException if Apalache cannot run
  /// @throws InterruptedException if the audit is interrupted
  private static void inductive(
      Runner runner,
      String file,
      Model model,
      Configs.Config config,
      String name,
      String init,
      String invariant,
      int length)
      throws IOException, InterruptedException {
    String generated = model.config() + "-" + name + ".cfg";
    Files.writeString(
        runner.stage().resolve(generated),
        configuration(model.config(), config.constants(), init, invariant),
        StandardCharsets.UTF_8);
    runner.check(
        file,
        expectations(init, List.of(invariant)),
        List.of("--config=" + generated, "--length=" + length));
  }

  /// A generated configuration for one inductive check.
  ///
  /// @param source the name of the model's configuration
  /// @param constants the model's constant assignments
  /// @param init the initial predicate
  /// @param invariant the invariant
  /// @return the configuration's text
  static String configuration(
      String source, List<String> constants, String init, String invariant) {
    var text = new StringBuilder();
    text.append("\\* Generated by the audit from ").append(source).append(".cfg.\n");
    text.append("CONSTANTS\n");
    for (String constant : constants) {
      text.append("  ").append(constant).append('\n');
    }
    text.append("\nINIT ").append(init).append("\nNEXT Next\nINVARIANT ").append(invariant);
    return text.append('\n').toString();
  }

  /// The lines a check's output must contain: Apalache names each predicate it checks, so a run
  /// that checks other predicates than the audit asked for fails.
  ///
  /// @param init the initial predicate
  /// @param invariants the invariants
  /// @return the lines
  static List<String> expectations(String init, List<String> invariants) {
    List<String> lines = new ArrayList<>();
    lines.add("Set the initialization predicate to " + init);
    lines.add("Set the transition predicate to Next");
    for (String invariant : invariants) {
      lines.add("Set an invariant to " + invariant);
    }
    lines.add(NO_ERROR);
    return lines;
  }

  /// The line Apalache's detailed log holds when a check uses a solver. Apalache prints nothing
  /// about the solver on standard output.
  ///
  /// @param solver the solver's name, as `--smt-solver` takes it
  /// @return the line
  static String solverContext(String solver) {
    return "Creating " + solver.toUpperCase(Locale.ROOT) + " solver context";
  }

  /// Whether a text holds a line, ending before anything that could continue a TLA+ name, so the
  /// line for an invariant `Inv` does not match a run that checked `InvStrong`.
  ///
  /// @param text the text
  /// @param line the line
  /// @return whether the text holds the line
  private static boolean printed(String text, String line) {
    return Pattern.compile(Pattern.quote(line) + "(?![A-Za-z0-9_])").matcher(text).find();
  }

  /// Checks one Apalache run.
  ///
  /// @param file the module file
  /// @param arguments the subcommand and its options
  /// @param result Apalache's output and exit code
  /// @param logs Apalache's detailed log
  /// @param expected the lines the output or the detailed log must contain
  /// @return a finding when Apalache failed or did not print every expected line
  static Optional<Finding> verdict(
      String file,
      List<String> arguments,
      Processes.Result result,
      String logs,
      List<String> expected) {
    List<String> missing =
        expected.stream()
            .filter(line -> !printed(result.output(), line) && !printed(logs, line))
            .toList();
    if (result.exit() == 0 && missing.isEmpty()) {
      return Optional.empty();
    }
    String output = result.output().strip();
    String tail = output.substring(Math.max(0, output.length() - 2000));
    return Optional.of(
        new Finding(
            file,
            "apalache-mc "
                + String.join(" ", arguments)
                + " exited "
                + result.exit()
                + (missing.isEmpty() ? "" : " without " + missing)
                + ":\n"
                + tail));
  }

  /// Runs Apalache commands in the staging directory and records failures.
  ///
  /// @param stage the staging directory
  /// @param out the directory under which each run writes its logs
  /// @param environment the environment Apalache runs in
  /// @param findings where to add findings
  private record Runner(
      Path stage, Path out, Map<String, String> environment, List<Finding> findings) {

    /// Type-checks one module.
    ///
    /// @param file the module file in the staging directory
    /// @throws IOException if Apalache cannot run
    /// @throws InterruptedException if the audit is interrupted
    void typecheck(String file) throws IOException, InterruptedException {
      run(file, List.of(TYPES_OK), List.of("typecheck"));
    }

    /// Runs one check with every SMT solver.
    ///
    /// @param file the module file in the staging directory
    /// @param expected the lines the output must contain
    /// @param options the check's options
    /// @throws IOException if Apalache cannot run
    /// @throws InterruptedException if the audit is interrupted
    void check(String file, List<String> expected, List<String> options)
        throws IOException, InterruptedException {
      for (String solver : SOLVERS) {
        List<String> arguments = new ArrayList<>();
        arguments.add("check");
        arguments.add("--smt-solver=" + solver);
        arguments.addAll(options);
        List<String> lines = new ArrayList<>(expected);
        lines.add(solverContext(solver));
        run(file, lines, arguments);
      }
    }

    /// Runs one Apalache command with its own log directory.
    ///
    /// @param file the module file in the staging directory
    /// @param expected the lines the output or the detailed log must contain
    /// @param arguments the subcommand and its options
    /// @throws IOException if Apalache cannot run
    /// @throws InterruptedException if the audit is interrupted
    private void run(String file, List<String> expected, List<String> arguments)
        throws IOException, InterruptedException {
      Path logs = Files.createTempDirectory(out, "run");
      List<String> command = new ArrayList<>();
      command.add("apalache-mc");
      command.add(arguments.get(0));
      command.add("--out-dir=" + logs);
      command.addAll(arguments.subList(1, arguments.size()));
      command.add(file);
      Processes.Result result = Processes.run(command, stage, environment);
      verdict(file, arguments, result, detailedLogs(logs), expected).ifPresent(findings::add);
    }
  }

  /// The detailed logs Apalache wrote under a directory.
  ///
  /// @param logs the directory
  /// @return the logs' text, concatenated
  /// @throws IOException if a log cannot be read
  private static String detailedLogs(Path logs) throws IOException {
    var text = new StringBuilder();
    try (Stream<Path> files = Files.walk(logs)) {
      for (Path log : files.filter(path -> path.endsWith("detailed.log")).sorted().toList()) {
        text.append(Files.readString(log, StandardCharsets.UTF_8));
      }
    }
    return text.toString();
  }
}
