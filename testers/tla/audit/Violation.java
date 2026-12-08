package audit;

import org.jspecify.annotations.NullMarked;

/// A model whose one invariant or property TLC must find violated. Without an override it is a
/// witness: its invariant, defined in the model module, must be false in some reachable state. With
/// one override it is a mutant: replacing one system definition must break the invariant or
/// property it checks.
///
/// @param config the configuration's name in `tests`, without `.cfg`
/// @param module the model module the configuration checks
@NullMarked
record Violation(String config, String module) {}
