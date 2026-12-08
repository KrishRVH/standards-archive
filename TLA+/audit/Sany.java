package audit;

import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;
import java.util.Set;
import org.jspecify.annotations.NullMarked;
import org.jspecify.annotations.Nullable;
import tla2sany.drivers.FrontEndException;
import tla2sany.drivers.SANY;
import tla2sany.drivers.SanyExitCode;
import tla2sany.drivers.SanySettings;
import tla2sany.modanalyzer.ParseUnit;
import tla2sany.modanalyzer.SpecObj;
import tla2sany.output.SilentSanyOutput;
import tla2sany.semantic.Errors;
import tla2sany.semantic.ExternalModuleTable;
import tla2sany.semantic.ModuleNode;
import tla2sany.st.Location;
import util.SimpleFilenameToStream;

/// Parses modules with SANY, the TLA+ front end that TLC, the formatter, and TLAPS share.
@NullMarked
final class Sany {
  /// Not instantiable.
  private Sany() {}

  /// A parsed module with every module it loaded.
  ///
  /// @param root the module's semantic tree
  /// @param loaded every module the parse loaded, the root included
  record Parsed(ModuleNode root, List<ModuleNode> loaded) {
    /// Copies every collection, so the record cannot change once it is made.
    ///
    /// @param root the module's semantic tree
    /// @param loaded every module the parse loaded, the root included
    Parsed(ModuleNode root, List<ModuleNode> loaded) {
      this.root = root;
      this.loaded = List.copyOf(loaded);
    }
  }

  /// Parses one module with semantic analysis, level checking, and linting. Every SANY message,
  /// warnings included, is a finding.
  ///
  /// @param project the project, for finding locations
  /// @param file the module's file
  /// @param paths the directories to search for the modules it loads
  /// @param findings where to add a finding for each SANY message
  /// @return the parsed module, or empty when SANY reported anything
  static Optional<Parsed> parse(
      Project project, Path file, List<Path> paths, List<Finding> findings) {
    String[] directories = paths.stream().map(Path::toString).toArray(String[]::new);
    var spec = new SpecObj(file.toString(), new SimpleFilenameToStream(directories));
    String where = project.relative(file);
    SanyExitCode code;
    try {
      code =
          SANY.parse(
              spec,
              file.toString(),
              new SilentSanyOutput(),
              new SanySettings(
                  /* doSemanticAnalysis= */ true,
                  /* doLevelChecking= */ true,
                  /* doLinting= */ true,
                  /* validatePCalTranslation= */ false,
                  Set.of(),
                  Set.of()));
    } catch (FrontEndException e) {
      findings.add(new Finding(where, "SANY failed: " + e.getMessage()));
      return Optional.empty();
    }
    List<Errors.ErrorDetails> messages = new ArrayList<>(spec.getParseErrors().getMessages());
    messages.addAll(spec.getSemanticErrors().getMessages());
    for (Errors.ErrorDetails message : messages) {
      findings.add(
          new Finding(
              location(project, message.getLocation(), where),
              "SANY " + message.getCode() + ": " + message.getMessage()));
    }
    sources(project, spec, where, findings);
    ExternalModuleTable table = spec.getExternalModuleTable();
    if (code != SanyExitCode.OK
        || spec.getErrorLevel() != 0
        || table == null
        || table.getRootModule() == null) {
      if (messages.isEmpty()) {
        findings.add(new Finding(where, "SANY failed with " + code));
      }
      return Optional.empty();
    }
    if (!messages.isEmpty()) {
      return Optional.empty();
    }
    return Optional.of(new Parsed(table.getRootModule(), List.of(table.getModuleNodes())));
  }

  /// Checks that SANY loaded every owned module from its own file, and every library module from
  /// the TLA+ tools or the TLAPS library. SANY looks in the working directory before the search
  /// path, so a stray module there would replace the one the other tools read.
  ///
  /// @param project the project
  /// @param spec the parse
  /// @param where the parsed module's location
  /// @param findings where to add a finding for each module loaded from elsewhere
  private static void sources(Project project, SpecObj spec, String where, List<Finding> findings) {
    Path root = project.root().toAbsolutePath().normalize();
    Path workingDirectory = Path.of("").toAbsolutePath().normalize();
    Path library = project.tlapsLibrary().toAbsolutePath().normalize();
    for (ParseUnit unit : spec.parseUnitContext.values()) {
      String name = unit.getName();
      Path loaded = unit.getNis().sourceFile().toPath().toAbsolutePath().normalize();
      boolean owned = project.modules().containsKey(name);
      boolean expected =
          owned
              ? loaded.equals(project.moduleFile(name).toAbsolutePath().normalize())
              : loaded.startsWith(library)
                  || !(loaded.startsWith(root) || loaded.startsWith(workingDirectory));
      if (!expected) {
        findings.add(
            new Finding(
                where,
                "SANY loaded module "
                    + name
                    + " from "
                    + (loaded.startsWith(root) ? project.relative(loaded) : loaded.toString())
                    + ", not from "
                    + (owned
                        ? project.relative(project.moduleFile(name))
                        : "the TLA+ tools or the TLAPS library")
                    + "; delete or move the stray file"));
      }
    }
  }

  /// A finding location for a SANY location.
  ///
  /// @param project the project, for finding locations
  /// @param location the SANY location, which names a module rather than a file
  /// @param fallback the location to use when SANY gives none
  /// @return the owned module's file and line, or the module name and line
  static String location(Project project, @Nullable Location location, String fallback) {
    if (location == null || location.source() == null || location.beginLine() <= 0) {
      return fallback;
    }
    String module = location.source();
    String file =
        project.modules().containsKey(module)
            ? project.relative(project.moduleFile(module))
            : module;
    return file + ":" + location.beginLine();
  }
}
