package audit;

import com.google.errorprone.annotations.Var;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.stream.Stream;
import org.jspecify.annotations.NullMarked;

/// Text rules for every owned source file: ASCII only, LF line endings, no tabs or other control
/// characters, no trailing whitespace, a maximum line length, and exactly one final newline. TLA+
/// tools disagree on Unicode input, and invisible characters can make source read differently from
/// what the tools see.
@NullMarked
final class Text {
  /// Not instantiable.
  private Text() {}

  /// The files the text rules cover: modules, configurations, and the audit's own source.
  ///
  /// @param root the project directory
  /// @return the covered files, in path order
  /// @throws IOException if a directory cannot be listed
  static List<Path> files(Path root) throws IOException {
    List<Path> files = new ArrayList<>();
    for (String directory : List.of("src", "tests", "audit")) {
      Path path = root.resolve(directory);
      if (Files.isDirectory(path)) {
        try (Stream<Path> walk = Files.walk(path)) {
          walk.filter(Files::isRegularFile)
              .filter(file -> limit(file) > 0)
              .sorted()
              .forEach(files::add);
        }
      }
    }
    return files;
  }

  /// The line length limit for a file, by its extension.
  ///
  /// @param file a file
  /// @return the limit, or 0 for a file the text rules do not cover
  static int limit(Path file) {
    String name = file.getFileName().toString();
    if (name.endsWith(".tla") || name.endsWith(".cfg")) {
      return Project.TLA_LINE_LENGTH;
    }
    return name.endsWith(".java") ? Project.JAVA_LINE_LENGTH : 0;
  }

  /// Checks every file the text rules cover.
  ///
  /// @param project the project
  /// @return the findings
  /// @throws IOException if a file cannot be read
  static List<Finding> audit(Project project) throws IOException {
    List<Finding> findings = new ArrayList<>();
    for (Path file : files(project.root())) {
      findings.addAll(check(project.relative(file), Files.readAllBytes(file), limit(file)));
    }
    return findings;
  }

  /// Checks one file's bytes.
  ///
  /// @param name the file's name for findings
  /// @param bytes the file's content
  /// @param maxLineLength the longest line the file may have
  /// @return the findings
  static List<Finding> check(String name, byte[] bytes, int maxLineLength) {
    List<Finding> findings = new ArrayList<>();
    if (bytes.length == 0) {
      findings.add(new Finding(name, "empty file; delete it or give it content"));
      return findings;
    }
    @Var int line = 1;
    @Var int start = 0;
    for (int index = 0; index <= bytes.length; index++) {
      if (index < bytes.length && bytes[index] != '\n') {
        continue;
      }
      findings.addAll(checkLine(name + ":" + line, bytes, start, index, maxLineLength));
      line++;
      start = index + 1;
    }
    if (bytes[bytes.length - 1] != '\n') {
      findings.add(new Finding(name, "no final newline; end the file with one"));
    } else if (bytes.length > 1 && bytes[bytes.length - 2] == '\n') {
      findings.add(new Finding(name, "blank lines at the end; end the file with one newline"));
    }
    return findings;
  }

  /// Checks one line, the bytes from `start` up to `end`, without its newline.
  ///
  /// @param where the line's location for findings
  /// @param bytes the file's content
  /// @param start the index of the line's first byte
  /// @param end the index just past the line's last byte
  /// @param maxLineLength the longest line the file may have
  /// @return the findings
  private static List<Finding> checkLine(
      String where, byte[] bytes, int start, int end, int maxLineLength) {
    List<Finding> findings = new ArrayList<>();
    if (end - start > maxLineLength) {
      findings.add(
          new Finding(
              where, "line has " + (end - start) + " characters; wrap it at " + maxLineLength));
    }
    if (end > start && bytes[end - 1] == ' ') {
      findings.add(new Finding(where, "trailing whitespace; delete it"));
    }
    for (int index = start; index < end; index++) {
      int value = bytes[index] & 0xff;
      if (value == '\r') {
        findings.add(new Finding(where, "carriage return; use LF line endings"));
      } else if (value == '\t') {
        findings.add(new Finding(where, "tab; indent with spaces"));
      } else if (value >= 0x80) {
        findings.add(
            new Finding(
                where,
                "non-ASCII byte 0x"
                    + Integer.toHexString(value)
                    + "; write ASCII, such as \\in for the element-of sign"));
      } else if (value < 0x20 || value == 0x7f) {
        findings.add(
            new Finding(
                where, "control character 0x" + Integer.toHexString(value) + "; delete it"));
      }
    }
    return findings;
  }
}
