package audit;

import org.jspecify.annotations.NullMarked;

/// The role a module plays, which selects the rules it must pass.
@NullMarked
enum Role {
  /// A contract: the behavior a system must refine. It loads only other contracts.
  SPECIFICATION,
  /// A design that refines a specification, with its invariants and properties.
  SYSTEM,
  /// Theorems and their TLAPS proofs. The only role that may load TLAPS library modules.
  PROOFS,
  /// Definitions that only model configurations use: witnesses and mutants.
  MODEL
}
