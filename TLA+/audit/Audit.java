package audit;

import java.io.IOException;
import java.nio.file.Path;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.stream.Collectors;
import org.jspecify.annotations.NullMarked;

/// The TLA+ standards audit. Each command is one gate step; the gate runs them from the project
/// root through mise, which pins every tool they call.
@NullMarked
public final class Audit {
  /// Not instantiable.
  private Audit() {}

  /// The usage message.
  private static final String USAGE =
      "usage: audit --tlaps DIR format|source|self-test|models|symbolic|library-proofs"
          + "|modules ROLE...";

  /// Runs one audit command and exits with its status.
  ///
  /// @param args `--tlaps DIR`, then the command and its arguments
  /// @throws IOException if a file or tool cannot be read or run
  /// @throws InterruptedException if the audit is interrupted
  public static void main(String[] args) throws IOException, InterruptedException {
    if (args.length < 3 || !args[0].equals("--tlaps")) {
      Output.ERR.println(USAGE);
      System.exit(2);
    }
    Project project = Policy.project(Path.of("").toAbsolutePath(), Path.of(args[1]));
    System.exit(run(project, args[2], List.of(args).subList(3, args.length)));
  }

  /// Runs one audit command.
  ///
  /// @param project the project
  /// @param command the command
  /// @param arguments the command's arguments
  /// @return the exit status
  /// @throws IOException if a file or tool cannot be read or run
  /// @throws InterruptedException if the audit is interrupted
  private static int run(Project project, String command, List<String> arguments)
      throws IOException, InterruptedException {
    return switch (command) {
      case "format" -> Finding.report("format", Text.audit(project));
      case "source" -> Finding.report("source", Source.audit(project).findings());
      case "self-test" -> SelfTest.run(project.tlapsLibrary());
      case "models" -> Finding.report("models", Models.audit(project));
      case "symbolic" -> Finding.report("symbolic", Symbolic.audit(project));
      case "library-proofs" -> libraryProofs(project);
      case "modules" -> modules(project, arguments);
      default -> usage();
    };
  }

  /// Prints the TLAPS library companions the gate must re-prove, or the source findings to standard
  /// error, so a caller that reads the list never takes a finding for a module.
  ///
  /// @param project the project
  /// @return the exit status
  /// @throws IOException if a module cannot be read
  private static int libraryProofs(Project project) throws IOException {
    Source.Result result = Source.audit(project);
    if (!result.findings().isEmpty()) {
      return Finding.report("source", result.findings(), Output.ERR);
    }
    result.companions().forEach(Output.OUT::println);
    return 0;
  }

  /// Prints the module files of the given roles.
  ///
  /// @param project the project
  /// @param arguments role names
  /// @return the exit status
  private static int modules(Project project, List<String> arguments) {
    Set<Role> roles =
        arguments.stream()
            .map(role -> Role.valueOf(role.toUpperCase(Locale.ROOT)))
            .collect(Collectors.toSet());
    if (roles.isEmpty()) {
      return usage();
    }
    Source.files(project, roles).forEach(file -> Output.OUT.println(project.relative(file)));
    return 0;
  }

  /// Prints the usage message.
  ///
  /// @return the exit status for a usage error
  private static int usage() {
    Output.ERR.println(USAGE);
    return 2;
  }
}
