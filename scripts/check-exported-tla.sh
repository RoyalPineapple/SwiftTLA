#!/usr/bin/env bash
# Checks the committed TLA+ export of the example models.
#
#   1. The committed files are what the sources give now.
#   2. TLC, an independent tool, reports for each module what Exported.expected says.
#
# TLC_JAR and JAVA name the pinned TLC and a Java to run it; without TLC_JAR only step 1 runs.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODELS="$ROOT/Tests/GateTests/Models"
EXPORTED="$ROOT/Tests/GateTests/Exported"
EXPECTED="$ROOT/Tests/GateTests/Exported.expected"
cd "$ROOT"
# Values for the models' settings, one `name=value` a line.
SETTINGS=()
while IFS= read -r line; do
    [ -n "$line" ] && SETTINGS+=(--set "$line")
done < "$MODELS/settings.txt"
swift run swifttla-export --check "${SETTINGS[@]}" --output "$EXPORTED" "$MODELS"
# The following hosted word-table step uses the exact exporter just built and checked here.
exporter="$(swift build --show-bin-path)/swifttla-export"
if [ -n "${GITHUB_ENV:-}" ]; then
    test -x "$exporter"
    printf 'EXPORT_TOOL=%s\n' "$exporter" >> "$GITHUB_ENV"
fi
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
# Run the build plugin's command on two nested models with the same Swift name.
# Stale or missing bindings cannot pass --check, and --check never repairs them.
bindings="$scratch/SwiftTLABindings.swift"
echo '// A library read with the complete target.' > "$scratch/Library.swift"
check_bindings() {
    "$exporter" --replace-target --output "$scratch/Exported" --module GateRecordFixtures --emit-swift "$bindings" --comparison-root "$scratch" \
        --library-source Supporting "$scratch/Library.swift" \
        "$ROOT/Tests/GateRecordFixtures" "$@"
}
check_bindings
check_bindings --check
grep -Fq 'Self(name: "LeftCounter.Counter",' "$bindings"
grep -Fq 'Self(name: "RightCounter.Counter",' "$bindings"
# The binary fingerprints the target-relative files it needs, including
# duplicate nested names and the modules referenced by refinements.
python3 - "$scratch/Exported" <<'PYTHON'
import hashlib, json, pathlib, sys
root = pathlib.Path(sys.argv[1])
def outputs(owner):
    files = json.loads((root / (owner + ".checked.json")).read_bytes())["outputs"]
    for path, digest in files.items():
        assert not pathlib.Path(path).is_absolute() and ".." not in pathlib.Path(path).parts
        assert hashlib.sha256((root / path).read_bytes()).hexdigest() == digest, path
    return set(files)
for counter in ("LeftCounter.Counter", "RightCounter.Counter"):
    assert outputs(counter) == {f"NestedCounters.swift/{counter}/Counter.{ext}"
                                for ext in ("tla", "cfg", "names.json")}
assert "AbstractFinish.tla" in outputs("RefinedFinish")
PYTHON
# Simulate removing a model from the target. An incremental --check must
# report the leftover export without touching it. The next build retires it.
echo '@TLAModel struct Removed { private(set) var value = 0; @Action mutating func clear() { value = 0 } }' > "$scratch/Removed.swift"
check_bindings "$scratch/Removed.swift"
test -f "$scratch/Exported/Removed.tla"
if check_bindings --check > "$scratch/diagnostic" 2>&1; then
    echo "stale model passed --check" >&2
    exit 1
fi
grep -Fq 'Removed.tla: error: out of date' "$scratch/diagnostic"
test -f "$scratch/Exported/Removed.tla"
check_bindings
test ! -e "$scratch/Exported/Removed.tla"
test ! -e "$scratch/Exported/Removed.checked.json"
check_bindings --check
cp "$scratch/Library.swift" "$scratch/original"
printf '\n// changed dependency\n' >> "$scratch/Library.swift"
if check_bindings --check > "$scratch/diagnostic" 2>&1; then
    echo "stale comparison after library edit passed --check" >&2
    exit 1
fi
grep -Fq '.checked.json: error: out of date' "$scratch/diagnostic"
cp "$scratch/original" "$scratch/Library.swift"
check_bindings --check
printf '\n// stale\n' >> "$bindings"
cp "$bindings" "$scratch/stale"
if check_bindings --check > "$scratch/diagnostic" 2>&1; then
    echo "stale plugin bindings passed --check" >&2
    exit 1
fi
grep -Fq "$bindings: error: out of date" "$scratch/diagnostic"
cmp "$bindings" "$scratch/stale"
check_bindings
# A refused build must leave no bindings from the preceding build.
echo '@TLAModel struct Refused { var mutable = 0 }' > "$scratch/Refused.swift"
if check_bindings "$scratch/Refused.swift" > "$scratch/diagnostic" 2>&1; then
    echo "refused declaration passed the build plugin" >&2
    exit 1
fi
grep -Fq 'Refused.swift:' "$scratch/diagnostic"
test ! -e "$bindings"
test ! -e "$scratch/Exported"
if check_bindings --check > "$scratch/diagnostic" 2>&1; then
    echo "missing plugin bindings passed --check" >&2
    exit 1
fi
grep -Fq "$bindings: error: out of date" "$scratch/diagnostic"
test ! -e "$bindings"
# Handwritten declarations must never exempt a source file from whole-target checking.
cat > "$scratch/Refusing.swift" <<'SWIFT'
@TLAModel struct Refusing {
    private(set) var value = 0
    @Action mutating func change() throws {
        value += 1
        try #when(value < 3)
    }
}
SWIFT
cat > "$scratch/Claim.swift" <<'SWIFT'
extension Refusing {
    static var _judged_GateRecordFixtures_Refusing: Bool { true }
}
SWIFT
if check_bindings "$scratch/Refusing.swift" "$scratch/Claim.swift" > "$scratch/diagnostic" 2>&1; then
    echo "a declaration skipped validation of a refusal after a write" >&2
    exit 1
fi
grep -F 'Refusing.swift:' "$scratch/diagnostic" | grep -F 'before the first assignment' >/dev/null
test ! -e "$bindings"
if [ -z "${TLC_JAR:-}" ]; then
    echo "TLC_JAR is not set: the exported modules were not run through TLC"
    exit 0
fi
JAVA="${JAVA:-java}"
WORK="$scratch/comparison"
mkdir "$WORK"
# A refinement can INSTANCE any exported module, including one checked later.
# Check actual comparison inputs too, so the authored code exercised by the Swift
# scenarios and the files passed to TLC cannot drift into separate fixtures.
validation="$ROOT/Sources/UpstreamParity/ValidationModels"
ports="$ROOT/Examples/Sources/UpstreamPorts"
"$exporter" --output "$WORK" --set limit=1 --set stride=1 --set processCount=2 \
    "$validation/IndependentAtomicSteps.swift" \
    "$validation/ParameterizedRefinementCounter.swift" "$validation/RefinementScenarioCounter.swift" \
    "$validation/RecordUnionValues.swift" "$validation/SymmetryConformanceModels.swift" "$validation/StringLiteralModel.swift" \
    "$ports/TeachingConcurrency/TeachingConcurrency_Simple.swift" "$ports/TeachingConcurrency/TeachingConcurrency_SimpleRegular.swift" \
    "$ports/locks_auxiliary_vars/Lock.swift" "$ports/locks_auxiliary_vars/Peterson.swift" \
    "$ROOT/Tests/GateRecordFixtures/Deli.swift" "$ROOT/Tests/GateRecordFixtures/WalkInDeli.swift"
for file in "$EXPORTED"/*.tla "$EXPORTED"/*.cfg; do
    if [ -e "$WORK/${file##*/}" ]; then
        echo "duplicate comparison input ${file##*/}" >&2
        exit 1
    fi
    cp "$file" "$WORK/"
done
count=$(find "$WORK" -name '*.cfg' | wc -l | tr -d ' ')
failed=0
checked=0
while read -r name verdict detail; do
    case "$name" in ''|'#'*) continue ;; esac
    test -f "$WORK/$name.cfg"
    module="${name%%.reach.*}"
    log="$WORK/$name.log"
    (cd "$WORK" && "$JAVA" -cp "$TLC_JAR" tlc2.TLC -workers 1 -config "$name.cfg" "$module.tla" > "$log" 2>&1) || true
    if grep -q "Model checking completed. No error has been found." "$log"; then
        actual="ok $(sed -n 's/.* \([0-9][0-9]*\) distinct states found.*/\1/p' "$log" | tail -1)"
    elif grep -q "Invariant .* is violated" "$log"; then
        actual="violates $(sed -n 's/.*Invariant \([A-Za-z0-9_]*\) is violated.*/\1/p' "$log" | head -1)"
    elif grep -q "Temporal properties .* were violated" "$log"; then
        # Several properties broken by one behavior: TLC names them all, "a, b and c".
        actual="violates $(sed -n 's/.*Temporal properties \(.*\) were violated.*/\1/p' "$log" | head -1)"
    elif grep -q "Temporal property .* was violated" "$log"; then
        actual="violates $(sed -n 's/.*Temporal property \([A-Za-z0-9_]*\) was violated.*/\1/p' "$log" | head -1)"
    elif grep -q "Action property .* is violated" "$log"; then
        # TLC reports a line in the target. Only a single property can be identified this way.
        if [ "$(grep -c '^PROPERTY ' "$WORK/$name.cfg")" = 1 ]; then
            actual="violates $(sed -n 's/^PROPERTY //p' "$WORK/$name.cfg")"
        else
            actual="unidentified action property violation"
        fi
    elif grep -q "Deadlock reached" "$log"; then
        actual="deadlocks"
    elif grep -q "The invariant of .* is equal to FALSE" "$log"; then
        # TLC's wording when the invariant does not read the state at all.
        actual="violates $(sed -n 's/.*The invariant of \([A-Za-z0-9_]*\) is equal to FALSE.*/\1/p' "$log" | head -1)"
    else
        actual="failed"
    fi
    expected="$verdict${detail:+ $detail}"
    if [ "$actual" = "$expected" ]; then
        echo "$name: $actual"
    else
        echo "$name: expected '$expected', TLC says '$actual'" >&2
        grep -E "Error|violated" "$log" >&2 || true
        tail -20 "$log" >&2
        failed=1
    fi
    checked=$((checked + 1))
done < <(cat "$EXPECTED" "$ROOT/Tests/GateTests/Validation.expected")
if [ "$checked" != "$count" ]; then
    echo "$count configurations are exported but $checked have an expected result" >&2
    failed=1
fi
exit "$failed"
