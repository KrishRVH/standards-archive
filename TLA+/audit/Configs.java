package audit;

import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Hashtable;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.TreeMap;
import org.jspecify.annotations.NullMarked;
import org.jspecify.annotations.Nullable;
import tlc2.tool.impl.ModelConfig;
import tlc2.util.Vect;
import util.SimpleFilenameToStream;

/// Reads TLC configuration files with TLC's own parser, and allows only the plain keywords.
@NullMarked
final class Configs {
  /// Not instantiable.
  private Configs() {}

  /// What a configuration checks.
  ///
  /// @param constants each constant assignment, as `name = value` with the value as TLC parsed it
  /// @param spec the SPECIFICATION name
  /// @param invariants the INVARIANT names
  /// @param properties the PROPERTY names
  /// @param overrides each overridden definition and the definition that replaces it
  record Config(
      List<String> constants,
      String spec,
      List<String> invariants,
      List<String> properties,
      Map<String, String> overrides) {
    /// Copies every collection, so the record cannot change once it is made.
    ///
    /// @param constants each constant assignment, as `name = value` with the value as TLC parsed it
    /// @param spec the SPECIFICATION name
    /// @param invariants the INVARIANT names
    /// @param properties the PROPERTY names
    /// @param overrides each overridden definition and the definition that replaces it
    Config(
        List<String> constants,
        String spec,
        List<String> invariants,
        List<String> properties,
        Map<String, String> overrides) {
      this.constants = List.copyOf(constants);
      this.spec = spec;
      this.invariants = List.copyOf(invariants);
      this.properties = List.copyOf(properties);
      this.overrides = Collections.unmodifiableSortedMap(new TreeMap<>(overrides));
    }
  }

  /// Reads one configuration and checks it uses only CONSTANT, SPECIFICATION, INVARIANT, and
  /// PROPERTY, with constant assignments and definition overrides.
  ///
  /// @param project the project
  /// @param file the configuration file
  /// @param findings where to add findings
  /// @return the configuration, or empty when TLC cannot parse it
  static Optional<Config> read(Project project, Path file, List<Finding> findings) {
    String where = project.relative(file);
    var config =
        new ModelConfig(
            file.toString(),
            new SimpleFilenameToStream(
                new String[] {project.tests().toString(), project.src().toString()}));
    try {
      config.parse();
    } catch (RuntimeException e) {
      findings.add(new Finding(where, "TLC cannot parse the configuration: " + e.getMessage()));
      return Optional.empty();
    }
    forbid(where, set(config.getInit()), "INIT", findings);
    forbid(where, set(config.getNext()), "NEXT", findings);
    forbid(where, !names(config.getConstraints()).isEmpty(), "CONSTRAINT", findings);
    forbid(where, !names(config.getActionConstraints()).isEmpty(), "ACTION_CONSTRAINT", findings);
    forbid(where, set(config.getSymmetry()), "SYMMETRY", findings);
    forbid(where, set(config.getView()), "VIEW", findings);
    forbid(where, set(config.getAlias()), "ALIAS", findings);
    forbid(where, !names(config.getPostConditions()).isEmpty(), "POSTCONDITION", findings);
    forbid(where, set(config.getPeriodic()), "_PERIODIC", findings);
    forbid(where, set(config.getRLReward()), "_RL_REWARD", findings);
    forbid(where, !names(config.getPossible()).isEmpty(), "_POSSIBLE", findings);
    forbid(where, !config.getCheckDeadlock(), "CHECK_DEADLOCK FALSE", findings);
    forbid(where, !empty(config.getModConstants()), "a module-scoped CONSTANT", findings);
    forbid(where, !empty(config.getModOverrides()), "a module-scoped override", findings);
    Hashtable<String, String> overrides = config.getOverrides();
    return Optional.of(
        new Config(
            constants(where, config.getConstants(), findings),
            config.getSpec() == null ? "" : config.getSpec(),
            List.copyOf(names(config.getInvariants())),
            List.copyOf(names(config.getProperties())),
            overrides == null ? Map.of() : Map.copyOf(new TreeMap<>(overrides))));
  }

  /// The constant assignments, each as `name = value`.
  ///
  /// @param where the configuration's location
  /// @param assignments the assignments TLC parsed: each a name, then its value
  /// @param findings where to add a finding for an operator assignment
  /// @return the assignments
  private static List<String> constants(String where, Vect<?> assignments, List<Finding> findings) {
    List<String> out = new ArrayList<>();
    for (int index = 0; index < assignments.size(); index++) {
      var assignment = (Vect<?>) assignments.elementAt(index);
      if (assignment.size() == 2) {
        out.add(assignment.elementAt(0) + " = " + assignment.elementAt(1));
      } else {
        findings.add(
            new Finding(
                where,
                "constant "
                    + assignment.elementAt(0)
                    + " has arguments; a configuration may assign only plain constants"));
      }
    }
    return List.copyOf(out);
  }

  /// Reports a configuration keyword outside the allowlist.
  ///
  /// @param where the configuration's location
  /// @param present whether the configuration uses the keyword
  /// @param keyword the keyword
  /// @param findings where to add the finding
  private static void forbid(
      String where, boolean present, String keyword, List<Finding> findings) {
    if (present) {
      findings.add(
          new Finding(
              where,
              keyword
                  + " is not allowed; a configuration may use only CONSTANT, SPECIFICATION,"
                  + " INVARIANT, and PROPERTY, so every model checks the whole state space of"
                  + " the real specification"));
    }
  }

  /// Whether a string configuration value is set.
  ///
  /// @param value the value TLC parsed, if any
  /// @return whether it is present and not empty
  private static boolean set(@Nullable String value) {
    return value != null && !value.isEmpty();
  }

  /// Whether a table configuration value is empty.
  ///
  /// @param table the table TLC parsed, if any
  /// @return whether it is absent or empty
  private static boolean empty(@Nullable Hashtable<?, ?> table) {
    return table == null || table.isEmpty();
  }

  /// The names in a list configuration value.
  ///
  /// @param vector the list TLC parsed, if any
  /// @return its elements as strings
  private static List<String> names(@Nullable Vect<?> vector) {
    List<String> out = new ArrayList<>();
    if (vector != null) {
      for (int index = 0; index < vector.size(); index++) {
        out.add(String.valueOf(vector.elementAt(index)));
      }
    }
    return out;
  }
}
