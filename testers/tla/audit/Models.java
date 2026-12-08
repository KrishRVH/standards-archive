package audit;

import com.google.errorprone.annotations.Var;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.jspecify.annotations.NullMarked;

/// Runs TLC on every model and checks its output: each passing model must find exactly the state
/// graph the policy expects under both fingerprint polynomials, some model must take every action
/// and evaluate every expression, and each violation model must find its one violation.
@NullMarked
final class Models {
  /// Not instantiable.
  private Models() {}

  /// The two fingerprint polynomials every passing model runs with.
  static final List<Integer> FINGERPRINTS = List.of(0, 1);

  /// TLC's exit code for an invariant violation.
  static final int SAFETY_VIOLATION = 12;

  /// TLC's exit code for a temporal or action property violation.
  static final int LIVENESS_VIOLATION = 13;

  /// One message in TLC's tool-mode output.
  private static final Pattern MESSAGE =
      Pattern.compile(
          "@!@!@STARTMSG (\\d+):(\\d+) @!@!@\\n(.*?)@!@!@ENDMSG \\1 @!@!@", Pattern.DOTALL);

  /// The final statistics message.
  private static final Pattern STATS =
      Pattern.compile(
          "^([\\d,]+) states generated, ([\\d,]+) distinct states found, ([\\d,]+)"
              + " states left on queue\\.");

  /// The depth message.
  private static final Pattern DEPTH =
      Pattern.compile("^The depth of the complete state graph search is (\\d+)\\.");

  /// Coverage of an action: its location, distinct states found, and states generated.
  private static final Pattern ACTION =
      Pattern.compile(
          "^<(\\S+) (line \\d+, col \\d+ to line \\d+, col \\d+ of module \\S+)>:"
              + " (\\d+):(\\d+)\\s*$");

  /// Coverage of an expression: its location and evaluation count.
  private static final Pattern EXPRESSION =
      Pattern.compile(
          "^\\s*\\|*(line (\\d+), col (\\d+) to line \\d+, col \\d+ of module (\\S+)):"
              + " (\\d+)(:\\d+)?\\s*$");

  /// TLC's class for an error, from tlc2.output.MP.
  private static final int ERROR = 1;

  /// TLC's class for a message that reports a TLC bug.
  private static final int TLC_BUG = 2;

  /// TLC's class for a warning.
  private static final int WARNING = 3;

  /// The messages that report the one violation a violation model expects.
  private static final Set<Integer> VIOLATIONS = Set.of(2107, 2108, 2110, 2112, 2116);

  /// Error-class messages that accompany a violation's trace.
  private static final Set<Integer> TRACE_ERRORS = Set.of(2121, 2264);

  /// The warning TLC adds to a liveness counterexample that ends in stuttering.
  private static final int STUTTERING_HINT = 2259;

  /// One message TLC printed.
  ///
  /// @param code the message code, from tlc2.output.EC
  /// @param level the message class, from tlc2.output.MP
  /// @param text the message text
  record Message(int code, int level, String text) {}

  /// Coverage summed over every passing model.
  ///
  /// @param actions for each action, the distinct states it found and the states it generated
  /// @param expressions for each expression location, how often TLC evaluated it
  record Coverage(Map<String, long[]> actions, Map<String, Long> expressions) {
    /// Creates empty coverage.
    Coverage() {
      this(new TreeMap<>(), new TreeMap<>());
    }
  }

  /// Runs every model.
  ///
  /// @param project the project
  /// @return the findings
  /// @throws IOException if TLC cannot run
  /// @throws InterruptedException if the audit is interrupted
  static List<Finding> audit(Project project) throws IOException, InterruptedException {
    List<Finding> findings = new ArrayList<>();
    var coverage = new Coverage();
    for (Model model : project.models()) {
      for (int fingerprint : FINGERPRINTS) {
        Processes.Result result = tlc(project, model.config(), model.module(), fingerprint);
        String where =
            project.relative(project.configFile(model.config())) + " (fp " + fingerprint + ")";
        findings.addAll(passing(where, model, result, coverage));
      }
    }
    findings.addAll(covered(project, coverage));
    for (Violation violation : project.violations()) {
      Processes.Result result = tlc(project, violation.config(), violation.module(), 0);
      String where = project.relative(project.configFile(violation.config()));
      findings.addAll(violating(where, result));
    }
    return findings;
  }

  /// Runs TLC on one configuration, breadth first with one worker, in a fresh metadata directory
  /// and with a fresh home directory, so no earlier run or user setting can change the result.
  ///
  /// @param project the project
  /// @param config the configuration's name
  /// @param module the model module
  /// @param fingerprint the fingerprint polynomial index
  /// @return TLC's output and exit code
  /// @throws IOException if TLC cannot run
  /// @throws InterruptedException if the audit is interrupted
  static Processes.Result tlc(Project project, String config, String module, int fingerprint)
      throws IOException, InterruptedException {
    Path scratch = Files.createTempDirectory("tla-tlc");
    try {
      Path home = Files.createDirectory(scratch.resolve("home"));
      Path temporary = Files.createDirectory(scratch.resolve("tmp"));
      return Processes.run(
          List.of(
              Processes.java(),
              "-XX:+UseParallelGC",
              "-ea",
              "-Duser.home=" + home,
              "-Djava.io.tmpdir=" + temporary,
              "-DTLA-Library=" + project.src(),
              "-cp",
              tla2tools(),
              "tlc2.TLC",
              "-tool",
              "-workers",
              "1",
              "-fp",
              Integer.toString(fingerprint),
              "-coverage",
              "1",
              "-checkpoint",
              "0",
              "-metadir",
              scratch.resolve("meta").toString(),
              "-noGenerateSpecTE",
              "-config",
              config + ".cfg",
              module),
          project.tests(),
          Map.of());
    } finally {
      Processes.delete(scratch);
    }
  }

  /// The tla2tools.jar the mise environment pins.
  ///
  /// @return its path
  static String tla2tools() {
    String jar = System.getenv("TLA2TOOLS");
    if (jar == null || jar.isEmpty()) {
      throw new IllegalStateException("TLA2TOOLS is not set; run the audit through mise");
    }
    return jar;
  }

  /// Parses TLC's tool-mode output.
  ///
  /// @param output what TLC printed
  /// @return its messages, in order
  static List<Message> messages(String output) {
    List<Message> messages = new ArrayList<>();
    Matcher matcher = MESSAGE.matcher(output);
    while (matcher.find()) {
      messages.add(
          new Message(
              Integer.parseInt(matcher.group(1)),
              Integer.parseInt(matcher.group(2)),
              matcher.group(3).strip()));
    }
    return messages;
  }

  /// Checks the output of a passing model and adds its coverage.
  ///
  /// @param where the configuration's location
  /// @param model the model
  /// @param result TLC's output and exit code
  /// @param coverage the coverage to add to
  /// @return the findings
  static List<Finding> passing(
      String where, Model model, Processes.Result result, Coverage coverage) {
    List<Finding> findings = new ArrayList<>();
    List<Message> messages = messages(result.output());
    if (result.exit() != 0) {
      findings.add(new Finding(where, "TLC exited " + result.exit() + "; it must exit 0"));
    }
    @Var boolean success = false;
    @Var long distinct = -1;
    @Var long queue = -1;
    @Var long depth = -1;
    for (Message message : messages) {
      if (message.level() == ERROR || message.level() == TLC_BUG || message.level() == WARNING) {
        findings.add(new Finding(where, "TLC reported " + message.code() + ": " + message.text()));
      }
      Matcher stats = STATS.matcher(message.text());
      Matcher found = DEPTH.matcher(message.text());
      if (message.code() == 2193) {
        success = true;
      } else if (message.code() == 2199 && stats.find()) {
        distinct = number(stats.group(2));
        queue = number(stats.group(3));
      } else if (message.code() == 2194 && found.find()) {
        depth = number(found.group(1));
      } else if (message.code() == 2772 || message.code() == 2773) {
        action(message.text(), coverage);
      } else if (message.code() == 2221 || message.code() == 2775) {
        expression(message.text(), coverage);
      }
    }
    if (!success) {
      findings.add(new Finding(where, "TLC did not report that model checking completed"));
    }
    if (distinct != model.distinctStates() || depth != model.depth() || queue != 0) {
      findings.add(
          new Finding(
              where,
              "TLC found "
                  + distinct
                  + " distinct states to depth "
                  + depth
                  + " with "
                  + queue
                  + " left on the queue; the policy expects "
                  + model.distinctStates()
                  + " to depth "
                  + model.depth()
                  + " with none left. Update Policy.MODELS only after reviewing why it changed"));
    }
    return findings;
  }

  /// Adds one action coverage message.
  ///
  /// @param text the message text
  /// @param coverage the coverage to add to
  private static void action(String text, Coverage coverage) {
    Matcher matcher = ACTION.matcher(text);
    if (matcher.find()) {
      long[] counts =
          coverage
              .actions()
              .computeIfAbsent(matcher.group(1) + " " + matcher.group(2), key -> new long[2]);
      counts[0] += Long.parseLong(matcher.group(3));
      counts[1] += Long.parseLong(matcher.group(4));
    }
  }

  /// Adds one expression coverage message.
  ///
  /// @param text the message text
  /// @param coverage the coverage to add to
  private static void expression(String text, Coverage coverage) {
    Matcher matcher = EXPRESSION.matcher(text);
    if (matcher.find()) {
      String key = matcher.group(4) + ":" + matcher.group(2) + ":" + matcher.group(3);
      coverage.expressions().merge(key, Long.parseLong(matcher.group(5)), Long::sum);
    }
  }

  /// Checks that some model takes every action in a reachable state and evaluates every expression.
  ///
  /// @param project the project
  /// @param coverage the coverage summed over every passing model
  /// @return the findings
  static List<Finding> covered(Project project, Coverage coverage) {
    List<Finding> findings = new ArrayList<>();
    if (coverage.actions().isEmpty()) {
      findings.add(new Finding("tests", "TLC reported no action coverage"));
    }
    if (coverage.expressions().isEmpty()) {
      findings.add(new Finding("tests", "TLC reported no expression coverage"));
    }
    coverage
        .actions()
        .forEach((action, counts) -> {
          // An action need not find a new state: which action TLC credits with a state depends on
          // the order it tries them, and a terminating specification's last step stutters.
          if (counts[1] == 0) {
            findings.add(
                new Finding(
                    action,
                    "no model takes this action in a reachable state; add a model where it is"
                        + " enabled, or delete it"));
          }
        });
    coverage
        .expressions()
        .forEach((location, count) -> {
          if (count == 0) {
            String module = location.substring(0, location.indexOf(':'));
            String file =
                project.modules().containsKey(module)
                    ? project.relative(project.moduleFile(module))
                    : module;
            findings.add(
                new Finding(
                    file + location.substring(location.indexOf(':')),
                    "no model evaluates this expression; add a model that does, or delete it"));
          }
        });
    return findings;
  }

  /// Checks the output of a violation model: one violation of the expected kind, and nothing else.
  ///
  /// @param where the configuration's location
  /// @param result TLC's output and exit code
  /// @return the findings
  static List<Finding> violating(String where, Processes.Result result) {
    List<Finding> findings = new ArrayList<>();
    List<Message> messages = messages(result.output());
    List<Message> violations =
        messages.stream().filter(message -> VIOLATIONS.contains(message.code())).toList();
    for (Message message : messages) {
      boolean expected =
          VIOLATIONS.contains(message.code())
              || (message.level() == ERROR && TRACE_ERRORS.contains(message.code()))
              || (message.level() == WARNING && message.code() == STUTTERING_HINT);
      if ((message.level() == ERROR || message.level() == TLC_BUG || message.level() == WARNING)
          && !expected) {
        findings.add(new Finding(where, "TLC reported " + message.code() + ": " + message.text()));
      }
    }
    if (violations.size() != 1) {
      findings.add(
          new Finding(
              where,
              "TLC reported "
                  + violations.size()
                  + " violations; the model must break exactly its one invariant or property"));
      return findings;
    }
    int code = violations.get(0).code();
    int expected = code == 2107 || code == 2110 ? SAFETY_VIOLATION : LIVENESS_VIOLATION;
    if (result.exit() != expected) {
      findings.add(
          new Finding(where, "TLC exited " + result.exit() + "; a violation exits " + expected));
    }
    return findings;
  }

  /// Parses a TLC count, which may group digits with commas.
  ///
  /// @param text the count
  /// @return its value
  private static long number(String text) {
    return Long.parseLong(text.replace(",", ""));
  }
}
