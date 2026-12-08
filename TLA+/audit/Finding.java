package audit;

import java.io.PrintWriter;
import java.util.List;
import org.jspecify.annotations.NullMarked;

/// One rule violation: where it is and how to fix it.
///
/// @param location a file path, with a line when the rule knows one
/// @param message what is wrong and how to fix it
@NullMarked
record Finding(String location, String message) {

  /// Prints the findings of one check.
  ///
  /// @param check the check's name
  /// @param findings the check's findings
  /// @return the process exit code: 0 with no findings, 1 otherwise
  static int report(String check, List<Finding> findings) {
    return report(check, findings, Output.OUT);
  }

  /// Prints the findings of one check to a given stream.
  ///
  /// @param check the check's name
  /// @param findings the check's findings
  /// @param out where to print them
  /// @return the process exit code: 0 with no findings, 1 otherwise
  static int report(String check, List<Finding> findings, PrintWriter out) {
    for (Finding finding : findings) {
      out.println(finding.location() + ": " + finding.message());
    }
    if (findings.isEmpty()) {
      out.println(check + ": no findings");
      return 0;
    }
    out.println(check + ": " + findings.size() + " finding(s)");
    return 1;
  }
}
