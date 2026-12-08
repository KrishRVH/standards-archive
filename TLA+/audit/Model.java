package audit;

import org.jspecify.annotations.NullMarked;

/// A model TLC must check exhaustively.
///
/// @param config the configuration's name in `tests`, without `.cfg`
/// @param module the model module the configuration checks
/// @param distinctStates the number of distinct states TLC must find
/// @param depth the depth of the complete state graph TLC must report
@NullMarked
record Model(String config, String module, long distinctStates, int depth) {}
