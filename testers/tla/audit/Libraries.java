package audit;

import java.util.Collections;
import java.util.Set;
import java.util.TreeSet;
import org.jspecify.annotations.NullMarked;

/// The library modules owned modules may load.
///
/// @param standard standard modules any owned module may load
/// @param proof TLAPS library modules only proof modules may load
@NullMarked
record Libraries(Set<String> standard, Set<String> proof) {
  /// Copies every collection, so the record cannot change once it is made.
  ///
  /// @param standard standard modules any owned module may load
  /// @param proof TLAPS library modules only proof modules may load
  Libraries(Set<String> standard, Set<String> proof) {
    this.standard = Collections.unmodifiableSortedSet(new TreeSet<>(standard));
    this.proof = Collections.unmodifiableSortedSet(new TreeSet<>(proof));
  }

  /// Whether a module is on either list.
  ///
  /// @param module a module name
  /// @return whether owned modules may load it
  boolean contains(String module) {
    return standard.contains(module) || proof.contains(module);
  }
}
