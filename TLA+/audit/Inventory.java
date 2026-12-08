package audit;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.stream.Stream;
import org.jspecify.annotations.NullMarked;

/// The files a project holds against the policy that lists them: every module and configuration is
/// listed, every listed one exists, and each is where its role puts it.
@NullMarked
final class Inventory {
  /// Not instantiable.
  private Inventory() {}

  /// Checks the project's files and the policy's lists.
  ///
  /// @param project the project
  /// @return the findings
  /// @throws IOException if a directory cannot be listed
  static List<Finding> check(Project project) throws IOException {
    List<Finding> findings = new ArrayList<>();
    Set<String> configs = new HashSet<>();
    for (Model model : project.models()) {
      config(project, model.config(), model.module(), configs, findings);
      if (model.distinctStates() <= 0 || model.depth() <= 0) {
        findings.add(
            new Finding(
                "audit/Policy.java",
                "model "
                    + model.config()
                    + " must expect a positive number of states and depth; copy them from TLC"));
      }
    }
    for (Violation violation : project.violations()) {
      config(project, violation.config(), violation.module(), configs, findings);
    }
    for (String module : project.modules().keySet()) {
      if (!Files.isRegularFile(project.moduleFile(module))) {
        findings.add(
            new Finding(
                project.relative(project.moduleFile(module)),
                "module " + module + " is in Policy.MODULES but has no file; write it"));
      }
      if (shadows(project, module)) {
        findings.add(
            new Finding(
                project.relative(project.moduleFile(module)),
                "module "
                    + module
                    + " has the name of a library module, which the tools would load instead"
                    + " in some places; rename it"));
      }
      if (project.libraries().contains(module)) {
        findings.add(
            new Finding(
                "audit/Policy.java",
                module + " is listed both as an owned module and as a library module"));
      }
    }
    directory(project, project.src(), Set.of(".tla"), configs, findings);
    directory(project, project.tests(), Set.of(".tla", ".cfg"), configs, findings);
    return findings;
  }

  /// Checks one listed configuration.
  ///
  /// @param project the project
  /// @param config the configuration's name
  /// @param module the model module it checks
  /// @param seen the configurations listed so far
  /// @param findings where to add findings
  private static void config(
      Project project, String config, String module, Set<String> seen, List<Finding> findings) {
    String where = project.relative(project.configFile(config));
    if (!seen.add(config)) {
      findings.add(new Finding(where, "configuration " + config + " is listed twice"));
    }
    if (!Files.isRegularFile(project.configFile(config))) {
      findings.add(new Finding(where, "configuration " + config + " is listed but missing"));
    }
    if (project.modules().get(module) != Role.MODEL) {
      findings.add(
          new Finding(
              where,
              "configuration "
                  + config
                  + " checks "
                  + module
                  + ", which is not a MODEL module in Policy.MODULES"));
    }
  }

  /// Whether an owned module has the name of a library module.
  ///
  /// @param project the project
  /// @param module an owned module's name
  /// @return whether a standard module or a TLAPS library module has the same name
  private static boolean shadows(Project project, String module) {
    String file = module + ".tla";
    return Inventory.class.getClassLoader().getResource("tla2sany/StandardModules/" + file) != null
        || Files.exists(project.tlapsLibrary().resolve(file));
  }

  /// Checks that a directory holds only listed files with the given extensions.
  ///
  /// @param project the project
  /// @param directory the directory
  /// @param extensions the extensions files there may have
  /// @param configs the listed configurations
  /// @param findings where to add findings
  /// @throws IOException if the directory cannot be listed
  private static void directory(
      Project project,
      Path directory,
      Set<String> extensions,
      Set<String> configs,
      List<Finding> findings)
      throws IOException {
    if (!Files.isDirectory(directory)) {
      findings.add(new Finding(project.relative(directory), "directory is missing"));
      return;
    }
    List<Path> entries;
    try (Stream<Path> list = Files.list(directory)) {
      entries = list.sorted().toList();
    }
    for (Path entry : entries) {
      String where = project.relative(entry);
      String name = entry.getFileName().toString();
      int dot = name.lastIndexOf('.');
      String extension = dot < 0 ? "" : name.substring(dot);
      String stem = dot < 0 ? name : name.substring(0, dot);
      if (!Files.isRegularFile(entry) || !extensions.contains(extension)) {
        findings.add(
            new Finding(where, "only " + extensions + " files belong here; move or delete it"));
      } else if (extension.equals(".cfg")) {
        if (!configs.contains(stem)) {
          findings.add(
              new Finding(
                  where,
                  "configuration "
                      + stem
                      + " is not in Policy.MODELS or Policy.VIOLATIONS; list it or delete it"));
        }
      } else if (!project.modules().containsKey(stem)) {
        findings.add(
            new Finding(
                where,
                "module "
                    + stem
                    + " is not in Policy.MODULES; list it with its role or delete it"));
      } else if (!project.moduleFile(stem).equals(entry)) {
        findings.add(
            new Finding(
                where,
                "module "
                    + stem
                    + " belongs in "
                    + project.relative(project.moduleFile(stem))
                    + " by its role"));
      }
    }
  }
}
