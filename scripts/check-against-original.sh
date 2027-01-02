#!/bin/bash
# Checks a port against the published spec it ports, with TLC as the only judge.
#
# usage: scripts/check-against-original.sh <case-id> [<case-id> ...]
#
# For each case, Examples/Verification/AgainstOriginal/<case-id>/ holds plain TLA+ that a reader can check by eye:
#   PortRefinesOriginal.tla/.cfg  runs the port's export and checks every behaviour is one of the original's
#   OriginalRefinesPort.tla/.cfg  runs the original and checks every behaviour is one of the port's
#   <Name>Map.tla                 only where the two write a value differently: each direction, and TLC checks
#                                 that each undoes the other on every reachable state
# The original comes from the pinned fixtures named in Verification/FiniteGraph/cases.json. The port's export comes
# from `tlc-validate oracle export`; its root module is renamed `Port`, and the SPECIFICATION, CONSTANT and
# CONSTRAINT lines of its configuration are put in front of PortRefinesOriginal.cfg. Nothing else is changed.
# A case matches only when both TLC runs finish with "No error has been found" and print the same constants.
#
# Needs: VALIDATOR (the built tlc-validate), TLA2TOOLS_JAR (the pinned TLC jar), java on PATH, jq.
set -euo pipefail

[[ $# -ge 1 ]] || { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
root="$(cd "$(dirname "$0")/.." && pwd)"
: "${VALIDATOR:?set VALIDATOR to the built tlc-validate}"
: "${TLA2TOOLS_JAR:?set TLA2TOOLS_JAR to the pinned tla2tools.jar}"
cases="$root/Verification/FiniteGraph/cases.json"
fixtures="$root/Verification/FiniteGraph/fixtures"
evidence="$root/.build/against-original"
failed=()

for id in "$@"; do
    here="$root/Examples/Verification/AgainstOriginal/$id"
    [[ -d "$here" ]] || { echo "$id: no folder $here" >&2; failed+=("$id"); continue; }
    work="$evidence/$id"
    rm -rf "$work"; mkdir -p "$work"
    # The original, exactly as pinned.
    entry="$(jq -ec --arg id "$id" '[.cases[] | select(.id == $id)] | if length == 1 then .[0] else error("case") end' "$cases")"
    for file in $(jq -r '.module, .configuration, .imports[]' <<<"$entry"); do cp "$fixtures/$file" "$work/"; done
    # The port, as the exporter writes it for this case's configuration.
    (cd "$root" && "$VALIDATOR" oracle export --case "$id" --output "$work/export")
    port_tla="$(ls "$work"/export/*.tla | head -1)"
    port_cfg="${port_tla%.tla}.cfg"
    port_name="$(basename "$port_tla" .tla)"
    for file in "$work"/export/*.tla; do
        [[ "$file" == "$port_tla" ]] && continue
        cp "$file" "$work/"
    done
    sed "1,/MODULE/s/MODULE $port_name /MODULE Port /" "$port_tla" > "$work/Port.tla"
    cp "$here"/*.tla "$work/"
    cp "$here/OriginalRefinesPort.cfg" "$work/"
    { grep -E '^(SPECIFICATION|CONSTANT|CONSTRAINT)' "$port_cfg"; cat "$here/PortRefinesOriginal.cfg"; } > "$work/PortRefinesOriginal.cfg"
    # A mutation test changes the prepared files here (scripts/test-against-original.sh); a real run never sets this.
    if [[ -n "${AGAINST_ORIGINAL_MUTATION:-}" ]]; then (cd "$work" && bash -c "$AGAINST_ORIGINAL_MUTATION"); fi
    # A wrapper that restates the port's fairness names the export's Spec it was written for; a changed Spec fails here.
    written_for="$(sed -n 's/^\\\* PortSpec: //p' "$work/OriginalRefinesPort.tla")"
    if [[ -n "$written_for" && "$(grep -m1 '^Spec ==' "$work/Port.tla" | sed 's/[[:space:]]*$//')" != "$written_for" ]]; then
        echo "$id: the export's Spec is no longer the one OriginalRefinesPort.tla restates; update its fairness"
        failed+=("$id"); continue
    fi
    for run in PortRefinesOriginal OriginalRefinesPort; do
        (cd "$work" && java -XX:+UseParallelGC -cp "$TLA2TOOLS_JAR" tlc2.TLC -workers auto -config "$run.cfg" "$run.tla" \
            > "$run.out" 2>&1) || true
        if grep -q "No error has been found" "$work/$run.out"; then
            echo "$id $run: held, $(grep -oE '[0-9]+ distinct states found' "$work/$run.out" | tail -1)"
        else
            echo "$id $run: FAILED, see $work/$run.out"
            grep -E '^Error' "$work/$run.out" | head -3 | sed 's/^/    /'
            failed+=("$id")
        fi
    done
    # Both runs print the original's constants as they see them; the runs check the same sizes only if the two agree.
    # TLC prints set members and record fields in its own order, so the prints are put in one spelling first.
    sizes() { awk '/"SameConstantsEnd"/{exit} f; /"SameConstants"/{f=1; print}' "$work/$1.out" | "$root/scripts/tlc-value-canonical.py"; }
    if [[ -z "$(sizes PortRefinesOriginal)" || "$(sizes PortRefinesOriginal)" != "$(sizes OriginalRefinesPort)" ]]; then
        echo "$id: the two runs checked different constants"
        echo "    port run:     $(sizes PortRefinesOriginal)"
        echo "    original run: $(sizes OriginalRefinesPort)"
        failed+=("$id")
    fi
done
if [[ ${#failed[@]} -gt 0 ]]; then
    echo "not matched: $(printf '%s\n' "${failed[@]}" | sort -u | tr '\n' ' ')"
    exit 1
fi
