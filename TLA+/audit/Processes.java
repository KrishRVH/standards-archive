package audit;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import java.util.stream.Stream;
import org.jspecify.annotations.NullMarked;

/// Runs external tools and manages the temporary directories they write to.
@NullMarked
final class Processes {
  /// Not instantiable.
  private Processes() {}

  /// What a process printed and how it ended.
  ///
  /// @param exit the exit code
  /// @param output standard output and standard error, interleaved
  record Result(int exit, String output) {}

  /// Runs a command to completion.
  ///
  /// @param command the program and its arguments
  /// @param directory the working directory
  /// @param environment variables to set on top of the inherited environment
  /// @return what the process printed and its exit code
  /// @throws IOException if the program cannot start
  /// @throws InterruptedException if the audit is interrupted while it waits
  static Result run(List<String> command, Path directory, Map<String, String> environment)
      throws IOException, InterruptedException {
    ProcessBuilder builder =
        new ProcessBuilder(command).directory(directory.toFile()).redirectErrorStream(true);
    builder.environment().putAll(environment);
    Process process = builder.start();
    byte[] output = process.getInputStream().readAllBytes();
    int exit = process.waitFor();
    return new Result(exit, new String(output, StandardCharsets.UTF_8));
  }

  /// The java launcher of the running JVM, so every tool runs on the pinned JDK.
  ///
  /// @return the launcher's path
  static String java() {
    return Path.of(System.getProperty("java.home"), "bin", "java").toString();
  }

  /// Deletes a directory tree.
  ///
  /// @param directory the directory to delete
  /// @throws IOException if a file cannot be deleted
  static void delete(Path directory) throws IOException {
    if (!Files.exists(directory)) {
      return;
    }
    List<Path> paths;
    try (Stream<Path> walk = Files.walk(directory)) {
      paths = walk.sorted(Comparator.reverseOrder()).toList();
    }
    for (Path path : paths) {
      Files.delete(path);
    }
  }
}
