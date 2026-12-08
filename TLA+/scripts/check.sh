#!/usr/bin/env sh
# TLA+ gate steps that orchestrate external programs. TLA+ rules live in the
# Java audit under audit/; this script builds the audit and runs the
# formatters, TLAPS, and the reproducibility check.
set -eu

classes=build/audit

# mise sets these from the tool pins in .config/mise/conf.d/20-tla.toml.
tla2tools="${TLA2TOOLS:?run this script through mise}"
error_prone_home="${ERROR_PRONE_HOME:?run this script through mise}"
dataflow_home="${DATAFLOW_HOME:?run this script through mise}"
annotations_home="${ERROR_PRONE_ANNOTATIONS_HOME:?run this script through mise}"
nullaway_home="${NULLAWAY_HOME:?run this script through mise}"
dataflow_nullaway_home="${DATAFLOW_NULLAWAY_HOME:?run this script through mise}"
jspecify_home="${JSPECIFY_HOME:?run this script through mise}"

# Every javac warning is an error. The path lint stays off: the tla2tools.jar
# manifest lists CommunityModules jars that the release does not ship.
javac_flags="--release 25 -Xlint:all,-path -Werror -Xdoclint:all/private"

# Error Prone runs every check, those disabled by default and suggestions
# included, and -Werror makes each finding an error. Two are off:
# Java8ApiChecker checks compatibility with Java 8, and the audit targets 25;
# ImmutableMemberCollection asks for Guava's collection types, and the audit
# has no Guava: its value records copy their collections into unmodifiable
# lists, sets, and maps instead.
error_prone_flags="-XepAllDisabledChecksAsWarnings -XepAllSuggestionsAsWarnings"
error_prone_flags="$error_prone_flags -Xep:Java8ApiChecker:OFF -Xep:ImmutableMemberCollection:OFF"
# NullAway checks every dereference in the null-marked audit package with full
# JSpecify semantics, including generics, Optional.get() on a possibly empty
# Optional, and overrides of unannotated methods.
error_prone_flags="$error_prone_flags -Xep:NullAway:ERROR -XepOpt:NullAway:OnlyNullMarked=true"
error_prone_flags="$error_prone_flags -XepOpt:NullAway:JSpecifyMode=true"
error_prone_flags="$error_prone_flags -XepOpt:NullAway:CheckOptionalEmptiness=true"
error_prone_flags="$error_prone_flags -XepOpt:NullAway:ExhaustiveOverride=true"
error_prone_flags="$error_prone_flags -XepOpt:NullAway:AcknowledgeRestrictiveAnnotations=true"
error_prone_flags="$error_prone_flags -XepOpt:NullAway:CheckContracts=true"

# Error Prone runs inside javac and needs the compiler's internal packages.
error_prone_exports="api file main model parser processing tree util"
error_prone_opens="code comp"

audit() {
  java -cp "$classes:$tla2tools" audit.Audit --tlaps "$(tlapm --where)" "$@"
}

# Prints the one jar in directory $1 whose name matches pattern $2.
one_jar() {
  directory="$1"
  pattern="$2"
  # shellcheck disable=SC2086 # the pattern must expand
  set -- "$directory"/$pattern
  if [ "$#" -ne 1 ] || [ ! -f "$1" ]; then
    echo "expected one jar matching $pattern in $directory" >&2
    exit 1
  fi
  printf '%s\n' "$1"
}

build() {
  processors="$(one_jar "$error_prone_home" 'error_prone_core-*-with-dependencies.jar')"
  processors="$processors:$(one_jar "$dataflow_home" 'dataflow-errorprone-*.jar')"
  processors="$processors:$(one_jar "$nullaway_home" 'nullaway-*.jar')"
  processors="$processors:$(one_jar "$dataflow_nullaway_home" 'dataflow-nullaway-*.jar')"
  annotations="$(one_jar "$annotations_home" 'error_prone_annotations-*.jar')"
  annotations="$annotations:$(one_jar "$jspecify_home" 'jspecify-*.jar')"
  jvm_flags=""
  for package in $error_prone_exports; do
    jvm_flags="$jvm_flags -J--add-exports=jdk.compiler/com.sun.tools.javac.$package=ALL-UNNAMED"
  done
  for package in $error_prone_opens; do
    jvm_flags="$jvm_flags -J--add-opens=jdk.compiler/com.sun.tools.javac.$package=ALL-UNNAMED"
  done
  rm -rf "$classes"
  mkdir -p "$classes"
  # shellcheck disable=SC2086 # one argument per flag and source file
  javac $javac_flags $jvm_flags \
    -XDcompilePolicy=simple --should-stop=ifError=FLOW \
    -processorpath "$processors" "-Xplugin:ErrorProne $error_prone_flags" \
    -cp "$tla2tools:$annotations" \
    -d "$classes" audit/*.java
}

# Formats the modules the formatter supports, or checks them when $1 is check.
# Proof modules are not formatted; the README says why.
format_modules() {
  modules="$(audit modules specification system model)"
  workdir="$(mktemp -d)"
  status=0
  for module in $modules; do
    java "-DTLA-Library=$PWD/src:$PWD/tests" -cp "$tla2tools" formatter.Main -v ERROR \
      "$module" "$workdir/formatted.tla"
    if cmp -s "$module" "$workdir/formatted.tla"; then
      continue
    fi
    if [ "$1" = check ]; then
      echo "not formatted: $module; run mise run tla:fmt" >&2
      diff -u "$module" "$workdir/formatted.tla" >&2 || true
      status=1
    else
      cat "$workdir/formatted.tla" > "$module"
    fi
  done
  rm -rf "$workdir"
  return "$status"
}

# Runs tlapm and fails unless it reports every obligation proved. tlapm exits 0
# even when a backend fails on an obligation, and records a Zenon proof that
# Isabelle rejects under -C as a success.
proved() {
  log="$workdir/tlapm.log"
  if ! tlapm "$@" > "$log" 2>&1; then
    cat "$log" >&2
    echo "tlapm failed: tlapm $*" >&2
    exit 1
  fi
  cat "$log"
  if ! grep -q '^\[INFO\]: All [0-9][0-9]* obligations\{0,1\} proved\.$' "$log" ||
    grep -q -e 'obligations\{0,1\} failed' -e 'rejected the proof' -e 'Proof checking was' "$log"; then
    echo "tlapm did not prove every obligation: tlapm $*" >&2
    exit 1
  fi
}

prove() {
  workdir="$(mktemp -d)"
  trap 'rm -rf "$workdir"' EXIT
  proofs="$(audit modules proofs)"
  companions="$(audit library-proofs)"
  for module in $proofs; do
    # Z3 alone proves every step without a backend pragma, through TLAPS's own
    # parser. Temporal steps cite PTL, which only LS4 decides.
    proved --strict --cleanfp --cache-dir "$workdir/z3" --method z3 -I src "$module"
    # cvc5 alone proves every such step again, through SANY.
    # shellcheck disable=SC2016 # tlapm substitutes $file itself
    proved --strict --cleanfp --cache-dir "$workdir/cvc5" --parser sany --method smt \
      --solver 'cvc5 --lang=smt2 "$file"' -I src "$module"
  done
  # Library modules state theorems that their _proofs companions prove; the
  # audit lists the companions of every library theorem a proof cites. They are
  # proved with TLAPS's default backends, and Isabelle checks Zenon's proofs.
  for companion in $companions; do
    proved --strict --cleanfp --cache-dir "$workdir/library" -C "$companion"
  done
}

# Every check after the build, in gate order, with the tools already on PATH.
gate() {
  build
  format_modules check
  google-java-format --dry-run --set-exit-if-changed audit/*.java
  audit format
  audit self-test
  audit source
  audit models
  prove
  audit symbolic
}

# The tree a gate run must leave unchanged: every file outside build/.
sources() {
  (cd "$1" && find . -path ./build -prune -o -type f -print | LC_ALL=C sort | xargs sha256sum)
}

if [ "$#" -eq 0 ]; then
  set -- usage
fi

case "$1" in
  build)
    build
    ;;
  fmt)
    format_modules write
    google-java-format --replace audit/*.java
    audit format
    ;;
  fmt-check)
    format_modules check
    google-java-format --dry-run --set-exit-if-changed audit/*.java
    audit format
    ;;
  lint)
    audit self-test
    audit source
    ;;
  test)
    audit models
    ;;
  prove)
    prove
    ;;
  symbolic)
    audit symbolic
    ;;
  gate)
    gate
    ;;
  reproduce)
    # Rerun the gate from tracked sources in a fresh directory with no network
    # and an empty home directory. The run must leave the home directory and
    # the sources untouched, and compile byte-identical audit classes.
    workdir="$(mktemp -d)"
    trap 'rm -rf "$workdir"' EXIT
    mkdir -p "$workdir/home" "$workdir/project"
    git ls-files -z --cached --others --exclude-standard . |
      tar --null -T - -cf - | tar -x -C "$workdir/project"
    sources "$workdir/project" > "$workdir/sources.before"
    (cd "$workdir/project" && unshare --user --map-root-user --net env HOME="$workdir/home" scripts/check.sh gate)
    if [ -n "$(find "$workdir/home" -mindepth 1 -print -quit)" ]; then
      echo "the gate wrote to the home directory" >&2
      exit 1
    fi
    sources "$workdir/project" > "$workdir/sources.after"
    if ! cmp -s "$workdir/sources.before" "$workdir/sources.after"; then
      echo "the gate changed the sources" >&2
      diff "$workdir/sources.before" "$workdir/sources.after" >&2 || true
      exit 1
    fi
    (cd "$classes" && find . -type f | LC_ALL=C sort) > "$workdir/classes.expected"
    (cd "$workdir/project/$classes" && find . -type f | LC_ALL=C sort) > "$workdir/classes.actual"
    if ! cmp -s "$workdir/classes.expected" "$workdir/classes.actual"; then
      echo "the rebuild produced a different set of classes" >&2
      diff "$workdir/classes.expected" "$workdir/classes.actual" >&2 || true
      exit 1
    fi
    status=0
    while IFS= read -r class; do
      if ! cmp -s "$classes/$class" "$workdir/project/$classes/$class"; then
        echo "not reproducible: $classes/$class" >&2
        status=1
      fi
    done < "$workdir/classes.expected"
    exit "$status"
    ;;
  *)
    echo "usage: scripts/check.sh build|fmt|fmt-check|lint|test|prove|symbolic|gate|reproduce" >&2
    exit 2
    ;;
esac
