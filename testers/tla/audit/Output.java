package audit;

import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.io.OutputStreamWriter;
import java.io.PrintWriter;
import java.nio.charset.StandardCharsets;
import org.jspecify.annotations.NullMarked;

/// The audit's standard output and standard error, in UTF-8 and flushed at every line.
@NullMarked
final class Output {
  /// Not instantiable.
  private Output() {}

  /// Standard output, for findings and results.
  static final PrintWriter OUT = writer(FileDescriptor.out);

  /// Standard error, for usage errors and for findings that must stay out of a command's results.
  static final PrintWriter ERR = writer(FileDescriptor.err);

  /// A UTF-8 writer on a file descriptor that flushes at every line.
  ///
  /// @param descriptor the file descriptor
  /// @return the writer
  private static PrintWriter writer(FileDescriptor descriptor) {
    return new PrintWriter(
        new OutputStreamWriter(new FileOutputStream(descriptor), StandardCharsets.UTF_8), true);
  }
}
