package audit;

import org.jspecify.annotations.NullMarked;

/// A definition or declaration, by the module that writes it and its name. SANY parses each root
/// module separately, so the same definition is a different object in each parse; qualified names
/// compare across parses.
///
/// @param module the module that writes the definition
/// @param name the definition's name
@NullMarked
record QualifiedName(String module, String name) {

  @Override
  public String toString() {
    return module + "!" + name;
  }
}
