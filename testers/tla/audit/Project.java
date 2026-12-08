package audit;

import java.nio.file.Path;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;
import org.jspecify.annotations.NullMarked;

/// The audit's view of one project: its files and its policy. The real project comes from {@link
/// Policy}; the self-test builds small ones.
///
/// @param root the project directory, which holds `src` and `tests`
/// @param tlapsLibrary the TLAPS library directory that `tlapm --where` prints
/// @param modules owned modules and their roles
/// @param libraries library modules owned modules may load
/// @param models models TLC must check exhaustively
/// @param violations models whose one invariant or property TLC must find violated
/// @param inductiveInvariants the inductive invariant of each module a passing model checks
/// @param chooseExceptions definitions that may use CHOOSE, as "Module!Definition"
@NullMarked
record Project(
    Path root,
    Path tlapsLibrary,
    Map<String, Role> modules,
    Libraries libraries,
    List<Model> models,
    List<Violation> violations,
    Map<String, String> inductiveInvariants,
    Set<String> chooseExceptions) {
  /// Copies every collection, so the record cannot change once it is made.
  ///
  /// @param root the project directory, which holds `src` and `tests`
  /// @param tlapsLibrary the TLAPS library directory that `tlapm --where` prints
  /// @param modules owned modules and their roles
  /// @param libraries library modules owned modules may load
  /// @param models models TLC must check exhaustively
  /// @param violations models whose one invariant or property TLC must find violated
  /// @param inductiveInvariants the inductive invariant of each module a passing model checks
  /// @param chooseExceptions definitions that may use CHOOSE, as "Module!Definition"
  Project(
      Path root,
      Path tlapsLibrary,
      Map<String, Role> modules,
      Libraries libraries,
      List<Model> models,
      List<Violation> violations,
      Map<String, String> inductiveInvariants,
      Set<String> chooseExceptions) {
    this.root = root;
    this.tlapsLibrary = tlapsLibrary;
    this.modules = Collections.unmodifiableSortedMap(new TreeMap<>(modules));
    this.libraries = libraries;
    this.models = List.copyOf(models);
    this.violations = List.copyOf(violations);
    this.inductiveInvariants =
        Collections.unmodifiableSortedMap(new TreeMap<>(inductiveInvariants));
    this.chooseExceptions = Collections.unmodifiableSortedSet(new TreeSet<>(chooseExceptions));
  }

  /// The longest line a module or configuration may have: the formatter's target width.
  static final int TLA_LINE_LENGTH = 80;

  /// The longest line the audit's own source may have: google-java-format's width.
  static final int JAVA_LINE_LENGTH = 100;

  /// The directory of specification, system, and proof modules.
  ///
  /// @return `src` under the project root
  Path src() {
    return root.resolve("src");
  }

  /// The directory of model modules and TLC configurations.
  ///
  /// @return `tests` under the project root
  Path tests() {
    return root.resolve("tests");
  }

  /// The file that holds an owned module: model modules live in `tests`, the rest in `src`.
  ///
  /// @param module an owned module's name
  /// @return the module's file
  Path moduleFile(String module) {
    return (modules.get(module) == Role.MODEL ? tests() : src()).resolve(module + ".tla");
  }

  /// The TLC configuration file of a model.
  ///
  /// @param config the configuration's name
  /// @return the configuration's file in `tests`
  Path configFile(String config) {
    return tests().resolve(config + ".cfg");
  }

  /// The directories the tools search for the modules an owned module imports. TLC and the
  /// formatter see `src`, and `tests` for models; TLAPS sees `src` and its own library. Each module
  /// is parsed with exactly the directories of the tool that reads it.
  ///
  /// @param module an owned module's name
  /// @return the directories to search, in order
  List<Path> searchPath(String module) {
    Role role =
        Objects.requireNonNull(modules.get(module), () -> module + " is not an owned module");
    return switch (role) {
      case PROOFS -> List.of(src(), tlapsLibrary);
      case MODEL -> List.of(tests(), src());
      case SPECIFICATION, SYSTEM -> List.of(src());
    };
  }

  /// The owned modules with one of the given roles, in name order.
  ///
  /// @param roles the roles to select
  /// @return the selected module names
  List<String> modulesWith(Set<Role> roles) {
    return modules.entrySet().stream()
        .filter(entry -> roles.contains(entry.getValue()))
        .map(Map.Entry::getKey)
        .sorted()
        .toList();
  }

  /// A path relative to the project root, for findings.
  ///
  /// @param path a path under the project root
  /// @return the relative path
  String relative(Path path) {
    return root.relativize(path.toAbsolutePath()).toString();
  }
}
